//
//  TabBarController_V41.swift
//  calcul'ette
//
//  V41 (bêta) : démarre la vérification du VPN externe (en arrière-plan, alerte après
//  déverrouillage), le moniteur réseau, les téléchargements hors ligne, et affiche un
//  bandeau « Vous êtes hors ligne › Mes vidéos hors ligne » façon Netflix.
//
//  V39: 5-tab native Apple HIG Tab Bar:
//    0. Accueil      (Tendances & découverte — rangées horizontales)
//    1. Suggestions  (Vidéos recommandées empilées verticalement, défilement infini vers le bas)
//    2. Shorties     (Lecteur plein écran vertical, défilement infini)
//    3. Recherche    (Vidéos + Comptes : Tous, Stars, Modèles, Chaînes)
//    4. Compte       (Favoris, Historique, Playlists, Abonnements)
//  Paramètres : accessibles via l'icône ⚙︎ dans l'en-tête d'Accueil et dans Compte.
//

import UIKit

final class TabBarController: UITabBarController, UITabBarControllerDelegate {

    static let homeIndex = 0
    static let suggestionsIndex = 1
    static let shortiesIndex = 2
    static let searchIndex = 3
    static let accountIndex = 4

    // V4.6.18 : références aux nav pour rebuildTabs (masquage de l'onglet Compte en incognito).
    private var homeNav: UINavigationController?
    private var suggestionsNav: UINavigationController?
    private var shortiesNav: UINavigationController?
    private var searchNav: UINavigationController?
    private var accountNav: UINavigationController?

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        setupTabs()
        setupAppearance()
        AccountSession.shared.bootstrapOnLaunch()
        HLSCacheProxy.shared.start()
        NetworkStatus.shared.start()
        OfflineDownloadManager.shared.start()
        VPNGuard.shared.start()
        NotificationCenter.default.addObserver(self, selector: #selector(onNetworkChanged),
                                               name: .didChangeNetworkStatus, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onUnlocked),
                                               name: .didUnlockApp, object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onSettingsChanged),
                                               name: .didUpdateAppSettings,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onIncognitoChanged),
                                               name: IncognitoManager.didChange,
                                               object: nil)
    }

    @objc private func onIncognitoChanged() {
        rebuildTabs()
        // V4.6.18 : masque le bandeau historique / hors ligne pendant l'incognito.
        if IncognitoManager.shared.shouldHideHistoryBanner {
            TopBannerCenter.shared.dismiss(id: "offline")
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var childForStatusBarStyle: UIViewController? {
        selectedViewController
    }

    @objc private func onWillEnterForeground() {
        AccountSession.shared.ensureFreshCookies()
        HLSCacheProxy.shared.start()
    }

    @objc private func onSettingsChanged() {
        setupAppearance()
    }

    // MARK: - V41 Hors ligne

    private var lastKnownConnected = true
    private var offlineBannerPending = false

    @objc private func onNetworkChanged() {
        let connected = NetworkStatus.shared.isConnected
        defer { lastKnownConnected = connected }
        if !connected {
            // V4.6.18 : pas de bandeau historique / hors ligne pendant l'incognito.
            guard AppSettings.shared.offlineBanner, !IncognitoManager.shared.shouldHideHistoryBanner else { return }
            if lastKnownConnected || !TopBannerCenter.shared.isShowing(id: "offline") {
                offlineBannerPending = true
                showOfflineBannerIfPossible()
            }
        } else {
            offlineBannerPending = false
            if TopBannerCenter.shared.isShowing(id: "offline") {
                TopBannerCenter.shared.dismiss(id: "offline")
                TopBannerCenter.shared.show(id: "online", style: .success, title: "De nouveau en ligne",
                                            message: nil, actions: [], autoHide: 2)
            }
        }
    }

    @objc private func onUnlocked() {
        showOfflineBannerIfPossible()
    }

    private func showOfflineBannerIfPossible() {
        guard offlineBannerPending, !AppLockManager.shared.isLocked else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, self.offlineBannerPending, !AppLockManager.shared.isLocked,
                  !NetworkStatus.shared.isConnected else { return }
            self.offlineBannerPending = false
            let count = OfflineDownloadManager.shared.completedEntries.count
            TopBannerCenter.shared.show(
                id: "offline",
                style: .offline,
                title: "Vous êtes hors ligne",
                message: count > 0
                    ? "\(count) vidéo\(count > 1 ? "s" : "") disponible\(count > 1 ? "s" : "") sans connexion."
                    : "Aucune connexion internet. Téléchargez des vidéos pour les regarder hors ligne.",
                actions: count > 0 ? [TopBannerCenter.Action(title: "Mes vidéos hors ligne") { [weak self] in
                    TopBannerCenter.shared.dismiss(id: "offline")
                    self?.openOfflineVideos()
                }] : [],
                autoHide: count > 0 ? nil : 5
            )
        }
    }

    /// Ouvre Compte › Vidéos hors ligne depuis n'importe où.
    func openOfflineVideos() {
        // V4.6.18 : l'onglet Compte étant masqué en incognito, on ne peut ouvrir les vidéos hors ligne.
        guard !IncognitoManager.shared.shouldHideAccountTab else { return }
        let open = { [weak self] in
            guard let self = self else { return }
            self.selectedIndex = TabBarController.accountIndex
            self.setupAppearance()
            if let nav = self.viewControllers?[TabBarController.accountIndex] as? UINavigationController,
               let account = nav.viewControllers.first as? AccountTabsViewController {
                account.loadViewIfNeeded()
                account.openOfflineVideos(animated: true)
            }
        }
        if presentedViewController != nil {
            dismiss(animated: true) { open() }
        } else {
            open()
        }
    }

    private func setupTabs() {
        // 0. Accueil
        let home = HomeViewController()
        home.tabBarItem = UITabBarItem(title: "Accueil",
                                       image: UIImage(systemName: "house"),
                                       selectedImage: UIImage(systemName: "house.fill"))
        self.homeNav = UINavigationController(rootViewController: home)
        self.homeNav!.navigationBar.prefersLargeTitles = false
        self.homeNav!.navigationBar.isHidden = true

        // 1. Suggestions (miniatures empilées, défilement vertical infini)
        let suggestions = SuggestionsViewController()
        suggestions.tabBarItem = UITabBarItem(title: "Suggestions",
                                              image: UIImage(systemName: "rectangle.stack"),
                                              selectedImage: UIImage(systemName: "rectangle.stack.fill"))
        self.suggestionsNav = UINavigationController(rootViewController: suggestions)
        self.suggestionsNav!.navigationBar.prefersLargeTitles = false
        self.suggestionsNav!.navigationBar.isHidden = true

        // 2. Shorties (plein écran vertical)
        let shorties = ShortiesViewController()
        shorties.tabBarItem = UITabBarItem(title: "Shorties",
                                           image: UIImage(systemName: "play.rectangle.on.rectangle"),
                                           selectedImage: UIImage(systemName: "play.rectangle.on.rectangle.fill"))
        self.shortiesNav = UINavigationController(rootViewController: shorties)
        self.shortiesNav!.navigationBar.prefersLargeTitles = false
        self.shortiesNav!.navigationBar.isHidden = true

        // 3. Recherche
        let search = SearchViewController()
        search.embedded = true
        search.screenTitle = "Recherche"
        search.autoSearchStarOnAppear = true
        search.tabBarItem = UITabBarItem(title: "Recherche",
                                         image: UIImage(systemName: "magnifyingglass"),
                                         selectedImage: UIImage(systemName: "magnifyingglass"))
        self.searchNav = UINavigationController(rootViewController: search)
        self.searchNav!.navigationBar.prefersLargeTitles = false

        // 4. Compte (+ ⚙︎ Paramètres dans la barre de navigation)
        let account = AccountTabsViewController()
        account.screenTitle = "Compte"
        account.tabBarItem = UITabBarItem(title: "Compte",
                                          image: UIImage(systemName: "person"),
                                          selectedImage: UIImage(systemName: "person.fill"))
        self.accountNav = UINavigationController(rootViewController: account)
        self.accountNav!.navigationBar.prefersLargeTitles = false

        rebuildTabs()
        tabBar.isHidden = false
    }

    /// V4.6.18 : en incognito (si activé dans les Réglages), l'onglet Compte est retiré de
    /// la barre. Les contrôles sont conservés pour ne pas perdre leur état à la sortie.
    private func rebuildTabs() {
        var controllers: [UIViewController] = []
        if let h = homeNav { controllers.append(h) }
        if let s = suggestionsNav { controllers.append(s) }
        if let sh = shortiesNav { controllers.append(sh) }
        if let se = searchNav { controllers.append(se) }
        if !IncognitoManager.shared.shouldHideAccountTab, let a = accountNav {
            controllers.append(a)
        }
        setViewControllers(controllers, animated: false)
        // Ajuste l'index sélectionné si l'onglet Compte vient de disparaître.
        if IncognitoManager.shared.shouldHideAccountTab && selectedIndex >= controllers.count {
            selectedIndex = 0
        }
        setupAppearance()
    }

    private var isShortiesSelected: Bool {
        selectedIndex == TabBarController.shortiesIndex
    }

    private func setupAppearance() {
        let appearance = UITabBarAppearance()
        let selectedColor = ThemeManager.shared.accentColor
        let unselectedColor: UIColor

        var liquidGlass = false
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { liquidGlass = true }
        #endif

        if liquidGlass {
            // iOS 26+ : barre d'onglets Liquid Glass native (flottante, translucide).
            // Aucun fond opaque, sinon iOS remplace le verre par un aplat.
            appearance.configureWithDefaultBackground()
            tabBar.overrideUserInterfaceStyle = isShortiesSelected ? .dark : .unspecified
            unselectedColor = isShortiesSelected ? UIColor.white.withAlphaComponent(0.7) : UIColor.secondaryLabel
        } else if isShortiesSelected {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = .black
            appearance.shadowColor = UIColor.white.withAlphaComponent(0.08)
            unselectedColor = UIColor.white.withAlphaComponent(0.6)
        } else {
            appearance.configureWithDefaultBackground()
            unselectedColor = UIColor.secondaryLabel
        }

        for itemAppearance in [appearance.stackedLayoutAppearance,
                               appearance.inlineLayoutAppearance,
                               appearance.compactInlineLayoutAppearance] {
            itemAppearance.selected.iconColor = selectedColor
            itemAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
            itemAppearance.normal.iconColor = unselectedColor
            itemAppearance.normal.titleTextAttributes = [.foregroundColor: unselectedColor]
        }

        if liquidGlass {
            // Laisse iOS gérer le matériau Liquid Glass ; seules les couleurs des éléments changent.
            tabBar.standardAppearance = appearance
            tabBar.scrollEdgeAppearance = nil
        } else {
            tabBar.standardAppearance = appearance
            if #available(iOS 15.0, *) {
                tabBar.scrollEdgeAppearance = appearance
            }
        }

        tabBar.tintColor = selectedColor
        tabBar.unselectedItemTintColor = unselectedColor
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - UITabBarControllerDelegate

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        setupAppearance()
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if selectedViewController === viewController,
           let nav = viewController as? UINavigationController,
           let root = nav.topViewController {
            ThemeManager.shared.haptic(.light)
            if let home = root as? HomeViewController {
                home.scrollToTopIfPossible()
            } else if let suggestions = root as? SuggestionsViewController {
                suggestions.scrollToTopIfPossible()
            } else if let shorties = root as? ShortiesViewController {
                shorties.scrollToTopIfPossible()
            } else if let search = root as? SearchViewController {
                search.scrollToTopIfPossible()
            } else if let account = root as? AccountTabsViewController {
                account.scrollToTopIfPossible()
            } else if let tableVC = root as? UITableViewController, tableVC.isViewLoaded {
                let topY = -tableVC.tableView.adjustedContentInset.top
                if tableVC.tableView.contentOffset.y > topY {
                    tableVC.tableView.setContentOffset(CGPoint(x: 0, y: topY), animated: true)
                }
            }
        }
        return true
    }
}
