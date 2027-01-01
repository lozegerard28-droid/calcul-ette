//
//  TabBarController_V41.swift
//  calcul'ette
//
//  V4.6.19 : en incognito, l'onglet Suggestions disparaît (Accueil, Shorties,
//  Recherche, et Compte si non masqué). Les index ne sont plus fixes : chaque
//  onglet est retrouvé par sa classe, ce qui évite les mauvais index quand la
//  barre change de composition. La barre prend un style sombre distinct.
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

    private var homeNav: UINavigationController?
    private var suggestionsNav: UINavigationController?
    private var shortiesNav: UINavigationController?
    private var searchNav: UINavigationController?
    private var accountNav: UINavigationController?
    /// V5.2.0 : onglet « Coffre » (liens chiffrés), présent uniquement en incognito.
    private var vaultNav: UINavigationController?
    /// V5.6.0 : écran « Quoi de neuf » présenté une seule fois après une mise à jour.
    private var whatsNewChecked = false
    private var whatsNewScheduled = false
    private var whatsNewAttempts = 0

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
                                               selector: #selector(onSettingsChanged),
                                               name: .didChangeAccentColor,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onIncognitoChanged),
                                               name: IncognitoManager.didChange,
                                               object: nil)
        // V5.6.0 : simple changement d'icône incognito → icône de l'onglet seulement
        // (pas de reconstruction de la barre ni de rechargement des onglets).
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onIncognitoIconChanged),
                                               name: .incognitoIconDidChange,
                                               object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scheduleWhatsNewIfNeeded()
    }

    @objc private func onIncognitoIconChanged() {
        guard IncognitoManager.shared.isActive, let h = homeNav else { return }
        h.tabBarItem = UITabBarItem(title: "Privé",
                                    image: IncognitoManager.shared.icon(pointSize: 19, weight: .regular),
                                    selectedImage: IncognitoManager.shared.icon(pointSize: 19, weight: .semibold))
        setupAppearance()
    }

    @objc private func onIncognitoChanged() {
        rebuildTabs()
        // V4.6.19 : en entrant en incognito, le bandeau historique / hors ligne disparaît.
        if IncognitoManager.shared.shouldHideHistoryBanner {
            TopBannerCenter.shared.dismiss(id: "offline")
        }
        // V4.6.19 : à la sortie, on force le rechargement de l'historique du compte.
        if !IncognitoManager.shared.isActive, let nav = accountNav,
           let account = nav.viewControllers.first as? AccountTabsViewController {
            account.reloadAfterIncognitoExit()
        }
        setupAppearance()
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
        scheduleWhatsNewIfNeeded()
    }

    // MARK: - V5.6.0 Quoi de neuf

    /// Programme l'affichage de « Quoi de neuf » une fois l'app prête et déverrouillée.
    private func scheduleWhatsNewIfNeeded() {
        guard !whatsNewChecked, !whatsNewScheduled else { return }
        guard !AppLockManager.shared.isLocked else { return } // onUnlocked rappelle cette méthode
        whatsNewScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            self?.presentWhatsNewIfPossible()
        }
    }

    private func presentWhatsNewIfPossible() {
        whatsNewScheduled = false
        guard !whatsNewChecked, !AppLockManager.shared.isLocked else { return }
        guard viewIfLoaded?.window != nil else { return }
        if presentedViewController != nil {
            // Un autre écran (mise à jour, verrou…) est ouvert : réessayer un peu plus tard.
            guard whatsNewAttempts < 6 else {
                whatsNewChecked = true
                return
            }
            whatsNewAttempts += 1
            whatsNewScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.presentWhatsNewIfPossible()
            }
            return
        }
        whatsNewChecked = true
        WhatsNewCoordinator.presentIfNeeded(from: self)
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
        guard !IncognitoManager.shared.shouldHideAccountTab else { return }
        let open = { [weak self] in
            guard let self = self, let nav = self.accountNav else { return }
            if let idx = self.viewControllers?.firstIndex(of: nav) {
                self.selectedIndex = idx
            }
            self.setupAppearance()
            if let account = nav.viewControllers.first as? AccountTabsViewController {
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

    /// V4.6.19 : sélectionne l'onglet dont le contrôleur racine est de la classe demandée.
    func selectTab(rootClass: AnyClass) -> Bool {
        guard let controllers = viewControllers else { return false }
        for (idx, vc) in controllers.enumerated() {
            if let nav = vc as? UINavigationController, let root = nav.viewControllers.first,
               ObjectIdentifier(type(of: root)) == ObjectIdentifier(rootClass) {
                selectedIndex = idx
                setupAppearance()
                return true
            }
        }
        return false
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

        // V5.2.0 : Coffre incognito (chiffré par mot de passe) — ajouté uniquement en incognito.
        let vault = IncognitoVaultViewController()
        vault.tabBarItem = UITabBarItem(title: "Coffre",
                                        image: UIImage(systemName: "lock.shield"),
                                        selectedImage: UIImage(systemName: "lock.shield.fill"))
        self.vaultNav = UINavigationController(rootViewController: vault)
        self.vaultNav!.navigationBar.prefersLargeTitles = false
        self.vaultNav!.navigationBar.isHidden = true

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

    /// V4.6.26 : l'onglet Suggestions reste présent en incognito et devient « Tendances »
    /// (Trending + Top du jour en défilement infini, thème violet). Compte disparaît si
    /// l'option est activée. L'onglet sélectionné est conservé quand il existe encore.
    private func rebuildTabs() {
        let previous = selectedViewController
        let incognito = IncognitoManager.shared.isActive
        var controllers: [UIViewController] = []
        if let h = homeNav {
            // V4.6.22 : en incognito l'onglet Accueil devient « Privé » avec l'icône incognito.
            if incognito {
                h.tabBarItem = UITabBarItem(title: "Privé",
                                            image: IncognitoManager.shared.icon(pointSize: 19, weight: .regular),
                                            selectedImage: IncognitoManager.shared.icon(pointSize: 19, weight: .semibold))
            } else {
                h.tabBarItem = UITabBarItem(title: "Accueil",
                                            image: UIImage(systemName: "house"),
                                            selectedImage: UIImage(systemName: "house.fill"))
            }
            controllers.append(h)
        }
        if let s = suggestionsNav {
            // V4.6.26 : onglet « Tendances » en incognito, « Suggestions » en mode normal.
            if incognito {
                s.tabBarItem = UITabBarItem(title: "Tendances",
                                            image: UIImage(systemName: "flame"),
                                            selectedImage: UIImage(systemName: "flame.fill"))
            } else {
                s.tabBarItem = UITabBarItem(title: "Suggestions",
                                            image: UIImage(systemName: "rectangle.stack"),
                                            selectedImage: UIImage(systemName: "rectangle.stack.fill"))
            }
            controllers.append(s)
        }
        if let sh = shortiesNav { controllers.append(sh) }
        if let se = searchNav { controllers.append(se) }
        // V5.2.0 : nouvel onglet Coffre, visible uniquement en mode incognito.
        // (Avec le Compte masqué par défaut en incognito, on reste à 5 onglets maximum.)
        if incognito, let v = vaultNav { controllers.append(v) }
        if !IncognitoManager.shared.shouldHideAccountTab, let a = accountNav {
            controllers.append(a)
        }
        setViewControllers(controllers, animated: false)
        if let previous = previous, let idx = controllers.firstIndex(of: previous) {
            selectedIndex = idx
        } else if incognito || selectedIndex >= controllers.count {
            selectedIndex = 0
        }
        setupAppearance()
    }

    private var isShortiesSelected: Bool {
        guard let nav = selectedViewController as? UINavigationController,
              let root = nav.viewControllers.first else { return false }
        return root is ShortiesViewController
    }

    private var isIncognitoAppearance: Bool {
        IncognitoManager.shared.isActive
    }

    private func setupAppearance() {
        let appearance = UITabBarAppearance()
        let incognito = isIncognitoAppearance
        let selectedColor = ThemeManager.shared.accentColor
        let unselectedColor: UIColor

        var liquidGlass = false
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { liquidGlass = true }
        #endif

        if liquidGlass {
            // iOS 26+ : barre d'onglets Liquid Glass native (flottante, translucide).
            appearance.configureWithDefaultBackground()
            tabBar.overrideUserInterfaceStyle = (isShortiesSelected || incognito) ? .dark : .unspecified
            if incognito {
                unselectedColor = ThemeManager.incognitoSecondaryText
            } else {
                unselectedColor = (isShortiesSelected) ? UIColor.white.withAlphaComponent(0.7) : UIColor.secondaryLabel
            }
        } else if incognito {
            // V4.6.22 : barre d'onglets violette et sombre, propre à l'incognito.
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = ThemeManager.incognitoCard
            appearance.shadowColor = ThemeManager.incognitoAccent.withAlphaComponent(0.35)
            unselectedColor = ThemeManager.incognitoSecondaryText
        } else if isShortiesSelected {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = .black
            appearance.shadowColor = UIColor.white.withAlphaComponent(0.08)
            unselectedColor = UIColor.white.withAlphaComponent(0.6)
        } else {
            appearance.configureWithDefaultBackground()
            unselectedColor = .secondaryLabel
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
        tabBar.setNeedsLayout()
    }

    // MARK: - UITabBarControllerDelegate

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        // V4.6.23 : petit retour haptique au changement d'onglet.
        ThemeManager.shared.selectionHaptic()
        setupAppearance()
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        // V4.6.25 : quitter l'onglet Recherche le réinitialise entièrement (résultats,
        // requête, filtres, pagination) — les autres onglets ne sont pas touchés.
        if let currentNav = selectedViewController as? UINavigationController,
           let search = currentNav.viewControllers.first as? SearchViewController,
           viewController !== currentNav {
            search.resetForFreshStart()
        }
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
            } else if let vault = root as? IncognitoVaultViewController {
                vault.scrollToTopIfPossible()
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
