//
//  AccountTabsViewController_V42.swift
//  calcul'ette
//
//  V41 (bêta) : carte « Vidéos hors ligne » toujours visible en haut de l'onglet Compte
//  (fonctionne sans connexion internet et sans compte) avec résumé en direct
//  (nombre, taille, téléchargements en cours en %).
//
//  V36: Native account hub (`Favoris` | `Historique` | `Playlists` | `Abonnements`):
//    - Fixes the `Historique` scroll overlay bug: `statusLabel` and `loginButton`
//      NEVER appear on top of already-loaded videos/items when scrolling to a later
//      page (`pg > 1` or non-empty list), and `lastPage = true` stops pagination cleanly.
//    - Dynamic accent color support via `ThemeManager.shared.accentColor`.
//

import UIKit

final class AccountTabsViewController: UIViewController {
    var presetSectionIndex: Int? = 0
    var screenTitle: String?

    private let segmented = UISegmentedControl(items: ["Favoris", "Historique", "Playlists", "Abonnements"])
    // V5.3.0 : filtre par plateforme de l'historique (uniquement sites connectés).
    private let historyFilterScroll = UIScrollView()
    private let historyFilterStack = UIStackView()
    private var historyFilterHeight: NSLayoutConstraint!
    private var historyFilterPlatform: PlatformID?
    private var historyEmptyPages = 0
    private let offlineCard = UIControl()
    private let offlineIcon = UIImageView()
    private let offlineTitle = UILabel()
    private let offlineSubtitle = UILabel()
    private let offlineChevron = UIImageView()
    // V42 : tuile « Mes enregistrements » (vidéos filmées pendant la lecture)
    private let recordingsTile = UIControl()
    private let recordingsCount = UILabel()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()
    private let loginButton = UIButton(type: .system)

    private var videos: [Video] = []
    private var playlists: [AccountPlaylist] = []
    private var subscriptions: [ProfileResult] = []
    private var currentSection = 0
    private var page = 1
    private var sectionGeneration = 0
    private var loading = false
    private var lastPage = false
    private var needsDirtyReload = false

    private var isConnected: Bool {
        AccountSession.shared.isLoggedIn
    }

    /// V5.3.0 : sites activés sur lesquels l'utilisateur est réellement connecté.
    private var connectedPlatforms: [PlatformID] {
        PlatformRegistry.shared.connectedPlatforms
    }

    private var hasAnyConnection: Bool {
        !connectedPlatforms.isEmpty
    }

    /// V5.3.0 : vidéos réellement affichées (historique filtré par plateforme).
    private var displayedVideos: [Video] {
        guard currentSection == 1, let p = historyFilterPlatform else { return videos }
        return videos.filter { $0.platform == p }
    }

    private var currentSectionHasItems: Bool {
        switch currentSection {
        case 0: return !videos.isEmpty
        case 1: return !displayedVideos.isEmpty
        case 2: return !playlists.isEmpty
        default: return !subscriptions.isEmpty
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor
        title = screenTitle ?? "Mon compte"
        navigationItem.largeTitleDisplayMode = .never
        setupOfflineCard()
        setupSegmented()
        setupHistoryFilter()
        setupCollectionView()
        setupStatusViews()
        updateNavigationItem()
        applyThemeAppearance()
        if let idx = presetSectionIndex, idx >= 0, idx < segmented.numberOfSegments {
            segmented.selectedSegmentIndex = idx
            currentSection = idx
        }
        registerNotifications()
        loadSection(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateOfflineCard()
        applyThemeAppearance()
        updateNavigationItem()
        // V5.0.0 : en incognito, l'onglet Compte n'affiche aucune donnée personnelle.
        if IncognitoManager.shared.isActive {
            loadSection(reset: true)
            return
        }
        // V4.6.19 : l'historique du compte est toujours rechargé à l'affichage,
        // notamment après une sortie du mode incognito.
        let dirty = needsDirtyReload
        needsDirtyReload = false
        let multi = AppSettings.shared.multiSiteEnabled
        if currentSection == 1 {
            loadSection(reset: true)
        } else if currentSection == 0 && (!isConnected || multi) {
            loadSection(reset: true)
        } else if dirty || multi {
            loadSection(reset: true)
        }
    }

    private func registerNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onSessionChanged), name: .didUpdateAccountSession, object: nil)
        nc.addObserver(self, selector: #selector(onFavoritesChanged), name: .didUpdateAccountFavorites, object: nil)
        nc.addObserver(self, selector: #selector(onHistoryChanged), name: .didUpdateWatchHistory, object: nil)
        nc.addObserver(self, selector: #selector(onPlaylistsChanged), name: .didUpdateAccountPlaylists, object: nil)
        nc.addObserver(self, selector: #selector(onSubscriptionsChanged), name: .didUpdateAccountSubscriptions, object: nil)
        nc.addObserver(self, selector: #selector(onSettingsChanged), name: .didUpdateAppSettings, object: nil)
        nc.addObserver(self, selector: #selector(onPlatformSettingsChanged), name: .platformSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(onIncognitoChanged), name: IncognitoManager.didChange, object: nil)
        // V5.6.0 : simple changement d'icône incognito → thème et barre seulement, pas de rechargement.
        nc.addObserver(self, selector: #selector(onSettingsChanged), name: .incognitoIconDidChange, object: nil)
        nc.addObserver(self, selector: #selector(updateOfflineCard), name: .didUpdateOfflineDownloads, object: nil)
        nc.addObserver(self, selector: #selector(onPositionsChanged), name: .didUpdatePlaybackPositions, object: nil)
    }

    // MARK: - V41 Vidéos hors ligne

    private func setupOfflineCard() {
        offlineCard.translatesAutoresizingMaskIntoConstraints = false
        offlineCard.backgroundColor = .secondarySystemGroupedBackground
        offlineCard.layer.cornerRadius = 14
        offlineCard.layer.cornerCurve = .continuous
        offlineCard.accessibilityLabel = "Vidéos hors ligne"
        offlineCard.accessibilityTraits = .button
        offlineCard.addTarget(self, action: #selector(onOfflineCardTap), for: .touchUpInside)
        offlineCard.addTarget(self, action: #selector(onOfflineCardDown), for: [.touchDown, .touchDragEnter])
        offlineCard.addTarget(self, action: #selector(onOfflineCardUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])

        let iconBg = UIView()
        iconBg.translatesAutoresizingMaskIntoConstraints = false
        iconBg.backgroundColor = ThemeManager.shared.accentColor
        iconBg.layer.cornerRadius = 10
        iconBg.layer.cornerCurve = .continuous
        iconBg.isUserInteractionEnabled = false
        iconBg.tag = 4101
        offlineIcon.image = UIImage(systemName: "arrow.down.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold))
        offlineIcon.tintColor = .white
        offlineIcon.translatesAutoresizingMaskIntoConstraints = false
        iconBg.addSubview(offlineIcon)

        offlineTitle.text = "Vidéos hors ligne"
        offlineTitle.font = .systemFont(ofSize: 16, weight: .semibold)
        offlineTitle.textColor = .label
        offlineSubtitle.font = .systemFont(ofSize: 12)
        offlineSubtitle.textColor = .secondaryLabel
        offlineSubtitle.numberOfLines = 1

        let texts = UIStackView(arrangedSubviews: [offlineTitle, offlineSubtitle])
        texts.axis = .vertical
        texts.spacing = 2
        texts.isUserInteractionEnabled = false
        texts.translatesAutoresizingMaskIntoConstraints = false

        offlineChevron.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        offlineChevron.tintColor = .tertiaryLabel
        offlineChevron.translatesAutoresizingMaskIntoConstraints = false

        offlineCard.addSubview(iconBg)
        offlineCard.addSubview(texts)
        offlineCard.addSubview(offlineChevron)
        view.addSubview(offlineCard)
        setupRecordingsTile()

        NSLayoutConstraint.activate([
            offlineCard.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            offlineCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            offlineCard.trailingAnchor.constraint(equalTo: recordingsTile.leadingAnchor, constant: -10),
            offlineCard.heightAnchor.constraint(equalToConstant: 58),

            iconBg.leadingAnchor.constraint(equalTo: offlineCard.leadingAnchor, constant: 12),
            iconBg.centerYAnchor.constraint(equalTo: offlineCard.centerYAnchor),
            iconBg.widthAnchor.constraint(equalToConstant: 36),
            iconBg.heightAnchor.constraint(equalToConstant: 36),
            offlineIcon.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            offlineIcon.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor),

            texts.leadingAnchor.constraint(equalTo: iconBg.trailingAnchor, constant: 12),
            texts.centerYAnchor.constraint(equalTo: offlineCard.centerYAnchor),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: offlineChevron.leadingAnchor, constant: -8),

            offlineChevron.trailingAnchor.constraint(equalTo: offlineCard.trailingAnchor, constant: -14),
            offlineChevron.centerYAnchor.constraint(equalTo: offlineCard.centerYAnchor)
        ])
        updateOfflineCard()
    }

    @objc private func updateOfflineCard() {
        offlineSubtitle.text = OfflineDownloadManager.shared.summaryText
        offlineCard.viewWithTag(4101)?.backgroundColor = ThemeManager.shared.accentColor
    }

    @objc private func onOfflineCardDown() {
        UIView.animate(withDuration: 0.12) { self.offlineCard.alpha = 0.6 }
    }

    @objc private func onOfflineCardUp() {
        UIView.animate(withDuration: 0.18) { self.offlineCard.alpha = 1 }
    }

    @objc private func onOfflineCardTap() {
        ThemeManager.shared.haptic()
        openOfflineVideos(animated: true)
    }

    private func setupRecordingsTile() {
        recordingsTile.translatesAutoresizingMaskIntoConstraints = false
        recordingsTile.backgroundColor = .secondarySystemGroupedBackground
        recordingsTile.layer.cornerRadius = 14
        recordingsTile.layer.cornerCurve = .continuous
        recordingsTile.accessibilityLabel = "Mes enregistrements"
        recordingsTile.accessibilityTraits = .button
        recordingsTile.addTarget(self, action: #selector(onRecordingsTap), for: .touchUpInside)
        recordingsTile.addTarget(self, action: #selector(onRecordingsDown), for: [.touchDown, .touchDragEnter])
        recordingsTile.addTarget(self, action: #selector(onRecordingsUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])

        let icon = UIImageView(image: UIImage(systemName: "video.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold)))
        icon.tintColor = .systemRed
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.isUserInteractionEnabled = false
        recordingsCount.font = .systemFont(ofSize: 11, weight: .semibold)
        recordingsCount.textColor = .secondaryLabel
        recordingsCount.textAlignment = .center
        recordingsCount.translatesAutoresizingMaskIntoConstraints = false
        recordingsTile.addSubview(icon)
        recordingsTile.addSubview(recordingsCount)
        view.addSubview(recordingsTile)
        NSLayoutConstraint.activate([
            recordingsTile.topAnchor.constraint(equalTo: offlineCard.topAnchor),
            recordingsTile.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            recordingsTile.widthAnchor.constraint(equalToConstant: 64),
            recordingsTile.heightAnchor.constraint(equalToConstant: 58),
            icon.centerXAnchor.constraint(equalTo: recordingsTile.centerXAnchor),
            icon.topAnchor.constraint(equalTo: recordingsTile.topAnchor, constant: 11),
            recordingsCount.centerXAnchor.constraint(equalTo: recordingsTile.centerXAnchor),
            recordingsCount.bottomAnchor.constraint(equalTo: recordingsTile.bottomAnchor, constant: -8),
            recordingsCount.widthAnchor.constraint(lessThanOrEqualTo: recordingsTile.widthAnchor, constant: -6)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(updateRecordingsTile), name: .didUpdateCameraRecordings, object: nil)
        updateRecordingsTile()
    }

    @objc private func updateRecordingsTile() {
        let n = CameraRecordingStore.shared.recordings.count
        recordingsCount.text = n == 0 ? "Vidéos" : "\(n) vidéo\(n > 1 ? "s" : "")"
        recordingsTile.accessibilityValue = CameraRecordingStore.shared.summaryText
    }

    @objc private func onRecordingsDown() {
        UIView.animate(withDuration: 0.12) { self.recordingsTile.alpha = 0.6 }
    }

    @objc private func onRecordingsUp() {
        UIView.animate(withDuration: 0.18) { self.recordingsTile.alpha = 1 }
    }

    @objc private func onRecordingsTap() {
        ThemeManager.shared.haptic()
        if navigationController?.topViewController is CameraRecordingsViewController { return }
        navigationController?.pushViewController(CameraRecordingsViewController(), animated: true)
    }

    func openOfflineVideos(animated: Bool) {
        if navigationController?.topViewController is OfflineVideosViewController { return }
        navigationController?.popToRootViewController(animated: false)
        navigationController?.pushViewController(OfflineVideosViewController(), animated: animated)
    }

    @objc private func onPositionsChanged() {
        guard (currentSection == 0 || currentSection == 1), let ds = dataSource else { return }
        var snap = ds.snapshot()
        guard snap.numberOfItems > 0 else { return }
        snap.reloadItems(snap.itemIdentifiers)
        ds.apply(snap, animatingDifferences: false)
    }

    // MARK: - Setup

    private func setupSegmented() {
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.selectedSegmentIndex = 0
        segmented.addTarget(self, action: #selector(onSegmentChanged), for: .valueChanged)
        view.addSubview(segmented)
        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: offlineCard.bottomAnchor, constant: 10),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            segmented.heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    /// V5.3.0 : barre de filtres par plateforme (visible seulement dans l'historique).
    private func setupHistoryFilter() {
        historyFilterScroll.translatesAutoresizingMaskIntoConstraints = false
        historyFilterScroll.showsHorizontalScrollIndicator = false
        historyFilterScroll.showsVerticalScrollIndicator = false
        historyFilterScroll.alwaysBounceHorizontal = false
        historyFilterScroll.clipsToBounds = false
        historyFilterScroll.isHidden = true
        view.addSubview(historyFilterScroll)

        historyFilterStack.translatesAutoresizingMaskIntoConstraints = false
        historyFilterStack.axis = .horizontal
        historyFilterStack.spacing = 8
        historyFilterStack.alignment = .center
        historyFilterScroll.addSubview(historyFilterStack)

        historyFilterHeight = historyFilterScroll.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            historyFilterScroll.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 8),
            historyFilterScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            historyFilterScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            historyFilterHeight,

            historyFilterStack.topAnchor.constraint(equalTo: historyFilterScroll.contentLayoutGuide.topAnchor),
            historyFilterStack.bottomAnchor.constraint(equalTo: historyFilterScroll.contentLayoutGuide.bottomAnchor),
            historyFilterStack.leadingAnchor.constraint(equalTo: historyFilterScroll.contentLayoutGuide.leadingAnchor, constant: 16),
            historyFilterStack.trailingAnchor.constraint(equalTo: historyFilterScroll.contentLayoutGuide.trailingAnchor, constant: -16),
            historyFilterStack.heightAnchor.constraint(equalTo: historyFilterScroll.frameLayoutGuide.heightAnchor)
        ])
    }

    /// V5.3.0 : reconstruit les puces « Toutes » + un site par plateforme connectée.
    private func rebuildHistoryFilter() {
        let connected = connectedPlatforms
        if let current = historyFilterPlatform, !connected.contains(current) {
            historyFilterPlatform = nil
        }
        let show = currentSection == 1 && !connected.isEmpty
        historyFilterScroll.isHidden = !show
        historyFilterHeight.constant = show ? 36 : 0
        historyFilterStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard show else { return }

        let all = makeHistoryFilterButton(title: "Toutes", selected: historyFilterPlatform == nil)
        all.tag = -1
        all.addTarget(self, action: #selector(onHistoryFilterTap(_:)), for: .touchUpInside)
        historyFilterStack.addArrangedSubview(all)
        for (i, platform) in connected.enumerated() {
            let b = makeHistoryFilterButton(title: platform.displayName, selected: historyFilterPlatform == platform)
            b.tag = i
            b.addTarget(self, action: #selector(onHistoryFilterTap(_:)), for: .touchUpInside)
            historyFilterStack.addArrangedSubview(b)
        }
        historyFilterStack.layoutIfNeeded()
    }

    private func makeHistoryFilterButton(title: String, selected: Bool) -> UIButton {
        var cfg = UIButton.Configuration.filled()
        cfg.title = title
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 13, bottom: 6, trailing: 13)
        cfg.baseBackgroundColor = selected ? ThemeManager.shared.accentColor : ThemeManager.shared.cardColor
        cfg.baseForegroundColor = selected ? .white : .label
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = UIFont.systemFont(ofSize: 13, weight: selected ? .semibold : .medium)
            return out
        }
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 32).isActive = true
        b.accessibilityTraits = selected ? [.button, .selected] : .button
        return b
    }

    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.keyboardDismissMode = .onDrag
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileCell.self, forCellWithReuseIdentifier: ProfileCell.reuseID)
        collectionView.register(PlaylistCell.self, forCellWithReuseIdentifier: PlaylistCell.reuseID)

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: historyFilterScroll.bottomAnchor, constant: 6),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            switch self.currentSection {
            case 0, 1:
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                if let v = self.displayedVideos.first(where: { $0.globalID == id }) {
                    // V5.0.0 : dans l'historique, le logo du site est toujours affiché en haut à gauche.
                    cell.configure(with: v, forcePlatformBadge: self.currentSection == 1)
                }
                return cell
            case 2:
                let cell = cv.dequeueReusableCell(withReuseIdentifier: PlaylistCell.reuseID, for: ip) as! PlaylistCell
                if let p = self.playlists.first(where: { "pl:" + $0.id == id }) { cell.configure(with: p) }
                return cell
            default:
                let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileCell.reuseID, for: ip) as! ProfileCell
                if let p = self.subscriptions.first(where: { "sub:" + $0.id == id }) {
                    cell.configure(with: p, kind: p.kind)
                }
                return cell
            }
        }
    }

    private func setupStatusViews() {
        view.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.textColor = .secondaryLabel
        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true

        var cfg = UIButton.Configuration.filled()
        cfg.title = "Se connecter"
        cfg.image = UIImage(systemName: "person.crop.circle.badge.checkmark")
        cfg.imagePadding = 8
        cfg.buttonSize = .large
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = ThemeManager.shared.accentColor
        cfg.baseForegroundColor = .white
        loginButton.configuration = cfg
        loginButton.translatesAutoresizingMaskIntoConstraints = false
        loginButton.isHidden = true
        loginButton.addTarget(self, action: #selector(onLoginTap), for: .touchUpInside)

        view.addSubview(loginButton)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -40),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),

            loginButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 16),
            loginButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loginButton.widthAnchor.constraint(equalToConstant: 240),
            loginButton.heightAnchor.constraint(equalToConstant: 50)
        ])
    }

    private func updateLoginButtonAccent() {
        var cfg = loginButton.configuration
        cfg?.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
        cfg?.baseForegroundColor = ThemeManager.shared.accentForegroundColor
        loginButton.configuration = cfg
        let iconBg = offlineCard.viewWithTag(4101)
        iconBg?.backgroundColor = ThemeManager.shared.accentBackgroundColor
        offlineIcon.tintColor = ThemeManager.shared.accentForegroundColor
    }

    /// V4.6.23 : cartes, tuile et segments assortis au thème (et à l'identité violette
    /// en incognito).
    private func applyThemeAppearance() {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        view.backgroundColor = theme.backgroundColor
        ThemeManager.styleSegmentedControl(segmented)
        for card in [offlineCard, recordingsTile] {
            card.backgroundColor = theme.cardColor
            card.layer.cornerRadius = 16
            card.layer.borderWidth = incognito ? 1 : 0.6
            card.layer.borderColor = theme.cardBorderColor.cgColor
        }
        offlineTitle.textColor = .label
        offlineSubtitle.textColor = theme.secondaryLabelColor
        recordingsCount.textColor = theme.secondaryLabelColor
        updateLoginButtonAccent()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            applyThemeAppearance()
        }
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] _, env in
            guard let self = self else { return nil }
            let containerWidth = max(320, env.container.effectiveContentSize.width)
            switch self.currentSection {
            case 2:
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                    heightDimension: .fractionalHeight(1)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .absolute(80)),
                                                               subitems: [item])
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 24, trailing: 16)
                s.interGroupSpacing = 10
                return s
            case 3:
                let columns = containerWidth >= 680 ? 5 : 3
                let cardWidth = floor((containerWidth - 20) / CGFloat(columns)) - 10
                let rowHeight = ceil(cardWidth * 0.68 + 68)
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                                    heightDimension: .fractionalHeight(1)))
                item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .absolute(rowHeight)),
                                                               subitems: Array(repeating: item, count: columns))
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 24, trailing: 10)
                return s
            default:
                let columns = containerWidth >= 680 ? 3 : 2
                let cardWidth = floor((containerWidth - 20) / CGFloat(columns)) - 10
                let rowHeight = VideoCell.preferredHeight(forWidth: cardWidth) + 10
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                                    heightDimension: .fractionalHeight(1)))
                item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .absolute(rowHeight)),
                                                               subitems: Array(repeating: item, count: columns))
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 24, trailing: 10)
                return s
            }
        }
    }

    private func updateNavigationItem() {
        let connected = isConnected
        let image = UIImage(systemName: connected ? "person.crop.circle.badge.xmark" : "person.crop.circle.badge.plus")
        let authItem = UIBarButtonItem(image: image, style: .plain, target: self,
                                       action: connected ? #selector(onLogoutTap) : #selector(onLoginTap))
        authItem.accessibilityLabel = connected ? "Se déconnecter" : "Se connecter"

        // V4.6.23 : les Réglages ne sont pas accessibles en incognito.
        var items: [UIBarButtonItem] = []
        // V5.0.0 : en incognito, ni réglages, ni compte, ni suppression d'historique.
        if !IncognitoManager.shared.isActive {
            let gearItem = UIBarButtonItem(
                image: UIImage(systemName: "gearshape"),
                style: .plain,
                target: self,
                action: #selector(onSettingsGearTap)
            )
            gearItem.accessibilityLabel = "Paramètres"
            items.append(gearItem)
            items.append(authItem)
            // V4.6.19 : bouton « Supprimer l'historique » dans l'onglet Historique.
            if currentSection == 1 {
                let trashItem = UIBarButtonItem(
                    image: UIImage(systemName: "trash"),
                    style: .plain,
                    target: self,
                    action: #selector(onClearHistoryTap)
                )
                trashItem.accessibilityLabel = "Supprimer l'historique"
                items.append(trashItem)
            }
        }
        navigationItem.rightBarButtonItems = items
    }

    // MARK: - Data

    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        switch currentSection {
        case 0, 1:
            snap.appendItems(displayedVideos.map { $0.globalID }, toSection: 0)
        case 2:
            snap.appendItems(playlists.map { "pl:" + $0.id }, toSection: 0)
        default:
            snap.appendItems(subscriptions.map { "sub:" + $0.id }, toSection: 0)
        }
        dataSource.apply(snap, animatingDifferences: false)

        let empty = snap.numberOfItems == 0
        var btnCfg = loginButton.configuration
        btnCfg?.title = "Se connecter"
        btnCfg?.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
        btnCfg?.baseForegroundColor = ThemeManager.shared.accentForegroundColor
        loginButton.configuration = btnCfg

        // V36 guarantee: NEVER show statusLabel or loginButton on top of non-empty content!
        guard empty else {
            statusLabel.isHidden = true
            loginButton.isHidden = true
            return
        }

        // V5.0.0 : aucune donnée personnelle ni historique en incognito.
        if IncognitoManager.shared.isActive {
            statusLabel.text = "Les favoris, l'historique, les playlists et les abonnements ne sont pas disponibles en mode incognito."
            statusLabel.isHidden = false
            loginButton.isHidden = true
            return
        }

        // V5.3.0 : l'historique n'affiche QUE les vidéos des sites connectés.
        if currentSection == 1 {
            let connected = connectedPlatforms
            if connected.isEmpty {
                statusLabel.text = "L'historique n'affiche que les vidéos des sites sur lesquels vous êtes connecté.\nConnectez-vous à un site (Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang, Eporner) pour voir votre historique."
                statusLabel.isHidden = false
                if !isConnected {
                    btnCfg?.title = "Se connecter"
                    btnCfg?.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
                    btnCfg?.baseForegroundColor = ThemeManager.shared.accentForegroundColor
                    loginButton.configuration = btnCfg
                    loginButton.isHidden = false
                } else {
                    loginButton.isHidden = true
                }
                return
            }
            if let p = historyFilterPlatform {
                statusLabel.text = "Aucune vidéo \(p.displayName) dans votre historique."
                statusLabel.isHidden = false
                loginButton.isHidden = true
                return
            }
            if loading {
                statusLabel.isHidden = false
            } else {
                statusLabel.text = "Aucune vidéo dans l'historique de vos sites connectés.\nUne vidéo est ajoutée lorsque vous lancez sa lecture."
                statusLabel.isHidden = false
            }
            loginButton.isHidden = true
            return
        }

        if currentSection == 0 && !isConnected && !hasAnyConnection {
            statusLabel.text = "Vos vidéos enregistrées apparaîtront ici.\nConnectez-vous pour retrouver vos favoris du compte."
            statusLabel.isHidden = false
            loginButton.isHidden = false
        } else if !isConnected && currentSection != 0 {
            statusLabel.text = "Connectez-vous pour accéder à cette section."
            statusLabel.isHidden = false
            loginButton.isHidden = false
        } else if !loading {
            statusLabel.text = (currentSection == 3)
                ? "Aucun abonnement trouvé sur votre compte."
                : "Aucun contenu dans cette section."
            statusLabel.isHidden = false
            loginButton.isHidden = true
        } else {
            statusLabel.isHidden = false
            loginButton.isHidden = true
        }
    }

    /// V5.4.0 : ordre fiable de l'historique local.
    /// 1) Vidéos datées (lues depuis la V5.0.0), de la plus récente à la plus ancienne.
    /// 2) Vidéos sans date (anciennes versions de l'app), dans leur ordre d'enregistrement.
    /// Une vidéo sans date ne prend JAMAIS la date « maintenant » : sinon elle passait
    /// au-dessus de la vidéo qui vient d'être lue (et la nouvelle lecture atterrissait
    /// au milieu de l'historique).
    private func orderedLocalHistory(_ videos: [Video]) -> [Video] {
        let filtered = UserBookmarks.shared.filterHiddenHistory(videos)
        var seen = Set<String>()
        let unique = filtered.filter { seen.insert($0.globalID).inserted }
        var dated: [(video: Video, date: Date)] = []
        var undated: [Video] = []
        for v in unique {
            if let d = UserBookmarks.shared.watchedDate(for: v.globalID) {
                dated.append((v, d))
            } else {
                undated.append(v)
            }
        }
        dated.sort { $0.date > $1.date }
        return dated.map { $0.video } + undated
    }

    /// V5.4.0 : fusionne l'historique local et l'historique des comptes.
    /// Les vidéos lues sur cet appareil (datées) restent en tête, puis les vidéos sans
    /// date, puis celles présentes uniquement dans l'historique du compte (dans l'ordre
    /// du serveur). Une vidéo qui vient d'être lue est donc toujours la première.
    private func mergedHistory(remote: [Video], local: [Video]) -> [Video] {
        let localOrdered = orderedLocalHistory(local)
        let localIDs = Set(localOrdered.map { $0.globalID })
        let remoteOnly = UserBookmarks.shared.filterHiddenHistory(remote)
            .filter { !localIDs.contains($0.globalID) }
        var seen = Set<String>()
        return (localOrdered + remoteOnly).filter { seen.insert($0.globalID).inserted }
    }

    private func loadSection(reset: Bool) {
        if !reset && loading { return }
        // V5.6.0 : toute nouvelle demande invalide les chargements en vol, y compris
        // quand on entre en incognito (aucune donnée de compte ne doit arriver après).
        sectionGeneration += 1
        let gen = sectionGeneration
        if reset {
            page = 1
            videos = []
            playlists = []
            subscriptions = []
            lastPage = false
            historyEmptyPages = 0
            rebuildHistoryFilter()
            applySnapshot()
        }
        // V5.0.0 : aucune donnée personnelle ni historique en incognito.
        if IncognitoManager.shared.isActive {
            loading = false
            videos = []
            playlists = []
            subscriptions = []
            lastPage = true
            applySnapshot()
            refreshControl.endRefreshing()
            return
        }
        loading = true
        let multi = AppSettings.shared.multiSiteEnabled

        // V5.0.0 : en mode Pornhub seul, les listes locales restent accessibles sans compte.
        if !multi && currentSection == 0 && !isConnected {
            loading = false
            videos = UserBookmarks.shared.getSavedVideos()
            lastPage = true
            applySnapshot()
            refreshControl.endRefreshing()
            return
        }

        // V5.3.0 : historique = uniquement les sites connectés. Aucun site connecté → liste vide.
        if currentSection == 1 && !hasAnyConnection {
            loading = false
            videos = []
            lastPage = true
            applySnapshot()
            refreshControl.endRefreshing()
            return
        }

        if !multi && !isConnected {
            loading = false
            applySnapshot()
            refreshControl.endRefreshing()
            return
        }

        let section = currentSection
        // V4.6.19 : la page n'avance qu'après un chargement réussi (évite les pages sautées).
        let pg = reset ? 1 : page + 1
        if pg == 1 && !currentSectionHasItems {
            statusLabel.text = "Chargement…"
            statusLabel.isHidden = false
        } else {
            statusLabel.isHidden = true
        }
        loginButton.isHidden = true

        Task { [weak self] in
            guard let self = self else { return }
            do {
                var loadedVideos: [Video] = []
                var loadedPlaylists: [AccountPlaylist] = []
                var loadedSubs: [ProfileResult] = []
                var remoteHasMore: Bool?
                var historyError: Error?
                if multi {
                    // V5.0.0 : agrégation équitable de tous les sites activés.
                    switch section {
                    case 0:
                        let res = await MultiSourceService.shared.favoriteVideos(page: pg)
                        loadedVideos = res.items
                        remoteHasMore = res.hasMore
                    case 1:
                        // V5.3.0 : agrégation des sites connectés uniquement.
                        let res = await MultiSourceService.shared.historyVideos(page: pg)
                        loadedVideos = res.items
                        remoteHasMore = res.hasMore
                    case 2:
                        loadedPlaylists = await MultiSourceService.shared.playlists(page: pg)
                    default:
                        let res = await MultiSourceService.shared.subscriptionProfiles(page: pg)
                        loadedSubs = res.items
                        remoteHasMore = res.hasMore
                    }
                } else {
                    let username = await ModernAPIService.shared.ensureUsername()
                    switch section {
                    case 0:
                        loadedVideos = try await ModernAPIService.shared.accountVideos(section: .favorites, username: username, page: pg)
                    case 1:
                        // V5.3.0 : si le serveur échoue, on affiche quand même l'historique local
                        // des sites connectés au lieu de tout masquer derrière une erreur.
                        do {
                            loadedVideos = try await ModernAPIService.shared.accountVideos(section: .history, username: username, page: pg)
                        } catch {
                            loadedVideos = []
                            historyError = error
                        }
                    case 2:
                        loadedPlaylists = try await ModernAPIService.shared.accountPlaylists(username: username, page: pg)
                    default:
                        loadedSubs = try await ModernAPIService.shared.accountSubscriptions(username: username, page: pg)
                    }
                }
                await MainActor.run {
                    guard gen == self.sectionGeneration, section == self.currentSection,
                          !IncognitoManager.shared.isActive else { return }
                    self.loading = false
                    self.page = pg
                    self.refreshControl.endRefreshing()
                    var continueHistoryPaging = false
                    switch section {
                    case 0, 1:
                        var incoming = loadedVideos
                        if section == 0 {
                            // V5.0.0 : favoris locaux de tous les sites en tête, puis favoris des comptes.
                            if pg == 1 {
                                let local = UserBookmarks.shared.getSavedVideos()
                                let localIDs = Set(local.map { $0.globalID })
                                incoming = local + incoming.filter { !localIDs.contains($0.globalID) }
                            }
                        } else {
                            // V5.3.0 : historique fusionné (local + comptes) limité aux sites
                            // connectés, trié par date de lecture la plus récente.
                            let connectedSet = Set(self.connectedPlatforms)
                            let localHistory = UserBookmarks.shared.getWatchedVideos().filter { connectedSet.contains($0.platform) }
                            incoming = incoming.filter { connectedSet.contains($0.platform) }
                            incoming = UserBookmarks.shared.filterHiddenHistory(incoming)
                            if pg == 1 {
                                incoming = self.mergedHistory(remote: incoming, local: localHistory)
                            } else {
                                incoming = self.mergedHistory(remote: incoming, local: [])
                            }
                        }
                        let known = Set(self.videos.map { $0.globalID })
                        var seen = known
                        let unique = incoming.filter { seen.insert($0.globalID).inserted }
                        self.videos.append(contentsOf: unique)
                        if section == 1 {
                            // V5.3.0 : pagination robuste de l'historique. Une page sans
                            // nouveauté (masquée/doublon) enchaîne sur la suivante, bornée.
                            if let more = remoteHasMore {
                                if !more {
                                    self.lastPage = true
                                } else if !unique.isEmpty {
                                    self.historyEmptyPages = 0
                                    self.lastPage = pg >= 100
                                } else {
                                    self.historyEmptyPages += 1
                                    self.lastPage = pg >= 100 || self.historyEmptyPages >= 6
                                    continueHistoryPaging = !self.lastPage
                                }
                            } else if loadedVideos.isEmpty {
                                self.lastPage = true
                            } else if unique.isEmpty {
                                self.historyEmptyPages += 1
                                self.lastPage = pg >= 100 || self.historyEmptyPages >= 3
                                continueHistoryPaging = !self.lastPage
                            } else {
                                self.historyEmptyPages = 0
                                self.lastPage = pg >= 100
                            }
                        } else if let more = remoteHasMore {
                            self.lastPage = !more || unique.isEmpty || pg >= 100
                        } else if loadedVideos.isEmpty {
                            self.lastPage = true
                        } else if unique.isEmpty {
                            self.lastPage = !incoming.isEmpty || pg >= 100
                        } else {
                            self.lastPage = pg >= 100
                        }
                    case 2:
                        let known = Set(self.playlists.map { $0.id })
                        let unique = loadedPlaylists.filter { !known.contains($0.id) }
                        self.playlists.append(contentsOf: unique)
                        self.lastPage = loadedPlaylists.isEmpty || unique.isEmpty || pg >= 100
                    default:
                        let known = Set(self.subscriptions.map { $0.id })
                        let unique = loadedSubs.filter { !known.contains($0.id) }
                        self.subscriptions.append(contentsOf: unique)
                        if let more = remoteHasMore {
                            self.lastPage = !more || unique.isEmpty || pg >= 100
                        } else {
                            self.lastPage = loadedSubs.isEmpty || unique.isEmpty || pg >= 100
                        }
                    }
                    self.applySnapshot()
                    if section == 1, self.videos.isEmpty, let err = historyError {
                        self.statusLabel.text = err.localizedDescription
                        self.statusLabel.isHidden = false
                        if case ModernAPIError.sessionExpired = err {
                            var cfg = self.loginButton.configuration
                            cfg?.title = "Se reconnecter"
                            cfg?.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
                            cfg?.baseForegroundColor = ThemeManager.shared.accentForegroundColor
                            self.loginButton.configuration = cfg
                            self.loginButton.isHidden = false
                        }
                    }
                    if continueHistoryPaging {
                        DispatchQueue.main.async { [weak self] in self?.loadSection(reset: false) }
                    }
                }
            } catch {
                await MainActor.run {
                    guard gen == self.sectionGeneration, section == self.currentSection,
                          !IncognitoManager.shared.isActive else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()

                    // V36 FIX: When scrolling (`pg > 1`) or when videos/items are ALREADY loaded on screen,
                    // NEVER float an error/session label over the grid! La page n'est pas avancée,
                    // donc un nouveau scroll permet de réessayer.
                    if pg > 1 || self.currentSectionHasItems {
                        self.statusLabel.isHidden = true
                        self.loginButton.isHidden = true
                        return
                    }

                    self.statusLabel.text = error.localizedDescription
                    self.statusLabel.isHidden = false
                    if case ModernAPIError.sessionExpired = error {
                        var cfg = self.loginButton.configuration
                        cfg?.title = "Se reconnecter"
                        cfg?.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
                        cfg?.baseForegroundColor = ThemeManager.shared.accentForegroundColor
                        self.loginButton.configuration = cfg
                        self.loginButton.isHidden = false
                    } else {
                        self.loginButton.isHidden = true
                    }
                }
            }
        }
    }

    // MARK: - Actions & Notifications

    @objc private func onSegmentChanged() {
        ThemeManager.shared.haptic()
        currentSection = segmented.selectedSegmentIndex
        updateNavigationItem()
        rebuildHistoryFilter()
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        loadSection(reset: true)
    }

    /// V5.3.0 : sélection d'une puce de filtre de l'historique.
    @objc private func onHistoryFilterTap(_ sender: UIButton) {
        ThemeManager.shared.haptic()
        if sender.tag < 0 {
            historyFilterPlatform = nil
        } else {
            let connected = connectedPlatforms
            guard sender.tag < connected.count else { return }
            historyFilterPlatform = connected[sender.tag]
        }
        rebuildHistoryFilter()
        applySnapshot()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    @objc private func onRefresh() {
        loadSection(reset: true)
    }

    @objc private func onSettingsChanged() {
        applyThemeAppearance()
        updateNavigationItem()
    }

    /// V5.0.0 : changement de sites partenaires → recharge le mix.
    @objc private func onPlatformSettingsChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            loadSection(reset: true)
        } else {
            needsDirtyReload = true
        }
    }

    @objc private func onIncognitoChanged() {
        // V4.6.23 : l'engrenage disparaît en incognito, les cartes changent de couleur.
        applyThemeAppearance()
        updateNavigationItem()
        updateOfflineCard()
        // V5.0.0 : en incognito, on vide l'onglet ; à la sortie, on recharge.
        if IncognitoManager.shared.isActive {
            loadSection(reset: true)
        } else {
            reloadAfterIncognitoExit()
        }
    }

    /// V4.6.19 : appelé par la barre d'onglets à la sortie du mode incognito.
    func reloadAfterIncognitoExit() {
        guard isViewLoaded else { return }
        if currentSection == 1 || isConnected || AppSettings.shared.multiSiteEnabled {
            needsDirtyReload = false
            loadSection(reset: true)
        }
    }

    // MARK: - V4.6.19 Suppression de l'historique

    @objc private func onClearHistoryTap() {
        ThemeManager.shared.haptic()
        let connected = isConnected
        let message = connected
            ? "Tout l'historique de l'app et du compte sera supprimé."
            : "Tout l'historique local sera supprimé."
        let alert = UIAlertController(title: "Supprimer tout l'historique ?", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Supprimer", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            // V5.3.0 : identifiants globaux uniquement (pas de collision entre sites).
            let serverIDs = Array(Set(self.videos.map { $0.globalID }))
            UserBookmarks.shared.clearWatchedVideos(hiding: serverIDs)
            self.videos.removeAll()
            self.lastPage = true
            self.applySnapshot()
            self.showAccountToast("Historique supprimé")
            guard connected else { return }
            Task { [weak self] in
                let deleted = await ModernAPIService.shared.deleteAllHistoryEntries()
                await MainActor.run {
                    self?.showAccountToast(deleted > 0
                        ? "Historique du compte supprimé"
                        : "Historique local supprimé (compte : non confirmé)")
                }
            }
        })
        present(alert, animated: true)
    }

    private func deleteHistoryVideo(_ v: Video) {
        // V5.0.0 : suppression locale (toutes plateformes) + compte Pornhub uniquement.
        let deleteRemote = isConnected && v.platform == .pornhub
        UserBookmarks.shared.removeWatchedVideo(v)
        videos.removeAll { $0.globalID == v.globalID }
        applySnapshot()
        guard deleteRemote else {
            showAccountToast("Supprimé de l'historique")
            return
        }
        Task { [weak self] in
            let ok = await ModernAPIService.shared.deleteHistoryEntry(viewKey: v.videoID)
            await MainActor.run {
                self?.showAccountToast(ok ? "Supprimé de l'historique" : "Supprimé localement (compte : non confirmé)")
            }
        }
    }

    @objc private func onLoginTap() {
        ThemeManager.shared.haptic()
        let login = LoginViewController()
        login.delegate = self
        login.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            login.sheetPresentationController?.detents = [.large()]
            login.sheetPresentationController?.prefersGrabberVisible = true
            login.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(login, animated: true)
    }

    @objc private func onLogoutTap() {
        ThemeManager.shared.haptic()
        let username = AccountSession.shared.accountUsername
        let subtitle = username.isEmpty
            ? "Vos vidéos enregistrées localement seront conservées."
            : "Compte connecté : \(username)\nVos vidéos enregistrées localement seront conservées."
        let alert = UIAlertController(title: "Se déconnecter ?",
                                      message: subtitle,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Se déconnecter", style: .destructive) { [weak self] _ in
            AccountSession.shared.logout {
                self?.updateNavigationItem()
                self?.loadSection(reset: true)
            }
        })
        present(alert, animated: true)
    }

    @objc private func onSessionChanged() {
        updateNavigationItem()
        loadSection(reset: true)
    }

    @objc private func onFavoritesChanged() {
        if currentSection == 0 {
            if isViewLoaded && view.window != nil {
                loadSection(reset: true)
            } else {
                needsDirtyReload = true
            }
        }
    }

    @objc private func onHistoryChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.currentSection == 1 {
                if self.isViewLoaded && self.view.window != nil {
                    // V5.3.0 : fusion locale en place (pas de rechargement complet
                    // qui faisait sauter la grille et perdait les pages déjà chargées).
                    self.mergeLocalHistoryInPlace()
                } else {
                    self.needsDirtyReload = true
                }
            }
        }
    }

    /// V5.4.0 : ajoute / met à jour les vidéos regardées localement en tête de
    /// l'historique, uniquement pour les sites connectés et sans doublon.
    private func mergeLocalHistoryInPlace() {
        guard currentSection == 1, hasAnyConnection else { return }
        let connectedSet = Set(connectedPlatforms)
        let local = orderedLocalHistory(UserBookmarks.shared.getWatchedVideos().filter { connectedSet.contains($0.platform) })
        let existingByID = Dictionary(videos.map { ($0.globalID, $0) }, uniquingKeysWith: { first, _ in first })
        let localVideos = local.map { existingByID[$0.globalID] ?? $0 }
        let localIDs = Set(localVideos.map { $0.globalID })
        let remoteKept = UserBookmarks.shared.filterHiddenHistory(videos.filter { !localIDs.contains($0.globalID) })
        var seen = Set<String>()
        videos = (localVideos + remoteKept).filter { seen.insert($0.globalID).inserted }
        applySnapshot()
    }

    @objc private func onSettingsGearTap() {
        guard !IncognitoManager.shared.isActive else { return }
        ThemeManager.shared.haptic()
        let settings = SettingsViewController_V37()
        navigationController?.pushViewController(settings, animated: true)
    }

    @objc private func onPlaylistsChanged() {
        if currentSection == 2 {
            if isViewLoaded && view.window != nil {
                loadSection(reset: true)
            } else {
                needsDirtyReload = true
            }
        }
    }

    @objc private func onSubscriptionsChanged() {
        if currentSection == 3 {
            if isViewLoaded && view.window != nil {
                loadSection(reset: true)
            } else {
                needsDirtyReload = true
            }
        }
    }
}

extension AccountTabsViewController: LoginViewControllerDelegate {
    func loginDidSucceed() {
        dismiss(animated: true) { [weak self] in
            guard let self = self else { return }
            self.updateNavigationItem()
            self.loadSection(reset: true)
        }
    }

    func loginDidCancel() {
        dismiss(animated: true)
    }
}

extension AccountTabsViewController: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        guard let id = dataSource.itemIdentifier(for: ip) else { return }
        switch currentSection {
        case 0, 1:
            if let v = displayedVideos.first(where: { $0.globalID == id }) {
                let d = VideoDetailViewController()
                d.video = v
                d.modalPresentationStyle = .pageSheet
                if #available(iOS 15.0, *) {
                    d.sheetPresentationController?.detents = [.large()]
                    d.sheetPresentationController?.prefersGrabberVisible = true
                    d.sheetPresentationController?.preferredCornerRadius = 24
                }
                present(d, animated: true)
            }
        case 2:
            if let p = playlists.first(where: { "pl:" + $0.id == id }) {
                let detail = PlaylistDetailViewController_V35()
                detail.playlist = p
                detail.modalPresentationStyle = .pageSheet
                if #available(iOS 15.0, *) {
                    detail.sheetPresentationController?.detents = [.large()]
                    detail.sheetPresentationController?.prefersGrabberVisible = true
                    detail.sheetPresentationController?.preferredCornerRadius = 24
                }
                present(detail, animated: true)
            }
        default:
            if let p = subscriptions.first(where: { "sub:" + $0.id == id }) {
                openSubscriptionProfile(p)
            }
        }
    }

    private func openSubscriptionProfile(_ p: ProfileResult) {
        let d = ProfileDetailViewController()
        d.profile = p
        d.kind = p.kind
        d.initialSubscribedState = true
        d.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            d.sheetPresentationController?.detents = [.large()]
            d.sheetPresentationController?.prefersGrabberVisible = true
            d.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(d, animated: true)
    }

    func collectionView(_ cv: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return nil }
        switch currentSection {
        case 0, 1:
            guard let v = displayedVideos.first(where: { $0.globalID == id }) else { return nil }
            let isFavTab = (currentSection == 0)
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                var actions: [UIAction] = []
                actions.append(UIAction(title: "Ouvrir la vidéo", image: UIImage(systemName: "play.rectangle")) { [weak self] _ in
                    guard let self = self else { return }
                    let d = VideoDetailViewController()
                    d.video = v
                    d.modalPresentationStyle = .pageSheet
                    if #available(iOS 15.0, *) {
                        d.sheetPresentationController?.detents = [.large()]
                        d.sheetPresentationController?.prefersGrabberVisible = true
                        d.sheetPresentationController?.preferredCornerRadius = 24
                    }
                    self.present(d, animated: true)
                })
                actions.append(UIAction(title: "Partager", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                    guard let self = self,
                          let url = URL(string: v.url ?? AccountSession.shared.videoURL(for: v.videoID)) else { return }
                    let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    ac.popoverPresentationController?.sourceView = self.view
                    self.present(ac, animated: true)
                })
                if isFavTab {
                    actions.append(UIAction(title: "Retirer des favoris", image: UIImage(systemName: "heart.slash"), attributes: .destructive) { [weak self] _ in
                        self?.removeFavoriteVideoFromMenu(v)
                    })
                } else {
                    // V4.6.19 : suppression d'une vidéo de l'historique (local + compte si possible).
                    actions.append(UIAction(title: "Supprimer de l'historique", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        self?.deleteHistoryVideo(v)
                    })
                }
                return UIMenu(title: v.title ?? "", children: actions)
            }
        case 3:
            guard let p = subscriptions.first(where: { "sub:" + $0.id == id }) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let openAction = UIAction(title: "Voir le profil", image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in
                    self?.openSubscriptionProfile(p)
                }
                let unsubAction = UIAction(
                    title: "Se désabonner",
                    image: UIImage(systemName: "bell.slash.fill"),
                    attributes: .destructive
                ) { [weak self] _ in
                    self?.unsubscribeDirectlyFromGrid(p)
                }
                // V5.0.0 : désabonnement distant uniquement pour Pornhub.
                return UIMenu(title: p.name, children: p.platform == .pornhub ? [openAction, unsubAction] : [openAction])
            }
        default:
            return nil
        }
    }

    private func unsubscribeDirectlyFromGrid(_ p: ProfileResult) {
        // V5.0.0 : seuls les profils Pornhub sont reliés à un compte distant.
        guard p.platform == .pornhub else { return }
        Task { [weak self] in
            let res = await ModernAPIService.shared.toggleSubscription(
                profile: p,
                kind: p.kind,
                currentlySubscribed: true
            )
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if res.ok && !res.isSubscribed {
                    ThemeManager.shared.haptic(.medium)
                    let targetSlug = AccountSession.profileSlug(for: p)
                    self.subscriptions.removeAll {
                        $0.id == p.id || (!targetSlug.isEmpty && AccountSession.profileSlug(for: $0) == targetSlug)
                    }
                    self.applySnapshot()
                }
                self.showAccountToast(res.message)
            }
        }
    }

    private func removeFavoriteVideoFromMenu(_ v: Video) {
        // V5.0.0 : les favoris des sites partenaires et les favoris locaux se retirent
        // localement ; le compte Pornhub passe par le serveur.
        if isConnected && v.platform == .pornhub {
            Task { [weak self] in
                let res = await ModernAPIService.shared.toggleFavorite(viewKey: v.videoID)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    if res.ok && !res.added {
                        UserBookmarks.shared.removeVideoBookmark(video: v)
                        self.videos.removeAll { $0.globalID == v.globalID }
                        self.applySnapshot()
                    }
                    self.showAccountToast(res.message)
                }
            }
        } else {
            UserBookmarks.shared.removeVideoBookmark(video: v)
            videos.removeAll { $0.globalID == v.globalID }
            applySnapshot()
            showAccountToast("Retiré des vidéos enregistrées")
        }
    }

    private func showAccountToast(_ msg: String) {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = UIColor.black.withAlphaComponent(0.86)
        container.layer.cornerRadius = 14
        container.layer.cornerCurve = .continuous
        container.alpha = 0

        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = msg
        l.textColor = .white
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.textAlignment = .center
        l.numberOfLines = 0
        container.addSubview(l)

        view.addSubview(container)
        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            l.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            l.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            l.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            container.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            container.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24)
        ])
        UIView.animate(withDuration: 0.2) { container.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            UIView.animate(withDuration: 0.2, animations: { container.alpha = 0 }) { _ in
                container.removeFromSuperview()
            }
        }
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > -collectionView.adjustedContentInset.top else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip) else { continue }
            switch currentSection {
            case 0, 1:
                if let v = displayedVideos.first(where: { $0.globalID == id }),
                   let url = VideoCell.rankedThumbnailURLs(for: v).first {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            case 2:
                if let p = playlists.first(where: { "pl:" + $0.id == id }),
                   let raw = p.thumbURL, let url = URL(string: raw) {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            default:
                if let p = subscriptions.first(where: { "sub:" + $0.id == id }),
                   let raw = p.avatarURL, let url = URL(string: raw) {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        guard !loading, !lastPage else { return }
        if currentSection == 1 {
            guard hasAnyConnection else { return }
        } else {
            guard isConnected || AppSettings.shared.multiSiteEnabled else { return }
        }
        guard scrollView.contentSize.height > scrollView.bounds.height else { return }
        let threshold = scrollView.contentSize.height - scrollView.bounds.height - 300
        if scrollView.contentOffset.y > threshold {
            loadSection(reset: false)
        }
    }
}

// MARK: - V36: Widescreen 16:9 Playlist Cell

final class PlaylistCell: UICollectionViewCell {
    static let reuseID = "PlaylistCell"

    private let thumbView = UIImageView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.6
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
        contentView.clipsToBounds = true

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.backgroundColor = .tertiarySystemGroupedBackground
        thumbView.layer.cornerRadius = 8
        thumbView.layer.cornerCurve = .continuous
        thumbView.layer.minificationFilter = .trilinear

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = .preferredFont(forTextStyle: .caption1)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = .secondaryLabel

        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit

        contentView.addSubview(thumbView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(countLabel)
        contentView.addSubview(chevron)

        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 104),
            thumbView.heightAnchor.constraint(equalToConstant: 58.5),

            titleLabel.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 13),

            countLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            countLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),

            chevron.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 12),
            chevron.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbView.cancelImageLoad()
        thumbView.image = nil
        titleLabel.text = nil
        countLabel.text = nil
        contentView.transform = .identity
    }

    /// V4.6.23 : léger enfoncement au toucher.
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            applyThemeColors()
        }
    }

    private func applyThemeColors() {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        contentView.backgroundColor = theme.cardColor
        contentView.layer.borderWidth = incognito ? 1 : 0.6
        contentView.layer.borderColor = theme.cardBorderColor.cgColor
        titleLabel.textColor = incognito ? .white : .label
        countLabel.textColor = theme.secondaryLabelColor
        thumbView.backgroundColor = incognito ? theme.backgroundColor : .tertiarySystemGroupedBackground
    }

    func configure(with playlist: AccountPlaylist) {
        applyThemeColors()
        titleLabel.text = playlist.title
        countLabel.text = "\(playlist.videoCount) vidéo\(playlist.videoCount > 1 ? "s" : "")"
        let placeholder = UIImage(systemName: playlist.id.lowercased() == "watchlater" ? "clock.fill" : "play.square.stack.fill")?
            .withTintColor(ThemeManager.shared.accentColor, renderingMode: .alwaysOriginal)
        if let raw = playlist.thumbURL, !raw.isEmpty, let url = URL(string: raw) {
            thumbView.contentMode = .scaleAspectFill
            thumbView.setImage(with: url, placeholder: placeholder) { [weak self] img in
                self?.thumbView.contentMode = (img == nil) ? .center : .scaleAspectFill
            }
        } else {
            thumbView.cancelImageLoad()
            thumbView.contentMode = .center
            thumbView.image = placeholder
        }
    }
}
