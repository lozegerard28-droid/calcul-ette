//
//  V43 (bêta) : taille des cartes adaptée à l'écran (iPhone 4" → iPad 13").
//  HomeViewController_V37.swift
//  calcul'ette
//
//  V35: Native HIG-compliant Home — widescreen 16:9 horizontal carousels
//  (`238pt` wide cards with crisp 480x270 native thumbnails), VideoCell_V35
//  scrim & badges, search shortcut, ThemeSelectionViewController_V29 sheet,
//  pull-to-refresh, and one-tap retry on connection error.
//

import UIKit

final class HomeViewController: UIViewController {
    private let refreshControl = UIRefreshControl()
    private var trendingSections: [TrendingSection] = []
    // V41 : rangées locales façon Netflix (fonctionnent hors ligne)
    private var localSections: [TrendingSection] = []
    private var displaySections: [TrendingSection] { localSections + trendingSections }
    private var isLoading = false
    // V4.6.25 : squelette de chargement + suivi du mode pour isoler normal / incognito.
    private let skeletonHome = SkeletonHomeView()
    private var lastIncognitoState: Bool?
    private var loadEpoch = 0

    private let headerView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .systemFont(ofSize: 32, weight: .bold)
        l.text = "calcul'ette"
        l.textColor = .label
        l.numberOfLines = 1
        l.adjustsFontSizeToFitWidth = true
        l.minimumScaleFactor = 0.7
        l.adjustsFontForContentSizeCategory = true
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.text = "Tendances du jour"
        l.textColor = .secondaryLabel
        return l
    }()

    private let searchButton: UIButton = {
        var cfg = UIButton.Configuration.plain()
        cfg.title = "Rechercher vidéos, stars, chaînes…"
        cfg.image = UIImage(systemName: "magnifyingglass",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        cfg.imagePadding = 10
        cfg.imageColorTransformer = UIConfigurationColorTransformer { _ in ThemeManager.shared.accentColor }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        cfg.baseForegroundColor = .secondaryLabel
        cfg.titleLineBreakMode = .byTruncatingTail
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.contentHorizontalAlignment = .leading
        b.backgroundColor = .secondarySystemGroupedBackground
        b.layer.cornerRadius = 14
        b.layer.cornerCurve = .continuous
        b.layer.borderWidth = 0.7
        b.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
        return b
    }()

    /// V4.6.23 : bouton rond « pastille douce » de l'en-tête.
    private static func makeIconButton(_ symbol: String, pointSize: CGFloat = 15) -> UIButton {
        var cfg = UIButton.Configuration.plain()
        cfg.image = UIImage(systemName: symbol,
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold))
        cfg.contentInsets = .zero
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.layer.cornerRadius = 17
        b.layer.cornerCurve = .continuous
        b.layer.borderWidth = 0.7
        return b
    }

    private let quickLockButton: UIButton = {
        let b = HomeViewController.makeIconButton("lock.fill")
        b.accessibilityLabel = "Verrouiller maintenant"
        b.isHidden = !AppSettings.shared.hasPasscode
        return b
    }()

    private let themeButton: UIButton = {
        let b = HomeViewController.makeIconButton("circle.lefthalf.filled")
        b.accessibilityLabel = "Changer de thème"
        return b
    }()

    private let settingsButton: UIButton = {
        let b = HomeViewController.makeIconButton("gearshape.fill")
        b.accessibilityLabel = "Paramètres"
        return b
    }()

    /// V4.6.18 : icône permanente d'activation du mode incognito.
    /// V4.6.23 : devient un bouton « Quitter » violet pendant l'incognito.
    private let incognitoButton: UIButton = {
        var cfg = UIButton.Configuration.plain()
        cfg.image = IncognitoManager.shared.icon(pointSize: 15, weight: .semibold)
        cfg.contentInsets = .zero
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.layer.cornerRadius = 17
        b.layer.cornerCurve = .continuous
        b.layer.borderWidth = 0.7
        b.accessibilityLabel = "Mode incognito"
        return b
    }()

    /// V4.6.23 : range les boutons de l'en-tête ; les boutons masqués (thème et
    /// réglages en incognito) se replient tout seuls.
    private let headerActions: UIStackView = {
        let st = UIStackView()
        st.translatesAutoresizingMaskIntoConstraints = false
        st.axis = .horizontal
        st.alignment = .center
        st.spacing = 6
        return st
    }()
    private var incognitoWidthConstraint: NSLayoutConstraint?

    /// V4.6.22 : carte « Navigation privée » intégrée à l'en-tête (visible en incognito).
    private let incognitoBanner = UIView()
    private let incognitoBannerIconBg = UIView()
    private let incognitoBannerIcon = UIImageView()
    private let incognitoBannerLabel = UILabel()
    private let incognitoBannerSubLabel = UILabel()
    private var incognitoBannerHeight: NSLayoutConstraint?
    private var incognitoBannerTop: NSLayoutConstraint?

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 0
        l.textAlignment = .center
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .secondaryLabel
        l.isHidden = true
        return l
    }()

    private let retryButton: UIButton = {
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Réessayer"
        cfg.image = UIImage(systemName: "arrow.clockwise")
        cfg.imagePadding = 6
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = ThemeManager.shared.accentColor
        cfg.baseForegroundColor = .white
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.isHidden = true
        return b
    }()

    private var collectionView: UICollectionView!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor
        setupHeader()
        setupCollectionView()
        setupStatusViews()
        loadTrending()
        NotificationCenter.default.addObserver(self, selector: #selector(onAccentChanged), name: .didChangeAccentColor, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onAppSettingsChanged), name: .didUpdateAppSettings, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onPlatformSettingsChanged), name: .platformSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onIncognitoStateChanged), name: IncognitoManager.didChange, object: nil)
        // V5.6.0 : simple changement d'icône incognito → en-tête et bandeau seulement.
        NotificationCenter.default.addObserver(self, selector: #selector(onIncognitoIconChanged), name: .incognitoIconDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onLocalDataChanged), name: .didUpdatePlaybackPositions, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onLocalDataChanged), name: .didUpdateWatchHistory, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onOfflineChanged(_:)), name: .didUpdateOfflineDownloads, object: nil)
        // V43.4 : la rangée « Disponibles hors ligne » suit l'état réseau / VPN
        NotificationCenter.default.addObserver(self, selector: #selector(onConnectivityChanged), name: .didChangeNetworkStatus, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onConnectivityChanged), name: .didUpdateVPNStatus, object: nil)
        rebuildLocalSections()
    }

    /// V43.4 : contexte où l'accueil montre les vidéos hors ligne.
    private enum OfflineContext { case none, noNetwork, noVPN }

    private var offlineContext: OfflineContext {
        if NetworkStatus.shared.hasReceivedFirstUpdate && !NetworkStatus.shared.isConnected { return .noNetwork }
        if let vpn = VPNGuard.shared.lastStatus, !vpn.isActive { return .noVPN }
        return .none
    }

    private var lastOfflineContext: OfflineContext = .none

    @objc private func onConnectivityChanged() {
        guard offlineContext != lastOfflineContext else { return }
        onLocalDataChanged()
    }

    private func updateSubtitle() {
        if IncognitoManager.shared.isActive {
            subtitleLabel.text = "Navigation privée · aucune trace"
            return
        }
        switch offlineContext {
        case .none: subtitleLabel.text = "Tendances du jour"
        case .noNetwork: subtitleLabel.text = "Hors ligne · vos vidéos téléchargées"
        case .noVPN: subtitleLabel.text = "VPN déconnecté · vidéos hors ligne disponibles"
        }
    }

    private func rebuildLocalSections() {
        var secs: [TrendingSection] = []
        let history = UserBookmarks.shared.getWatchedVideos()
        let byID = Dictionary(history.map { ($0.globalID, $0) }, uniquingKeysWith: { a, _ in a })
        let offline = OfflineDownloadManager.shared.completedEntries
        // V5.2.0 : téléchargements locaux de tous les sites (clé = identifiant global).
        let offlineByID = Dictionary(offline.map { ($0.video.globalID, $0.video) }, uniquingKeysWith: { a, _ in a })
        // V4.6.19 : en incognito, aucune rangée issue de l'historique local (discrétion).
        if !IncognitoManager.shared.isActive {
            let continueVideos = PlaybackPositionStore.shared.inProgressIDs()
                .compactMap { byID[$0] ?? offlineByID[$0] }
                .prefix(20)
            if !continueVideos.isEmpty {
                secs.append(TrendingSection(title: "Continuer à regarder", videos: Array(continueVideos), kind: .recentlyFeatured))
            }
        }
        // V43.4 : vidéos hors ligne sur l'accueil UNIQUEMENT sans connexion ou sans VPN (en premier).
        let context = offlineContext
        lastOfflineContext = context
        if context != .none {
            let downloaded = offline.filter { OfflineDownloadManager.shared.isDownloaded($0.id) }.map { $0.video }
            if !downloaded.isEmpty {
                let title = context == .noNetwork ? "Disponibles hors ligne" : "Disponibles hors ligne · sans VPN"
                secs.insert(TrendingSection(title: title, videos: downloaded, kind: .recentlyFeatured), at: 0)
            }
        }
        localSections = secs
        updateSubtitle()
    }

    private var localReloadPending = false
    @objc private func onLocalDataChanged() {
        guard !localReloadPending else { return }
        localReloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            self.localReloadPending = false
            self.rebuildLocalSections()
            self.collectionView?.reloadData()
            if !self.displaySections.isEmpty { self.statusLabel.isHidden = true; self.retryButton.isHidden = true }
        }
    }

    @objc private func onOfflineChanged(_ note: Notification) {
        // On ignore les simples mises à jour de progression
        if let id = note.object as? String, let e = OfflineDownloadManager.shared.entry(for: id), e.isActive { return }
        onLocalDataChanged()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func onAppSettingsChanged() {
        updateColors()
        onIncognitoStateChanged()
    }

    /// V5.4.0 : sites affichés / masqués (Réglages → Sites partenaires) → l'Accueil
    /// repart d'un flux neuf avec les seuls sites affichés. Une requête en cours est
    /// ignorée (époque incrémentée).
    @objc private func onPlatformSettingsChanged() {
        guard isViewLoaded else { return }
        loadEpoch += 1
        isLoading = false
        trendingSections = []
        skeletonHome.setSkeletonAnimating(false)
        skeletonHome.isHidden = true
        if view.window != nil {
            loadTrending()
        } else {
            collectionView?.reloadData()
        }
    }

    @objc private func onAccentChanged() {
        let accent = ThemeManager.shared.accentColor
        incognitoBannerIcon.tintColor = accent
        refreshControl.tintColor = accent
        var rCfg = retryButton.configuration
        rCfg?.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
        rCfg?.baseForegroundColor = ThemeManager.shared.accentForegroundColor
        retryButton.configuration = rCfg
        applyHeaderTheme()
        collectionView?.reloadData()
    }

    /// V4.6.23 : rafraîchit les bordures selon clair / sombre.
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            applyHeaderTheme()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        onIncognitoStateChanged()
        applyHeaderTheme()
        rebuildLocalSections()
        collectionView?.reloadData()
        if trendingSections.isEmpty && !isLoading { loadTrending() }
    }

    private func setupHeader() {
        view.addSubview(headerView)
        headerView.addSubview(titleLabel)
        headerView.addSubview(subtitleLabel)
        headerView.addSubview(searchButton)
        headerView.addSubview(headerActions)

        for b in [quickLockButton, themeButton, incognitoButton, settingsButton] {
            headerActions.addArrangedSubview(b)
            b.heightAnchor.constraint(equalToConstant: 34).isActive = true
            if b !== incognitoButton {
                b.widthAnchor.constraint(equalToConstant: 34).isActive = true
            }
        }
        let incognitoWidth = incognitoButton.widthAnchor.constraint(equalToConstant: 34)
        incognitoWidthConstraint = incognitoWidth

        // V4.6.22 : carte « Navigation privée » (visible uniquement en mode incognito).
        incognitoBanner.translatesAutoresizingMaskIntoConstraints = false
        incognitoBanner.layer.cornerRadius = 18
        incognitoBanner.layer.cornerCurve = .continuous
        incognitoBanner.clipsToBounds = true
        incognitoBanner.isHidden = true
        incognitoBannerIconBg.translatesAutoresizingMaskIntoConstraints = false
        incognitoBannerIconBg.layer.cornerRadius = 19
        incognitoBannerIconBg.layer.cornerCurve = .continuous
        incognitoBannerIcon.translatesAutoresizingMaskIntoConstraints = false
        incognitoBannerIcon.contentMode = .center
        incognitoBannerIcon.tintColor = .white
        incognitoBannerIconBg.addSubview(incognitoBannerIcon)
        incognitoBannerLabel.translatesAutoresizingMaskIntoConstraints = false
        incognitoBannerLabel.font = .systemFont(ofSize: 16, weight: .bold)
        incognitoBannerLabel.textColor = .white
        incognitoBannerLabel.text = "Navigation privée"
        incognitoBannerLabel.numberOfLines = 1
        incognitoBannerLabel.adjustsFontSizeToFitWidth = true
        incognitoBannerLabel.minimumScaleFactor = 0.8
        incognitoBannerSubLabel.translatesAutoresizingMaskIntoConstraints = false
        incognitoBannerSubLabel.font = .systemFont(ofSize: 12, weight: .medium)
        incognitoBannerSubLabel.textColor = ThemeManager.incognitoSecondaryText
        incognitoBannerSubLabel.text = "Historique, favoris et compte coupés"
        incognitoBannerSubLabel.numberOfLines = 1
        incognitoBannerSubLabel.adjustsFontSizeToFitWidth = true
        incognitoBannerSubLabel.minimumScaleFactor = 0.8
        incognitoBanner.addSubview(incognitoBannerIconBg)
        incognitoBanner.addSubview(incognitoBannerLabel)
        incognitoBanner.addSubview(incognitoBannerSubLabel)
        headerView.addSubview(incognitoBanner)

        let bannerHeight = incognitoBanner.heightAnchor.constraint(equalToConstant: 0)
        let bannerTop = incognitoBanner.topAnchor.constraint(equalTo: searchButton.bottomAnchor, constant: 0)
        incognitoBannerHeight = bannerHeight
        incognitoBannerTop = bannerTop
        NSLayoutConstraint.activate([
            bannerTop,
            incognitoBanner.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            incognitoBanner.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),
            bannerHeight,

            incognitoBannerIconBg.leadingAnchor.constraint(equalTo: incognitoBanner.leadingAnchor, constant: 12),
            incognitoBannerIconBg.centerYAnchor.constraint(equalTo: incognitoBanner.centerYAnchor),
            incognitoBannerIconBg.widthAnchor.constraint(equalToConstant: 38),
            incognitoBannerIconBg.heightAnchor.constraint(equalToConstant: 38),

            incognitoBannerIcon.centerXAnchor.constraint(equalTo: incognitoBannerIconBg.centerXAnchor),
            incognitoBannerIcon.centerYAnchor.constraint(equalTo: incognitoBannerIconBg.centerYAnchor),
            incognitoBannerIcon.widthAnchor.constraint(equalToConstant: 19),
            incognitoBannerIcon.heightAnchor.constraint(equalToConstant: 19),

            incognitoBannerLabel.leadingAnchor.constraint(equalTo: incognitoBannerIconBg.trailingAnchor, constant: 12),
            incognitoBannerLabel.trailingAnchor.constraint(equalTo: incognitoBanner.trailingAnchor, constant: -12),
            incognitoBannerLabel.topAnchor.constraint(equalTo: incognitoBannerIconBg.topAnchor, constant: -1),

            incognitoBannerSubLabel.leadingAnchor.constraint(equalTo: incognitoBannerLabel.leadingAnchor),
            incognitoBannerSubLabel.trailingAnchor.constraint(equalTo: incognitoBannerLabel.trailingAnchor),
            incognitoBannerSubLabel.topAnchor.constraint(equalTo: incognitoBannerLabel.bottomAnchor, constant: 2)
        ])

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerActions.leadingAnchor, constant: -8),

            headerActions.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -16),
            headerActions.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            headerActions.heightAnchor.constraint(equalToConstant: 34),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            searchButton.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            searchButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            searchButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),
            searchButton.heightAnchor.constraint(equalToConstant: 48),

            incognitoBanner.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -8)
        ])

        searchButton.addTarget(self, action: #selector(onSearchTap), for: .touchUpInside)
        themeButton.addTarget(self, action: #selector(onThemeTap), for: .touchUpInside)
        settingsButton.addTarget(self, action: #selector(onSettingsTap), for: .touchUpInside)
        quickLockButton.addTarget(self, action: #selector(onQuickLockTap), for: .touchUpInside)
        incognitoButton.addTarget(self, action: #selector(onIncognitoTap), for: .touchUpInside)
    }

    /// V4.6.19 : icône incognito — confirmation avant d'entrer ou de sortir.
    @objc private func onIncognitoTap() {
        IncognitoManager.shared.confirmToggle(on: !IncognitoManager.shared.isActive, from: self)
    }

    /// V5.6.0 : seule l'icône du mode privé a changé (Réglages) — pas de nouveau flux.
    @objc private func onIncognitoIconChanged() {
        guard isViewLoaded else { return }
        incognitoBannerIcon.image = IncognitoManager.shared.icon(pointSize: 18, weight: .semibold)
        applyHeaderTheme()
    }

    /// V4.6.19 : reflète l'état incognito (icône, fond, bandeau, titres, disposition).
    /// V4.6.23 : en incognito, le thème et les réglages disparaissent de l'en-tête et
    /// le bouton incognito devient un bouton « Quitter ».
    @objc private func onIncognitoStateChanged() {
        let active = IncognitoManager.shared.isActive
        // V4.6.25 : les deux modes sont deux navigateurs distincts. En changeant de mode,
        // le flux tendances de l'ancien mode est jeté et un nouveau est chargé.
        let modeChanged = (lastIncognitoState != nil && lastIncognitoState != active)
        lastIncognitoState = active
        if modeChanged {
            loadEpoch += 1
            trendingSections = []
            isLoading = false
            skeletonHome.setSkeletonAnimating(false)
            skeletonHome.isHidden = true
            statusLabel.isHidden = true
            retryButton.isHidden = true
        }

        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        themeButton.isHidden = active
        settingsButton.isHidden = active
        incognitoWidthConstraint?.isActive = !active

        incognitoBanner.isHidden = !active
        incognitoBannerHeight?.constant = active ? 78 : 0
        incognitoBannerTop?.constant = active ? 12 : 0
        incognitoBannerIcon.image = IncognitoManager.shared.icon(pointSize: 18, weight: .semibold)
        incognitoBannerIcon.tintColor = .white

        if active {
            // V4.6.22 : titre en capitales espacées, distinct du logo habituel.
            titleLabel.text = nil
            titleLabel.attributedText = NSAttributedString(string: "INCOGNITO", attributes: [
                .font: UIFont.systemFont(ofSize: 26, weight: .black),
                .kern: 1.5,
                .foregroundColor: UIColor.white
            ])
            subtitleLabel.text = "Navigation privée · aucune trace"
            incognitoButton.accessibilityLabel = "Quitter le mode incognito"
        } else {
            titleLabel.attributedText = nil
            titleLabel.text = "calcul'ette"
            titleLabel.font = .systemFont(ofSize: 32, weight: .bold)
            titleLabel.textColor = .label
            subtitleLabel.text = "Tendances du jour"
            incognitoButton.accessibilityLabel = "Mode incognito"
        }
        var cfg = searchButton.configuration
        cfg?.title = active ? "Rechercher en incognito…" : "Rechercher vidéos, stars, chaînes…"
        searchButton.configuration = cfg

        applyHeaderTheme()
        rebuildLocalSections()
        collectionView?.reloadData()
        view.layoutIfNeeded()
        if modeChanged && view.window != nil {
            loadTrending()
        }
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, env in
            self?.makeSectionLayout(containerWidth: env.container.effectiveContentSize.width)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.prefetchDataSource = self
        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.register(SectionHeaderView.self,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: SectionHeaderView.reuseID)
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        skeletonHome.isHidden = true
        view.addSubview(skeletonHome)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),

            skeletonHome.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            skeletonHome.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skeletonHome.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            skeletonHome.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    private func setupStatusViews() {
        view.addSubview(statusLabel)
        view.addSubview(retryButton)
        retryButton.addTarget(self, action: #selector(onRefresh), for: .touchUpInside)

        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -18),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),

            retryButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 14),
            retryButton.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor)
        ])
    }

    /// V43 : cartes adaptées à l'écran (iPhone 4" → iPad 13").
    private func makeSectionLayout(containerWidth: CGFloat) -> NSCollectionLayoutSection {
        let groupWidth: CGFloat
        switch containerWidth {
        case ..<350: groupWidth = 216      // iPhone SE 1re gén. / 4"
        case ..<700: groupWidth = 238      // iPhone
        case ..<1000: groupWidth = 286     // iPad portrait / Split View
        default: groupWidth = 320          // iPad paysage, 12,9"–13"
        }
        let cardWidth: CGFloat = groupWidth - 12
        let groupHeight = VideoCell.preferredHeight(forWidth: cardWidth)

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                            heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)

        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(groupWidth),
                                                                         heightDimension: .absolute(groupHeight)),
                                                       subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 22, trailing: 14)
        section.interGroupSpacing = 4

        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(38)),
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .topLeading)
        section.boundarySupplementaryItems = [header]
        return section
    }

    @objc private func onQuickLockTap() {
        ThemeManager.shared.haptic(.medium)
        AppLockManager.shared.lockImmediately(startInCalculator: false)
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > 0 else { return }
        collectionView.setContentOffset(.zero, animated: true)
    }

    @objc private func onSearchTap() {
        ThemeManager.shared.haptic()
        if let tabs = tabBarController as? TabBarController, tabs.selectTab(rootClass: SearchViewController.self) {
            return
        }
        if let vcs = tabBarController?.viewControllers,
           let idx = vcs.firstIndex(where: { ($0 as? UINavigationController)?.viewControllers.first is SearchViewController }) {
            tabBarController?.selectedIndex = idx
        }
    }

    @objc private func onSettingsTap() {
        // V4.6.23 : les Réglages ne sont pas accessibles en incognito.
        guard !IncognitoManager.shared.isActive else { return }
        ThemeManager.shared.haptic()
        let settings = SettingsViewController_V37()
        let nav = UINavigationController(rootViewController: settings)
        nav.navigationBar.prefersLargeTitles = true
        settings.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(onDismissPresentedSettings)
        )
        nav.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            nav.sheetPresentationController?.detents = [.large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            nav.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(nav, animated: true)
    }

    @objc private func onDismissPresentedSettings() {
        presentedViewController?.dismiss(animated: true)
    }

    @objc private func onThemeTap() {
        // V4.6.23 : le thème ne se change pas en incognito.
        guard !IncognitoManager.shared.isActive else { return }
        ThemeManager.shared.haptic()
        let sheet = ThemeSelectionViewController_V29()
        sheet.onSelect = { [weak self] _ in
            self?.updateColors()
        }
        sheet.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            // V5.6.0 : grand format disponible pour le très grand texte.
            sheet.sheetPresentationController?.detents = [.medium(), .large()]
            sheet.sheetPresentationController?.prefersGrabberVisible = true
            sheet.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(sheet, animated: true)
    }

    @objc private func onRefresh() {
        // V5.6.0 : si un chargement est déjà en cours, terminer la roue tout de suite
        // pour ne pas la laisser bloquée jusqu'à la fin de la requête.
        if isLoading {
            refreshControl.endRefreshing()
            return
        }
        loadTrending()
    }

    private func updateColors() {
        applyHeaderTheme()
    }

    /// V4.6.23 : en-tête unifié — pastilles douces (fond carte + liseré discret) en
    /// mode normal, bouton « Quitter » violet en incognito, champ de recherche net.
    private func applyHeaderTheme() {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        let accent = theme.accentColor

        func styleCircle(_ b: UIButton, symbolColor: UIColor) {
            b.layer.cornerRadius = 17
            b.layer.borderWidth = 0.7
            b.backgroundColor = incognito ? ThemeManager.incognitoCard : .secondarySystemGroupedBackground
            b.layer.borderColor = (incognito ? accent.withAlphaComponent(0.34)
                                             : UIColor.separator.withAlphaComponent(0.28)).cgColor
            var c = b.configuration
            c?.baseForegroundColor = symbolColor
            b.configuration = c
        }
        styleCircle(quickLockButton, symbolColor: accent)
        styleCircle(themeButton, symbolColor: accent)
        styleCircle(settingsButton, symbolColor: accent)

        if incognito {
            // Pastille « Quitter » pleine, violette.
            incognitoButton.backgroundColor = .clear
            incognitoButton.layer.borderWidth = 0
            var cfg = UIButton.Configuration.plain()
            cfg.image = IncognitoManager.shared.icon(pointSize: 13, weight: .bold)
            cfg.title = "Quitter"
            cfg.imagePadding = 6
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 14)
            cfg.background.backgroundColor = theme.accentBackgroundColor
            cfg.background.cornerRadius = 17
            cfg.baseForegroundColor = .white
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 14, weight: .bold)
                return out
            }
            incognitoButton.configuration = cfg
        } else {
            incognitoButton.backgroundColor = accent.withAlphaComponent(0.12)
            incognitoButton.layer.borderWidth = 0.7
            incognitoButton.layer.borderColor = accent.withAlphaComponent(0.30).cgColor
            var cfg = UIButton.Configuration.plain()
            cfg.image = IncognitoManager.shared.icon(pointSize: 15, weight: .semibold)
            cfg.contentInsets = .zero
            cfg.baseForegroundColor = accent
            incognitoButton.configuration = cfg
        }

        view.backgroundColor = theme.backgroundColor
        headerView.backgroundColor = theme.backgroundColor
        skeletonHome.backgroundColor = theme.backgroundColor
        titleLabel.textColor = incognito ? .white : .label
        subtitleLabel.textColor = incognito ? accent : .secondaryLabel

        searchButton.backgroundColor = theme.cardColor
        searchButton.layer.cornerRadius = incognito ? 15 : 14
        searchButton.layer.borderWidth = incognito ? 1 : 0.7
        searchButton.layer.borderColor = incognito
            ? accent.withAlphaComponent(0.45).cgColor
            : UIColor.separator.withAlphaComponent(0.28).cgColor
        var sCfg = searchButton.configuration
        sCfg?.baseForegroundColor = incognito ? ThemeManager.incognitoSecondaryText : .secondaryLabel
        sCfg?.imageColorTransformer = UIConfigurationColorTransformer { _ in accent }
        searchButton.configuration = sCfg

        if incognito {
            incognitoBanner.backgroundColor = theme.cardColor
            incognitoBanner.layer.borderWidth = 1
            incognitoBanner.layer.borderColor = accent.withAlphaComponent(0.5).cgColor
            incognitoBannerIconBg.backgroundColor = theme.accentBackgroundColor
            incognitoBannerSubLabel.textColor = ThemeManager.incognitoSecondaryText
        } else {
            incognitoBanner.backgroundColor = .clear
            incognitoBanner.layer.borderWidth = 0
        }
        collectionView?.reloadData()
    }

    /// V5.5.0 : sections d'accueil fusionnant les sites affichés, triées par pertinence.
    private func mixedTrendingSections() async -> [TrendingSection] {
        let specs: [(String, ModernAPIService.RecommendationFeedMode, TrendingSection.Kind)] = [
            ("Tendances", .trending, .hot),
            ("Top du jour", .topDay, .mostViewed),
            ("Les mieux notées", .topRated, .topChannels),
            ("Nouveautés du jour", .recent, .recentlyFeatured)
        ]
        var out: [TrendingSection] = []
        for spec in specs {
            let page = await MultiSourceService.shared.recommendations(mode: spec.1, section: .home, page: 1)
            if !page.items.isEmpty {
                out.append(TrendingSection(title: spec.0, videos: Array(page.items.prefix(24)), kind: spec.2))
            }
        }
        return out
    }

    private func loadTrending() {
        guard !isLoading else { return }
        isLoading = true
        retryButton.isHidden = true
        loadEpoch += 1
        let epoch = loadEpoch
        let modeEpoch = IncognitoManager.shared.sessionEpoch
        if trendingSections.isEmpty && localSections.isEmpty {
            // V4.6.25 : squelette de chargement à la place du texte d'attente.
            statusLabel.isHidden = true
            skeletonHome.isHidden = false
            skeletonHome.setSkeletonAnimating(true)
        }

        Task { [weak self] in
            guard let self = self else { return }
            do {
                // V5.5.0 : l'accueil fusionne les sites affichés dans l'Accueil
                // (Réglages → Sites partenaires), triés par pertinence. Sinon comportement historique.
                let sections: [TrendingSection]
                if PlatformRegistry.shared.usesMixedFeeds(for: .home) {
                    sections = await self.mixedTrendingSections()
                } else {
                    sections = try await ModernAPIService.shared.trendingSections()
                }
                await MainActor.run {
                    // Réponse d'un autre mode ou d'un autre chargement : ignorée.
                    guard epoch == self.loadEpoch, modeEpoch == IncognitoManager.shared.sessionEpoch else { return }
                    self.trendingSections = sections
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.skeletonHome.setSkeletonAnimating(false)
                    self.skeletonHome.isHidden = true
                    self.statusLabel.isHidden = !sections.isEmpty || !self.localSections.isEmpty
                    self.statusLabel.text = sections.isEmpty ? "Aucune tendance disponible pour le moment." : nil
                    self.retryButton.isHidden = !sections.isEmpty
                    self.collectionView.reloadData()
                }
            } catch {
                await MainActor.run {
                    guard epoch == self.loadEpoch, modeEpoch == IncognitoManager.shared.sessionEpoch else { return }
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.skeletonHome.setSkeletonAnimating(false)
                    self.skeletonHome.isHidden = true
                    if self.trendingSections.isEmpty && !self.localSections.isEmpty {
                        // Hors ligne : les rangées locales restent affichées
                        self.statusLabel.isHidden = true
                        self.retryButton.isHidden = true
                        self.collectionView.reloadData()
                    } else if self.trendingSections.isEmpty {
                        self.statusLabel.text = error.localizedDescription
                        self.statusLabel.isHidden = false
                        self.retryButton.isHidden = false
                    }
                }
            }
        }
    }
}

extension HomeViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in cv: UICollectionView) -> Int { displaySections.count }

    func collectionView(_ cv: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        displaySections[section].videos.count
    }

    func collectionView(_ cv: UICollectionView, viewForSupplementaryElementOfKind kind: String, at ip: IndexPath) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader else { return UICollectionReusableView() }
        let header = cv.dequeueReusableSupplementaryView(ofKind: kind,
                                                         withReuseIdentifier: SectionHeaderView.reuseID,
                                                         for: ip) as! SectionHeaderView
        header.configure(displaySections[ip.section].title, incognito: IncognitoManager.shared.isActive)
        return header
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
        cell.configure(with: displaySections[ip.section].videos[ip.item])
        return cell
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        let video = displaySections[ip.section].videos[ip.item]
        presentVideo(video)
    }
}

extension HomeViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths where ip.section < displaySections.count && ip.item < displaySections[ip.section].videos.count {
            let video = displaySections[ip.section].videos[ip.item]
            if let url = VideoCell.rankedThumbnailURLs(for: video).first {
                NativeImageLoader.shared.prefetch(with: url)
            }
        }
    }
}

extension HomeViewController {
    private func presentVideo(_ video: Video) {
        let detail = VideoDetailViewController()
        detail.video = video
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }
}

final class SectionHeaderView: UICollectionReusableView {
    static let reuseID = "SectionHeader"
    private let bar = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        // V4.6.23 : petit trait d'accent avant le titre de section.
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.layer.cornerRadius = 2
        bar.layer.cornerCurve = .continuous
        addSubview(bar)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 20, weight: .bold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        addSubview(label)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            bar.centerYAnchor.constraint(equalTo: centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 4),
            bar.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ title: String, incognito: Bool = false) {
        label.text = title
        label.textColor = incognito ? ThemeManager.incognitoAccent : .label
        bar.backgroundColor = ThemeManager.shared.accentColor
    }
}
