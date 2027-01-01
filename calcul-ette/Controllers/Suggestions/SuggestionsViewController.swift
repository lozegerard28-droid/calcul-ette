//
//  SuggestionsViewController_V39.swift
//  calcul'ette
//
//  V39: Onglet "Suggestions" — exposition verticale infinie de grandes miniatures 16:9.
//
//  V4.6.24 : refonte visuelle — en-tête unifié avec l'Accueil (titre, sous-titre qui
//  suit le flux choisi, bouton verrou en pastille douce), sélecteur de flux en
//  pilules arrondies (icône + libellé, pleine à l'accent quand sélectionnée), cartes
//  éditoriales pleine largeur (grande image 16:9, titre, auteur et vues), états de
//  chargement / erreur soignés (pastille d'icône, message, bouton Réessayer).
//

import UIKit

final class SuggestionsViewController: UIViewController {
    private let headerView = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let quickLockButton = UIButton()
    private let headerLine = UIView()
    private let modesScrollView = UIScrollView()
    private let modesStack = UIStackView()

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    // V4.6.25 : squelettes de chargement à la place des roues d'attente.
    private let bottomSkeleton = SkeletonFooterView()
    private let skeletonList = SkeletonEditorialListView()

    // État vide / erreur
    private let stateView = UIStackView()
    private let stateIconWrap = UIView()
    private let stateIconView = UIImageView()
    private let stateTitleLabel = UILabel()
    private let stateMessageLabel = UILabel()
    private let stateRetryButton = UIButton()

    private var selectedMode: ModernAPIService.RecommendationFeedMode = .forYou
    private var videos: [Video] = []
    private var seenIDs = Set<String>()
    private var page = 1
    private var isLoading = false
    private var loadGeneration = 0
    private var consecutiveEmptyHops = 0
    // V4.6.26 : pied de liste « Charger plus » (défilement infini fiable) + fin de flux.
    private var reachedEnd = false
    private var footerState: LoadMoreFooterView.State = .hidden

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor
        selectedMode = IncognitoManager.shared.isActive ? .trending : .forYou

        setupHeader()
        setupCollectionView()
        setupStateViews()
        loadNextPage(reset: true)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onSettingsChanged),
            name: .didUpdateAppSettings,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onPlatformSettingsChanged),
            name: .platformSettingsDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAccentChanged),
            name: .didChangeAccentColor,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onIncognitoChanged),
            name: IncognitoManager.didChange,
            object: nil
        )
        // V5.6.0 : changement d'icône incognito seul → thème rafraîchi, flux intact.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAccentChanged),
            name: .incognitoIconDidChange,
            object: nil
        )
        applyTheme()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        applyTheme()
        if videos.isEmpty && !isLoading {
            loadNextPage(reset: true)
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            applyTheme()
        }
    }

    // MARK: - Header & Mode Pills

    private func setupHeader() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.backgroundColor = ThemeManager.shared.backgroundColor
        view.addSubview(headerView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 32, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.text = "Suggestions"
        titleLabel.numberOfLines = 1
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        titleLabel.adjustsFontForContentSizeCategory = true

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.text = subtitle(for: selectedMode)

        var lockCfg = UIButton.Configuration.plain()
        lockCfg.image = UIImage(systemName: "lock.fill",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        lockCfg.contentInsets = .zero
        quickLockButton.configuration = lockCfg
        quickLockButton.translatesAutoresizingMaskIntoConstraints = false
        quickLockButton.layer.cornerRadius = 17
        quickLockButton.layer.cornerCurve = .continuous
        quickLockButton.layer.borderWidth = 0.7
        quickLockButton.accessibilityLabel = "Verrouiller maintenant"
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        quickLockButton.addTarget(self, action: #selector(onQuickLockTap), for: .touchUpInside)

        modesScrollView.translatesAutoresizingMaskIntoConstraints = false
        modesScrollView.showsHorizontalScrollIndicator = false
        modesScrollView.alwaysBounceHorizontal = true
        modesStack.translatesAutoresizingMaskIntoConstraints = false
        modesStack.axis = .horizontal
        modesStack.spacing = 8
        modesStack.alignment = .center
        modesScrollView.addSubview(modesStack)

        headerLine.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(titleLabel)
        headerView.addSubview(subtitleLabel)
        headerView.addSubview(quickLockButton)
        headerView.addSubview(modesScrollView)
        headerView.addSubview(headerLine)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: quickLockButton.leadingAnchor, constant: -8),

            quickLockButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            quickLockButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -16),
            quickLockButton.widthAnchor.constraint(equalToConstant: 34),
            quickLockButton.heightAnchor.constraint(equalToConstant: 34),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),

            modesScrollView.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            modesScrollView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            modesScrollView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            modesScrollView.heightAnchor.constraint(equalToConstant: 36),

            modesStack.topAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.topAnchor),
            modesStack.bottomAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.bottomAnchor),
            modesStack.leadingAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.leadingAnchor, constant: 20),
            modesStack.trailingAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.trailingAnchor, constant: -20),
            modesStack.heightAnchor.constraint(equalTo: modesScrollView.frameLayoutGuide.heightAnchor),

            headerLine.topAnchor.constraint(equalTo: modesScrollView.bottomAnchor, constant: 10),
            headerLine.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            headerLine.heightAnchor.constraint(equalToConstant: 0.5),
            headerLine.bottomAnchor.constraint(equalTo: headerView.bottomAnchor)
        ])

        rebuildModePills()
    }

    private func subtitle(for mode: ModernAPIService.RecommendationFeedMode) -> String {
        switch mode {
        case .forYou: return "Rien que pour vous · défilement infini"
        case .trending: return "Ce qui fait vibrer en ce moment · défilement infini"
        case .topDay: return "Les vidéos les plus vues aujourd'hui · défilement infini"
        case .mostViewed: return "Les vidéos les plus regardées"
        case .topRated: return "Les vidéos les mieux notées"
        case .recent: return "Les dernières nouveautés"
        }
    }

    private func rebuildModePills() {
        modesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        let modes = ModernAPIService.RecommendationFeedMode.modes(incognito: incognito)
        // V4.6.26 : en incognito, l'onglet devient « Tendances » (Trending + Top du jour).
        if !modes.contains(selectedMode) {
            selectedMode = modes.first ?? .forYou
        }
        titleLabel.text = incognito ? "Tendances" : "Suggestions"

        for mode in modes {
            let isSelected = (mode == selectedMode)
            var cfg = UIButton.Configuration.plain()
            cfg.title = mode.title
            cfg.image = UIImage(systemName: mode.iconName,
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            cfg.imagePadding = 6
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
            cfg.cornerStyle = .capsule
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
                return out
            }
            if isSelected {
                cfg.baseForegroundColor = theme.accentForegroundColor
                cfg.background.backgroundColor = theme.accentBackgroundColor
            } else {
                cfg.baseForegroundColor = incognito ? ThemeManager.incognitoSecondaryText : .label
                cfg.background.backgroundColor = incognito ? ThemeManager.incognitoCard : .secondarySystemGroupedBackground
                cfg.background.strokeColor = incognito ? theme.accentColor.withAlphaComponent(0.34)
                                                       : UIColor.separator.withAlphaComponent(0.28)
                cfg.background.strokeWidth = 0.7
            }
            let btn = UIButton(configuration: cfg, primaryAction: UIAction { [weak self] _ in
                self?.selectMode(mode)
            })
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
            btn.accessibilityLabel = mode.title
            if isSelected { btn.accessibilityTraits.insert(.selected) }
            modesStack.addArrangedSubview(btn)
        }
        subtitleLabel.text = subtitle(for: selectedMode)
    }

    private func selectMode(_ mode: ModernAPIService.RecommendationFeedMode) {
        guard mode != selectedMode else {
            scrollToTopIfPossible()
            return
        }
        ThemeManager.shared.haptic()
        selectedMode = mode
        rebuildModePills()
        scrollToTopIfPossible()
        loadNextPage(reset: true)
    }

    // MARK: - Feed CollectionView (cartes éditoriales pleine largeur)

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { _, env in
            let containerWidth = max(320, env.container.effectiveContentSize.width)
            // Une colonne pleine largeur sur iPhone, deux colonnes sur iPad.
            let columns = containerWidth >= 700 ? 2 : 1
            let horizontalPadding: CGFloat = 16
            let interItemSpacing: CGFloat = 14
            let availableWidth = containerWidth - (horizontalPadding * 2) - CGFloat(columns - 1) * interItemSpacing
            let cardWidth = floor(availableWidth / CGFloat(columns))
            let cardHeight = SuggestionCardCell.preferredHeight(forWidth: cardWidth)

            let item = NSCollectionLayoutItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                  heightDimension: .fractionalHeight(1.0))
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1.0),
                                  heightDimension: .absolute(cardHeight)),
                subitem: item,
                count: columns
            )
            group.interItemSpacing = .fixed(interItemSpacing)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 16
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 12,
                leading: horizontalPadding,
                bottom: 20,
                trailing: horizontalPadding
            )
            // V4.6.26 : pied de liste (squelette / « Charger plus ») pour un défilement infini fiable.
            let footerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0),
                                                    heightDimension: .absolute(64))
            let footer = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: footerSize,
                elementKind: UICollectionView.elementKindSectionFooter,
                alignment: .bottom
            )
            section.boundarySupplementaryItems = [footer]
            return section
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.showsVerticalScrollIndicator = false
        collectionView.register(SuggestionCardCell.self, forCellWithReuseIdentifier: SuggestionCardCell.reuseID)
        collectionView.register(LoadMoreFooterView.self,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
                                withReuseIdentifier: LoadMoreFooterView.reuseID)

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        skeletonList.isHidden = true
        view.addSubview(skeletonList)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            skeletonList.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            skeletonList.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skeletonList.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            skeletonList.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            let cell = cv.dequeueReusableCell(withReuseIdentifier: SuggestionCardCell.reuseID, for: ip) as! SuggestionCardCell
            if let v = self?.videos.first(where: { $0.globalID == id || $0.videoID == id }) {
                cell.configure(with: v)
            }
            return cell
        }
        dataSource.supplementaryViewProvider = { [weak self] cv, kindStr, ip in
            let footer = cv.dequeueReusableSupplementaryView(
                ofKind: kindStr,
                withReuseIdentifier: LoadMoreFooterView.reuseID,
                for: ip
            ) as! LoadMoreFooterView
            footer.configure(state: self?.footerState ?? .hidden)
            footer.onTap = { [weak self] in
                self?.loadNextPage(reset: false)
            }
            return footer
        }
    }

    // MARK: - État (chargement / vide / erreur)

    private func setupStateViews() {
        stateView.translatesAutoresizingMaskIntoConstraints = false
        stateView.axis = .vertical
        stateView.alignment = .center
        stateView.spacing = 10
        stateView.isHidden = true

        stateIconWrap.translatesAutoresizingMaskIntoConstraints = false
        stateIconWrap.layer.cornerRadius = 36
        stateIconWrap.layer.cornerCurve = .continuous
        stateIconView.translatesAutoresizingMaskIntoConstraints = false
        stateIconView.contentMode = .center
        stateIconView.image = UIImage(systemName: "sparkles",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold))
        stateIconWrap.addSubview(stateIconView)

        stateTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        stateTitleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        stateTitleLabel.adjustsFontForContentSizeCategory = true
        stateTitleLabel.textColor = .label
        stateTitleLabel.textAlignment = .center
        stateTitleLabel.numberOfLines = 0

        stateMessageLabel.translatesAutoresizingMaskIntoConstraints = false
        stateMessageLabel.font = .preferredFont(forTextStyle: .subheadline)
        stateMessageLabel.adjustsFontForContentSizeCategory = true
        stateMessageLabel.textColor = .secondaryLabel
        stateMessageLabel.textAlignment = .center
        stateMessageLabel.numberOfLines = 0
        stateMessageLabel.isHidden = true

        var retryCfg = UIButton.Configuration.filled()
        retryCfg.title = "Réessayer"
        retryCfg.image = UIImage(systemName: "arrow.clockwise")
        retryCfg.imagePadding = 6
        retryCfg.cornerStyle = .capsule
        retryCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
        retryCfg.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
        retryCfg.baseForegroundColor = ThemeManager.shared.accentForegroundColor
        stateRetryButton.configuration = retryCfg
        stateRetryButton.translatesAutoresizingMaskIntoConstraints = false
        stateRetryButton.isHidden = true
        stateRetryButton.addTarget(self, action: #selector(onRefresh), for: .touchUpInside)

        stateView.addArrangedSubview(stateIconWrap)
        stateView.addArrangedSubview(stateTitleLabel)
        stateView.addArrangedSubview(stateMessageLabel)
        stateView.addArrangedSubview(stateRetryButton)
        stateView.setCustomSpacing(14, after: stateIconWrap)
        stateView.setCustomSpacing(14, after: stateMessageLabel)

        view.addSubview(stateView)
        view.addSubview(bottomSkeleton)

        NSLayoutConstraint.activate([
            stateIconWrap.widthAnchor.constraint(equalToConstant: 72),
            stateIconWrap.heightAnchor.constraint(equalToConstant: 72),
            stateIconView.centerXAnchor.constraint(equalTo: stateIconWrap.centerXAnchor),
            stateIconView.centerYAnchor.constraint(equalTo: stateIconWrap.centerYAnchor),

            stateView.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            stateView.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -24),
            stateView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            stateView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
            stateTitleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
            stateMessageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 320),

            bottomSkeleton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bottomSkeleton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
    }

    private func showLoadingState() {
        // V4.6.25 : grandes cartes squelettes à la place de la roue d'attente.
        stateView.isHidden = true
        skeletonList.isHidden = false
        skeletonList.setSkeletonAnimating(true)
    }

    private func showEmptyState(title: String, message: String, symbol: String, retry: Bool) {
        hideSkeletonList()
        stateView.isHidden = false
        stateIconView.isHidden = false
        stateIconView.image = UIImage(systemName: symbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold))
        stateTitleLabel.text = title
        stateMessageLabel.text = message
        stateMessageLabel.isHidden = message.isEmpty
        stateRetryButton.isHidden = !retry
    }

    private func hideState() {
        hideSkeletonList()
        stateView.isHidden = true
    }

    private func showLoadingMore(_ on: Bool) {
        // V4.6.26 : la pagination s'affiche dans le pied de liste (LoadMoreFooterView).
        footerState = on ? .loading : (reachedEnd || videos.isEmpty ? .hidden : .idle)
        reloadFooter()
    }

    private func reloadFooter() {
        for view in collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter) {
            (view as? LoadMoreFooterView)?.configure(state: footerState)
        }
    }

    /// Si la première page ne remplit pas l'écran, enchaîne automatiquement.
    private func ensureViewportFilled() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isViewLoaded, !self.isLoading, !self.reachedEnd, !self.videos.isEmpty else { return }
            let visible = self.collectionView.bounds.height
            if visible > 0, self.collectionView.contentSize.height <= visible + 8 {
                self.loadNextPage(reset: false)
            }
        }
    }

    private func hideSkeletonList() {
        skeletonList.setSkeletonAnimating(false)
        skeletonList.isHidden = true
    }

    private func applyStateTheme() {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        stateIconWrap.backgroundColor = incognito ? theme.accentColor.withAlphaComponent(0.16) : theme.accentColor.withAlphaComponent(0.14)
        stateIconWrap.layer.borderWidth = incognito ? 1 : 0
        stateIconWrap.layer.borderColor = theme.accentColor.withAlphaComponent(0.5).cgColor
        stateIconView.tintColor = theme.accentColor
        stateTitleLabel.textColor = .label
        stateMessageLabel.textColor = theme.secondaryLabelColor
        var rCfg = stateRetryButton.configuration
        rCfg?.baseBackgroundColor = theme.accentBackgroundColor
        rCfg?.baseForegroundColor = theme.accentForegroundColor
        stateRetryButton.configuration = rCfg
    }

    // MARK: - Infinite Data Loading

    private func loadNextPage(reset: Bool) {
        if reset {
            loadGeneration += 1
            page = 1
            videos = []
            seenIDs.removeAll()
            consecutiveEmptyHops = 0
            reachedEnd = false
            isLoading = false
            footerState = .hidden
            applySnapshot(animated: false)
        } else {
            guard !isLoading, !reachedEnd else { return }
        }

        isLoading = true
        let reqGen = loadGeneration
        let targetPage = page
        let mode = selectedMode

        if videos.isEmpty {
            showLoadingState()
        } else {
            showLoadingMore(true)
        }

        Task { [weak self] in
            do {
                // V5.5.0 : flux des sites affichés dans les Suggestions, fusionnés
                // par pertinence. Sinon comportement historique.
                let multiActive = PlatformRegistry.shared.usesMixedFeeds(for: .suggestions)
                let fetched: [Video]
                var serverHasMore: Bool? = nil
                if multiActive {
                    let pageResult = await MultiSourceService.shared.recommendations(mode: mode, section: .suggestions, page: targetPage)
                    fetched = pageResult.items
                    serverHasMore = pageResult.hasMore
                } else {
                    fetched = try await ModernAPIService.shared.fetchRecommendationsPage(mode: mode, page: targetPage)
                }
                await MainActor.run { [weak self] in
                    guard let self = self, self.loadGeneration == reqGen else { return }
                    self.isLoading = false
                    self.refreshControl.endRefreshing()

                    var unique: [Video] = []
                    for v in fetched where !v.videoID.isEmpty {
                        if self.seenIDs.insert(v.globalID).inserted {
                            unique.append(v)
                        }
                    }

                    if !unique.isEmpty {
                        self.consecutiveEmptyHops = 0
                        self.videos.append(contentsOf: unique)
                        self.page = targetPage + 1
                        if let more = serverHasMore, !more {
                            self.reachedEnd = true
                            self.footerState = .hidden
                        } else {
                            self.reachedEnd = false
                            self.footerState = .idle
                        }
                        self.applySnapshot(animated: targetPage == 1)
                        self.hideState()
                        self.reloadFooter()
                        self.ensureViewportFilled()
                    } else if self.consecutiveEmptyHops < 3 {
                        // Enchaîne sur la page suivante si le serveur répète un lot.
                        self.consecutiveEmptyHops += 1
                        self.page = targetPage + 1
                        self.isLoading = false
                        self.loadNextPage(reset: false)
                    } else {
                        self.reachedEnd = true
                        self.footerState = .hidden
                        self.reloadFooter()
                        if self.videos.isEmpty {
                            self.showEmptyState(title: "Rien à se mettre sous la dent",
                                                message: "Aucune suggestion n'est disponible pour le moment. Réessayez dans un instant.",
                                                symbol: "sparkles", retry: true)
                        }
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self, self.loadGeneration == reqGen else { return }
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.hideSkeletonList()
                    if self.videos.isEmpty {
                        self.footerState = .hidden
                        self.showEmptyState(title: "Connexion indisponible",
                                            message: "Vérifiez votre réseau puis réessayez.",
                                            symbol: "wifi.slash", retry: true)
                    } else {
                        // Garde les cartes affichées et propose « Charger plus » pour réessayer.
                        self.footerState = .idle
                    }
                    self.reloadFooter()
                }
            }
        }
    }

    private func applySnapshot(animated: Bool) {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(videos.map(\.globalID), toSection: 0)
        dataSource.apply(snap, animatingDifferences: animated)
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > 0 else { return }
        collectionView.setContentOffset(.zero, animated: true)
    }

    // MARK: - Thème & Notifications

    @objc private func onRefresh() {
        // V5.6.0 : un chargement est déjà en cours → ne pas lancer une 2e requête
        // ni laisser la roue bloquée ; la fin du chargement en cours la terminera.
        if isLoading {
            refreshControl.endRefreshing()
            return
        }
        loadNextPage(reset: true)
    }

    @objc private func onQuickLockTap() {
        ThemeManager.shared.haptic(.medium)
        AppLockManager.shared.lockImmediately(startInCalculator: false)
    }

    @objc private func onSettingsChanged() {
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        applyTheme()
    }

    /// V5.4.0 : sites affichés / masqués → le flux Suggestions / Tendances repart
    /// avec les seuls sites affichés.
    @objc private func onPlatformSettingsChanged() {
        guard isViewLoaded else { return }
        loadNextPage(reset: true)
    }

    /// V4.6.26 : entrée / sortie de l'incognito → l'onglet Suggestions devient
    /// « Tendances » (Trending + Top du jour) ou redevient Suggestions, et repart
    /// d'un flux vierge (aucune donnée de l'ancien mode).
    @objc private func onIncognitoChanged() {
        let incognito = IncognitoManager.shared.isActive
        let modes = ModernAPIService.RecommendationFeedMode.modes(incognito: incognito)
        if !modes.contains(selectedMode) {
            selectedMode = incognito ? .trending : .forYou
        }
        applyTheme()
        loadNextPage(reset: true)
    }

    @objc private func onAccentChanged() {
        applyTheme()
    }

    /// V4.6.24 : applique le thème (normal ou incognito) à tout l'écran.
    private func applyTheme() {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        let accent = theme.accentColor

        view.backgroundColor = theme.backgroundColor
        headerView.backgroundColor = theme.backgroundColor
        headerLine.backgroundColor = incognito ? accent.withAlphaComponent(0.3)
                                                : UIColor.separator.withAlphaComponent(0.28)
        titleLabel.textColor = incognito ? .white : .label
        subtitleLabel.textColor = incognito ? accent : .secondaryLabel

        quickLockButton.backgroundColor = incognito ? ThemeManager.incognitoCard : .secondarySystemGroupedBackground
        quickLockButton.layer.borderColor = (incognito ? accent.withAlphaComponent(0.34)
                                                       : UIColor.separator.withAlphaComponent(0.28)).cgColor
        var lockCfg = quickLockButton.configuration
        lockCfg?.baseForegroundColor = accent
        quickLockButton.configuration = lockCfg

        refreshControl.tintColor = accent
        skeletonList.backgroundColor = theme.backgroundColor
        applyStateTheme()
        rebuildModePills()
        titleLabel.textColor = incognito ? .white : .label
        subtitleLabel.textColor = incognito ? accent : .secondaryLabel
        collectionView?.reloadData()
        reloadFooter()
    }
}

// MARK: - UICollectionViewDelegate & Prefetching

extension SuggestionsViewController: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        ThemeManager.shared.haptic()
        guard let id = dataSource.itemIdentifier(for: indexPath),
              let video = videos.first(where: { $0.globalID == id || $0.videoID == id }) else { return }
        // Opening the fiche does NOT record Watch History (only pressing Lire inside does!)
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

    func collectionView(_ cv: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard !isLoading, !videos.isEmpty else { return }
        if indexPath.item >= max(0, videos.count - 8) {
            loadNextPage(reset: false)
        }
    }

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard AppSettings.shared.prefetchThumbnails else { return }
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip),
                  let v = videos.first(where: { $0.globalID == id || $0.videoID == id }),
                  let url = VideoCell.rankedThumbnailURLs(for: v).first else { continue }
            NativeImageLoader.shared.prefetch(with: url)
        }
    }

    func collectionView(_ cv: UICollectionView,
                        willDisplaySupplementaryView view: UICollectionReusableView,
                        forElementKind elementKind: String,
                        at indexPath: IndexPath) {
        // V4.6.26 : l'apparition du pied de liste déclenche aussi la page suivante.
        guard elementKind == UICollectionView.elementKindSectionFooter else { return }
        if footerState == .idle { loadNextPage(reset: false) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, !isLoading, !reachedEnd, !videos.isEmpty else { return }
        let remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + scrollView.bounds.height)
        if remaining < 560 {
            loadNextPage(reset: false)
        }
    }

    func collectionView(_ cv: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath),
              let v = videos.first(where: { $0.globalID == id || $0.videoID == id }) else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let isSaved = UserBookmarks.shared.checkVideoBookmarksContain(v)
            let favDisabled = IncognitoManager.shared.isFeatureDisabled(.favorites)
            let favAction = UIAction(
                title: favDisabled ? "Favoris désactivés en incognito" : (isSaved ? "Retirer des favoris" : "Ajouter aux favoris"),
                image: UIImage(systemName: isSaved ? "heart.slash" : "heart.fill")
            ) { _ in
                guard !IncognitoManager.shared.isFeatureDisabled(.favorites) else { return }
                if isSaved {
                    UserBookmarks.shared.removeVideoBookmark(video: v)
                } else {
                    UserBookmarks.shared.saveVideoToBookmark(video: v)
                }
                if v.platform == .pornhub, AccountSession.shared.isLoggedIn {
                    Task {
                        _ = await ModernAPIService.shared.toggleFavorite(viewKey: v.videoID, currentlyFavorited: isSaved)
                    }
                }
            }

            if favDisabled { favAction.attributes = [.disabled] }

            let openAction = UIAction(
                title: "Voir la fiche",
                image: UIImage(systemName: "info.circle")
            ) { [weak self] _ in
                self?.collectionView(cv, didSelectItemAt: indexPath)
            }

            // V4.6.26 : ouvrir la fiche dans l'autre mode (bascule fiable, session neuve).
            let goingIncognito = !IncognitoManager.shared.isActive
            let switchAction = UIAction(
                title: goingIncognito ? "Voir en incognito" : "Voir avec historique",
                image: UIImage(systemName: goingIncognito ? "eye.slash.fill" : "clock.arrow.circlepath")
            ) { [weak self] _ in
                guard let self = self else { return }
                let videoToOpen = v
                ModeSwitchCoordinator.switchMode(toIncognito: goingIncognito, from: self) {
                    let detail = VideoDetailViewController()
                    detail.video = videoToOpen
                    return detail
                }
            }

            return UIMenu(title: v.title ?? "Vidéo", children: [openAction, switchAction, favAction])
        }
    }
}

// MARK: - V4.6.24 Carte éditoriale pour le flux Suggestions

/// Grande carte 16:9 pleine largeur : image, pastilles durée / note / hors ligne,
/// barre de progression, puis un bloc texte propre (titre, auteur en accent, vues).
final class SuggestionCardCell: UICollectionViewCell {
    static let reuseID = "SuggestionCard"

    private let card = UIView()
    private let thumbView = UIImageView()
    private let scrimView = UIView()
    private let scrimGradient = CAGradientLayer()
    private let durationBadge = UILabel()
    private let ratingBadge = UILabel()
    private let offlineBadge = UILabel()
    /// V5.0.0 : badge de la plateforme d'origine (haut gauche de la miniature).
    private let platformBadge = UIImageView()
    private let progressBar = ThumbProgressBar()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)

        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.6
        card.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
        card.clipsToBounds = true
        contentView.addSubview(card)

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.backgroundColor = .tertiarySystemGroupedBackground
        thumbView.layer.minificationFilter = .trilinear
        thumbView.layer.magnificationFilter = .linear
        card.addSubview(thumbView)

        scrimView.translatesAutoresizingMaskIntoConstraints = false
        scrimView.isUserInteractionEnabled = false
        scrimGradient.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.58).cgColor
        ]
        scrimGradient.locations = [0.0, 1.0]
        scrimView.layer.addSublayer(scrimGradient)
        card.addSubview(scrimView)

        durationBadge.translatesAutoresizingMaskIntoConstraints = false
        durationBadge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        durationBadge.textColor = .white
        durationBadge.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        durationBadge.textAlignment = .center
        durationBadge.layer.cornerRadius = 6
        durationBadge.layer.cornerCurve = .continuous
        durationBadge.clipsToBounds = true
        durationBadge.isHidden = true
        card.addSubview(durationBadge)

        ratingBadge.translatesAutoresizingMaskIntoConstraints = false
        ratingBadge.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .bold)
        ratingBadge.textColor = .white
        ratingBadge.backgroundColor = ThemeManager.shared.accentColor.withAlphaComponent(0.9)
        ratingBadge.textAlignment = .center
        ratingBadge.layer.cornerRadius = 6
        ratingBadge.layer.cornerCurve = .continuous
        ratingBadge.clipsToBounds = true
        ratingBadge.isHidden = true
        card.addSubview(ratingBadge)

        offlineBadge.translatesAutoresizingMaskIntoConstraints = false
        offlineBadge.text = "  ↓ Hors ligne  "
        offlineBadge.font = .systemFont(ofSize: 11, weight: .bold)
        offlineBadge.textColor = .white
        offlineBadge.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        offlineBadge.layer.cornerRadius = 6
        offlineBadge.layer.cornerCurve = .continuous
        offlineBadge.clipsToBounds = true
        offlineBadge.isHidden = true
        card.addSubview(offlineBadge)

        platformBadge.translatesAutoresizingMaskIntoConstraints = false
        platformBadge.contentMode = .scaleAspectFit
        platformBadge.isHidden = true
        platformBadge.isUserInteractionEnabled = false
        platformBadge.layer.shadowColor = UIColor.black.cgColor
        platformBadge.layer.shadowOpacity = 0.28
        platformBadge.layer.shadowRadius = 3
        platformBadge.layer.shadowOffset = CGSize(width: 0, height: 1)
        card.addSubview(platformBadge)

        card.addSubview(progressBar)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.font = UIFontMetrics(forTextStyle: .headline)
            .scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        card.addSubview(titleLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 12.5, weight: .medium))
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = .secondaryLabel
        card.addSubview(metaLabel)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            thumbView.topAnchor.constraint(equalTo: card.topAnchor),
            thumbView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            thumbView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            thumbView.heightAnchor.constraint(equalTo: thumbView.widthAnchor, multiplier: 9.0 / 16.0),

            scrimView.leadingAnchor.constraint(equalTo: thumbView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: thumbView.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: thumbView.bottomAnchor),
            scrimView.heightAnchor.constraint(equalTo: thumbView.heightAnchor, multiplier: 0.45),

            durationBadge.trailingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: -8),
            durationBadge.bottomAnchor.constraint(equalTo: thumbView.bottomAnchor, constant: -8),
            durationBadge.heightAnchor.constraint(equalToConstant: 21),

            ratingBadge.leadingAnchor.constraint(equalTo: thumbView.leadingAnchor, constant: 8),
            ratingBadge.bottomAnchor.constraint(equalTo: thumbView.bottomAnchor, constant: -8),
            ratingBadge.heightAnchor.constraint(equalToConstant: 21),

            offlineBadge.leadingAnchor.constraint(equalTo: thumbView.leadingAnchor, constant: 36),
            offlineBadge.topAnchor.constraint(equalTo: thumbView.topAnchor, constant: 8),
            offlineBadge.heightAnchor.constraint(equalToConstant: 21),

            platformBadge.leadingAnchor.constraint(equalTo: thumbView.leadingAnchor, constant: 8),
            platformBadge.topAnchor.constraint(equalTo: thumbView.topAnchor, constant: 8),
            platformBadge.widthAnchor.constraint(equalToConstant: 22),
            platformBadge.heightAnchor.constraint(equalToConstant: 22),

            progressBar.leadingAnchor.constraint(equalTo: thumbView.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: thumbView.trailingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: thumbView.bottomAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 3),

            titleLabel.topAnchor.constraint(equalTo: thumbView.bottomAnchor, constant: 11),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -12)
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrimGradient.frame = scrimView.bounds
        CATransaction.commit()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbView.cancelImageLoad()
        thumbView.image = nil
        durationBadge.isHidden = true
        durationBadge.text = nil
        ratingBadge.isHidden = true
        ratingBadge.text = nil
        offlineBadge.isHidden = true
        progressBar.isHidden = true
        platformBadge.image = nil
        platformBadge.isHidden = true
        titleLabel.text = nil
        metaLabel.attributedText = nil
        metaLabel.text = nil
        progressBar.transform = .identity
        durationBadge.transform = .identity
        ratingBadge.transform = .identity
        contentView.transform = .identity
        // V5.6.0 : ne pas hériter de la valeur VoiceOver de la carte précédente.
        accessibilityLabel = nil
        accessibilityValue = nil
    }

    /// V4.6.24 : léger enfoncement au toucher, comme les cartes systeme.
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.975, y: 0.975) : .identity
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
        card.backgroundColor = theme.cardColor
        card.layer.borderWidth = incognito ? 1 : 0.6
        card.layer.borderColor = theme.cardBorderColor.cgColor
        thumbView.backgroundColor = incognito ? theme.backgroundColor : .tertiarySystemGroupedBackground
        titleLabel.textColor = incognito ? .white : .label
        metaLabel.textColor = theme.secondaryLabelColor
        ratingBadge.backgroundColor = theme.accentBackgroundColor.withAlphaComponent(0.92)
    }

    func configure(with video: Video) {
        applyThemeColors()
        let theme = ThemeManager.shared
        let showPlatform = AppSettings.shared.multiSiteEnabled || video.platform != .pornhub
        platformBadge.isHidden = !showPlatform
        platformBadge.image = showPlatform ? PlatformBadgeRenderer.image(for: video.platform, size: 22) : nil
        TitleTranslator.shared.apply(video.title ?? "Vidéo", to: titleLabel)

        if let duration = video.duration?.trimmingCharacters(in: .whitespacesAndNewlines), !duration.isEmpty {
            durationBadge.text = "  \(duration)  "
            durationBadge.isHidden = false
        } else {
            durationBadge.isHidden = true
        }

        if let rating = video.rating, rating >= 70 {
            ratingBadge.text = String(format: " ★ %.0f%% ", rating)
            ratingBadge.isHidden = false
        } else {
            ratingBadge.isHidden = true
        }

        // Ligne d'infos : auteur en accent, puis vues.
        let uploader = video.pornstars?.first?.pornstar_name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var viewsText: String?
        if let views = video.views, views > 0 {
            if views >= 1_000_000 {
                viewsText = String(format: "%.1f M vues", Double(views) / 1_000_000)
            } else if views >= 1_000 {
                viewsText = String(format: "%.0f k vues", Double(views) / 1_000)
            } else {
                viewsText = "\(views) vues"
            }
        }
        let metaFont = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 12.5, weight: .semibold))
        let restFont = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 12.5, weight: .medium))
        let secondaryColor = theme.secondaryLabelColor
        let line = NSMutableAttributedString()
        if !uploader.isEmpty {
            line.append(NSAttributedString(string: uploader, attributes: [
                .font: metaFont,
                .foregroundColor: theme.accentColor
            ]))
        }
        if let v = viewsText {
            if line.length > 0 {
                line.append(NSAttributedString(string: "  ·  ", attributes: [
                    .font: restFont,
                    .foregroundColor: secondaryColor
                ]))
            }
            line.append(NSAttributedString(string: v, attributes: [
                .font: restFont,
                .foregroundColor: secondaryColor
            ]))
        }
        if line.length == 0 {
            line.append(NSAttributedString(string: "Vidéo recommandée", attributes: [
                .font: restFont,
                .foregroundColor: secondaryColor
            ]))
        }
        metaLabel.attributedText = line

        let cfg = UIImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        let placeholderColor: UIColor = IncognitoManager.shared.isActive
            ? theme.accentColor.withAlphaComponent(0.6)
            : .tertiaryLabel
        let placeholder = UIImage(systemName: "play.rectangle.fill", withConfiguration: cfg)?
            .withTintColor(placeholderColor, renderingMode: .alwaysOriginal)

        let urls = VideoCell.rankedThumbnailURLs(for: video)
        scrimView.isHidden = urls.isEmpty
        thumbView.contentMode = urls.isEmpty ? .center : .scaleAspectFill
        thumbView.setImage(with: urls, placeholder: placeholder) { [weak self] img in
            guard let self = self else { return }
            self.thumbView.contentMode = (img == nil) ? .center : .scaleAspectFill
            self.scrimView.isHidden = (img == nil)
        }

        accessibilityLabel = video.title ?? "Vidéo"
        var parts: [String] = []
        if !uploader.isEmpty { parts.append(uploader) }
        if let v = viewsText { parts.append(v) }
        if let d = video.duration, !d.isEmpty { parts.append("Durée \(d)") }
        accessibilityValue = parts.joined(separator: ", ")

        // V4.6.26 : en incognito, ni progression de lecture ni pastille « Hors ligne ».
        let incognito = IncognitoManager.shared.isActive

        // Progression de lecture (jamais en incognito)
        if !incognito, let f = PlaybackPositionStore.shared.fraction(for: video.globalID) {
            progressBar.fraction = CGFloat(f)
            progressBar.isHidden = false
            ratingBadge.transform = CGAffineTransform(translationX: 0, y: -3)
            durationBadge.transform = CGAffineTransform(translationX: 0, y: -3)
        } else {
            progressBar.isHidden = true
            ratingBadge.transform = .identity
            durationBadge.transform = .identity
        }

        // Hors ligne (masqué en incognito) — V5.6.0 : clé préfixée par site (plateforme:id)
        // comme VideoCell, sinon les vidéos des sites partenaires n'ont jamais le badge.
        let offlineKey = OfflineDownloadManager.shared.videoKey(for: video)
        offlineBadge.isHidden = incognito || !OfflineDownloadManager.shared.isDownloaded(offlineKey)
        if !offlineBadge.isHidden, let local = OfflineDownloadManager.shared.localThumbnail(for: offlineKey), urls.isEmpty {
            thumbView.image = local
            thumbView.contentMode = .scaleAspectFill
        }
    }

    /// Hauteur exacte pour une largeur donnée : image 16:9 + bloc texte (titre 2 lignes + infos).
    static func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        ceil(width * (9.0 / 16.0) + 86.0)
    }
}
