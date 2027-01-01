//
//  SearchViewController_V36.swift
//  calcul'ette
//
//  V35: Unified native Search & Directory (`Vidéos` + `Comptes`: Tous, Stars, Modèles, Chaînes) —
//  responsive 16:9 widescreen video grid (`VideoCell_V35`), Popular Stars/Models/Channels
//  directory when switching to `Comptes`, strict autocomplete race protection, and
//  prefetching for both video thumbnails and profile avatars.
//

import UIKit

final class SearchViewController: UIViewController {
    var embedded = false
    var presetKindIndex: Int?
    var autoSearchStarOnAppear = false
    var screenTitle: String?

    private let searchController = UISearchController(searchResultsController: nil)
    private let kindSegmented = UISegmentedControl(items: ["Tous", "Stars", "Modèles", "Chaînes"])
    private let kindContainer = UIView()
    // V4.6.24 : barre de contrôles unifiée (segments Comptes / filtres Vidéos)
    private let controlsContainer = UIStackView()
    private let filtersContainer = UIView()
    private let filtersScrollView = UIScrollView()
    private let filtersStack = UIStackView()

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()

    private let suggestionsContainer = UIView()
    private let suggestionsTable = UITableView(frame: .zero, style: .insetGrouped)
    // V4.6.25 : squelettes de chargement à la place des roues d'attente.
    private let bottomSkeleton = SkeletonFooterView()
    private let skeletonGrid = SkeletonGridView()
    private var lastLoadMoreAttempt = Date.distantPast
    private var consecutiveEmptyPages = 0
    private var searchFieldDefaultBackground: UIColor?
    private var didCaptureSearchFieldBackground = false

    // V4.6.24 : état vide / erreur soigné (pastille d'icône + texte + action)
    private let stateView = UIStackView()
    private let stateIconWrap = UIView()
    private let stateIconView = UIImageView()
    private let stateActionButton = UIButton()
    private let statusLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 0
        l.textAlignment = .center
        l.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .medium))
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .secondaryLabel
        return l
    }()

    private enum SuggestionRow {
        case query(String)
        case profile(ProfileResult)
        case clearRecent
    }

    private struct SuggestionSection {
        let title: String
        let rows: [SuggestionRow]
    }

    private var suggestionSections: [SuggestionSection] = []
    // V5.6.0 : recherches récentes locales (jamais enregistrées ni affichées en incognito).
    private var isShowingRecentSearches = false
    private static let recentSearchesKey = "recentSearches_V56"
    private static let recentSearchesLimit = 12
    private var videos: [Video] = []
    private var profiles: [ProfileResult] = []
    private var filters = SearchFilters()
    private var currentQuery = ""
    private var page = 1
    private var generation = 0
    private var suggestionGeneration = 0
    private var isEditingQuery = false
    private var loading = false
    private var lastPageReached = false
    private var searchTask: DispatchWorkItem?
    // V4.6.26 : instantané des paramètres de la recherche active — la pagination
    // réutilise EXACTEMENT les paramètres de la page 1 (+ « page=N »).
    private var requestTerm = ""
    private var requestMode: SearchMode = .videos
    private var requestKindIndex = 0
    private var requestFilters = SearchFilters()
    /// V5.0.0 : lien réel de la page suivante fourni par le site (pagination 1, 2, 3…).
    private var requestNextURL: String?
    private var hasActiveSearch = false
    private var footerState: LoadMoreFooterView.State = .hidden
    private var kindHeightConstraint: NSLayoutConstraint!
    private var filtersHeightConstraint: NSLayoutConstraint!

    private enum SearchMode { case videos, accounts }
    private var mode: SearchMode = .videos
    private var showsVideos: Bool { mode == .videos }
    private var kindIndex: Int { kindSegmented.selectedSegmentIndex }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor
        setupNavigation()
        setupControls()
        setupCollectionView()
        setupStateView()
        setupSuggestions()
        applyPresets()
        NotificationCenter.default.addObserver(self, selector: #selector(onAccentChanged), name: .didChangeAccentColor, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onAppSettingsChanged), name: .didUpdateAppSettings, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onPlatformSettingsChanged), name: .platformSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onIncognitoChanged), name: IncognitoManager.didChange, object: nil)
        // V5.6.0 : simple changement d'icône incognito → thème seulement, recherche intacte.
        NotificationCenter.default.addObserver(self, selector: #selector(onAccentChanged), name: .incognitoIconDidChange, object: nil)
        updateTheme()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func onAccentChanged() {
        updateTheme()
        collectionView?.reloadData()
        suggestionsTable.reloadData()
    }

    @objc private func onAppSettingsChanged() {
        // V5.5.0 : si le site choisi dans les filtres n'est plus affiché dans la Recherche, on revient à « Toutes ».
        if let selected = filters.platform, !PlatformRegistry.shared.platforms(for: .search).contains(selected) {
            filters.platform = nil
            rebuildFilterChips()
        }
        updateTheme()
        collectionView?.reloadData()
        suggestionsTable.reloadData()
    }

    /// V5.5.0 : sites affichés / masqués dans la Recherche (Réglages → Sites partenaires)
    /// → une recherche active est relancée avec les seuls sites affichés.
    @objc private func onPlatformSettingsChanged() {
        guard isViewLoaded else { return }
        if let selected = filters.platform, !PlatformRegistry.shared.platforms(for: .search).contains(selected) {
            filters.platform = nil
        }
        rebuildFilterChips()
        if hasActiveSearch, view.window != nil {
            performSearch(reset: true)
        }
    }

    /// V4.6.25 : chaque ouverture / fermeture de l'incognito repart d'une recherche vierge
    /// (aucun résultat de l'ancien mode ne reste affiché).
    @objc private func onIncognitoChanged() {
        updateTheme()
        resetForFreshStart()
        collectionView?.reloadData()
        suggestionsTable.reloadData()
    }

    /// V4.6.25 : quitter l'onglet Recherche efface la recherche en cours.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let tabs = tabBarController, tabs.selectedViewController !== navigationController {
            resetForFreshStart()
        }
    }

    /// V4.6.25 : remet entièrement l'onglet Recherche à zéro (champ, résultats, filtres,
    /// pagination, suggestions, mode). Appelé à la sortie de l'onglet et à chaque bascule
    /// normal ↔ incognito : comme un nouvel onglet de navigateur.
    func resetForFreshStart() {
        guard isViewLoaded else { return }
        generation += 1
        suggestionGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        loading = false
        isEditingQuery = false
        page = 0
        lastPageReached = false
        consecutiveEmptyPages = 0
        lastLoadMoreAttempt = .distantPast
        currentQuery = ""
        requestTerm = ""
        requestMode = .videos
        requestKindIndex = 0
        requestFilters = SearchFilters()
        requestNextURL = nil
        hasActiveSearch = false
        footerState = .hidden
        videos = []
        profiles = []
        filters = SearchFilters()
        suggestionSections = []
        isShowingRecentSearches = false
        mode = .videos
        searchController.searchBar.text = ""
        searchController.searchBar.selectedScopeButtonIndex = 0
        searchController.searchBar.resignFirstResponder()
        suggestionsTable.reloadData()
        suggestionsContainer.isHidden = true
        refreshControl.endRefreshing()
        bottomSkeleton.isHidden = true
        bottomSkeleton.setSkeletonAnimating(false)
        hideLoadingState()
        updateScopeUI()
        applySnapshot()
        rebuildFilterChips()
        showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
    }

    /// V4.6.22 : fond, titre et champ de recherche propres à l'incognito.
    private func updateTheme() {
        let theme = ThemeManager.shared
        let accent = theme.accentColor
        let bg = theme.backgroundColor
        view.backgroundColor = bg
        controlsContainer.backgroundColor = bg
        kindContainer.backgroundColor = bg
        filtersContainer.backgroundColor = bg
        suggestionsContainer.backgroundColor = bg
        suggestionsTable.backgroundColor = .clear
        navigationController?.navigationBar.tintColor = accent
        searchController.searchBar.tintColor = accent
        refreshControl.tintColor = accent
        skeletonGrid.backgroundColor = bg
        let incognito = IncognitoManager.shared.isActive
        // V4.6.23 : segments assortis à l'identité incognito (violet), natifs sinon.
        ThemeManager.styleSegmentedControl(kindSegmented)
        applyStateTheme()
        rebuildFilterChips()
        title = incognito ? "Recherche privée" : (screenTitle ?? "Recherche")
        searchController.searchBar.placeholder = incognito ? "Rechercher en incognito…" : "Vidéos, stars, modèles, chaînes…"
        let field = searchController.searchBar.searchTextField
        if !didCaptureSearchFieldBackground {
            searchFieldDefaultBackground = field.backgroundColor
            didCaptureSearchFieldBackground = true
        }
        if incognito {
            field.backgroundColor = theme.cardColor
            field.layer.cornerRadius = 12
            field.layer.cornerCurve = .continuous
            field.layer.borderWidth = 1
            field.layer.borderColor = theme.accentColor.withAlphaComponent(0.45).cgColor
            field.textColor = .white
        } else {
            field.backgroundColor = searchFieldDefaultBackground
            field.layer.borderWidth = 0
            field.textColor = .label
        }
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > -collectionView.adjustedContentInset.top else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if autoSearchStarOnAppear, let star = UserPreferences.shared.starToFind, !star.isEmpty {
            UserPreferences.shared.starToFind = nil
            hideSuggestions()
            searchController.searchBar.text = star
            setMode(.accounts)
            kindSegmented.selectedSegmentIndex = 1
            performSearch(reset: true)
        }
    }

    // MARK: - Setup

    private func setupNavigation() {
        title = screenTitle ?? "Recherche"
        navigationItem.largeTitleDisplayMode = .never

        searchController.searchResultsUpdater = nil
        searchController.delegate = self
        searchController.searchBar.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Vidéos, stars, modèles, chaînes…"
        searchController.searchBar.searchBarStyle = .minimal
        searchController.searchBar.showsScopeBar = true
        searchController.searchBar.scopeButtonTitles = ["Vidéos", "Comptes"]
        searchController.searchBar.selectedScopeButtonIndex = 0
        searchController.hidesNavigationBarDuringPresentation = false
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        // V4.6.24 : les filtres vivent dans la barre de chips sous la recherche.
        // V5.1.0 : bouton « Lien » pour ouvrir une vidéo à partir de son lien collé.
        var linkCfg = UIButton.Configuration.plain()
        linkCfg.title = "Lien"
        linkCfg.image = UIImage(systemName: "link",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        linkCfg.imagePadding = 5
        linkCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 2)
        linkCfg.baseForegroundColor = ThemeManager.shared.accentColor
        let linkButton = UIButton(configuration: linkCfg, primaryAction: UIAction { [weak self] _ in
            self?.presentVideoLinkSheet()
        })
        linkButton.accessibilityLabel = "Ouvrir un lien vidéo"
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: linkButton)
    }

    private func setupControls() {
        controlsContainer.translatesAutoresizingMaskIntoConstraints = false
        controlsContainer.axis = .vertical
        controlsContainer.spacing = 0
        view.addSubview(controlsContainer)
        NSLayoutConstraint.activate([
            controlsContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            controlsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controlsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        // Segments Comptes : Tous / Stars / Modèles / Chaînes
        kindContainer.translatesAutoresizingMaskIntoConstraints = false
        kindContainer.clipsToBounds = true
        kindSegmented.translatesAutoresizingMaskIntoConstraints = false
        kindSegmented.selectedSegmentIndex = 0
        kindSegmented.addTarget(self, action: #selector(onKindChanged), for: .valueChanged)
        kindContainer.addSubview(kindSegmented)
        controlsContainer.addArrangedSubview(kindContainer)
        kindHeightConstraint = kindContainer.heightAnchor.constraint(equalToConstant: 0)

        // Barre de filtres Vidéos : « Filtres » + filtres actifs en chips
        filtersContainer.translatesAutoresizingMaskIntoConstraints = false
        filtersContainer.clipsToBounds = true
        filtersScrollView.translatesAutoresizingMaskIntoConstraints = false
        filtersScrollView.showsHorizontalScrollIndicator = false
        filtersScrollView.alwaysBounceHorizontal = true
        filtersStack.translatesAutoresizingMaskIntoConstraints = false
        filtersStack.axis = .horizontal
        filtersStack.spacing = 8
        filtersStack.alignment = .center
        filtersScrollView.addSubview(filtersStack)
        filtersContainer.addSubview(filtersScrollView)
        controlsContainer.addArrangedSubview(filtersContainer)
        filtersHeightConstraint = filtersContainer.heightAnchor.constraint(equalToConstant: 46)

        NSLayoutConstraint.activate([
            kindHeightConstraint,
            kindSegmented.leadingAnchor.constraint(equalTo: kindContainer.leadingAnchor, constant: 16),
            kindSegmented.trailingAnchor.constraint(equalTo: kindContainer.trailingAnchor, constant: -16),
            kindSegmented.centerYAnchor.constraint(equalTo: kindContainer.centerYAnchor),

            filtersHeightConstraint,
            filtersScrollView.leadingAnchor.constraint(equalTo: filtersContainer.leadingAnchor),
            filtersScrollView.trailingAnchor.constraint(equalTo: filtersContainer.trailingAnchor),
            filtersScrollView.topAnchor.constraint(equalTo: filtersContainer.topAnchor),
            filtersScrollView.bottomAnchor.constraint(equalTo: filtersContainer.bottomAnchor),

            filtersStack.topAnchor.constraint(equalTo: filtersScrollView.contentLayoutGuide.topAnchor),
            filtersStack.bottomAnchor.constraint(equalTo: filtersScrollView.contentLayoutGuide.bottomAnchor),
            filtersStack.leadingAnchor.constraint(equalTo: filtersScrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            filtersStack.trailingAnchor.constraint(equalTo: filtersScrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            filtersStack.heightAnchor.constraint(equalTo: filtersScrollView.frameLayoutGuide.heightAnchor)
        ])
    }

    private var hasActiveFilters: Bool {
        filters.category != nil || filters.sort != .relevant || filters.minimumRating > 0
            || filters.minimumDurationMinutes > 0 || filters.onlyHD || filters.platform != nil
    }

    /// V4.6.24 : chips de filtres — « Filtres » puis chaque filtre actif.
    private func rebuildFilterChips() {
        guard isViewLoaded else { return }
        filtersStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let active = hasActiveFilters
        filtersStack.addArrangedSubview(makeFilterChip(title: active ? "Filtres · actifs" : "Filtres",
                                                       symbol: "slider.horizontal.3",
                                                       highlighted: active))
        guard active else { return }
        if let platform = filters.platform {
            filtersStack.addArrangedSubview(makeFilterChip(title: "Site : \(platform.displayName)", symbol: "globe", highlighted: true))
        }
        if let cat = filters.category ?? filters.categoryLabel, !cat.isEmpty {
            filtersStack.addArrangedSubview(makeFilterChip(title: "Catégorie : \(cat)", symbol: "tag.fill", highlighted: true))
        }
        if filters.sort != .relevant {
            filtersStack.addArrangedSubview(makeFilterChip(title: "Tri : \(filters.sort.label)", symbol: "arrow.up.arrow.down", highlighted: true))
        }
        if filters.minimumDurationMinutes > 0 {
            filtersStack.addArrangedSubview(makeFilterChip(title: "≥ \(filters.minimumDurationMinutes) min", symbol: "clock.fill", highlighted: true))
        }
        if filters.minimumRating > 0 {
            filtersStack.addArrangedSubview(makeFilterChip(title: "≥ \(filters.minimumRating) %", symbol: "star.fill", highlighted: true))
        }
        if filters.onlyHD {
            filtersStack.addArrangedSubview(makeFilterChip(title: "HD uniquement", symbol: "sparkles.tv.fill", highlighted: true))
        }
    }

    private func makeFilterChip(title: String, symbol: String, highlighted: Bool) -> UIButton {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        var cfg = UIButton.Configuration.plain()
        cfg.title = title
        cfg.image = UIImage(systemName: symbol,
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        cfg.imagePadding = 6
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        cfg.cornerStyle = .capsule
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        if highlighted {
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
            self?.onFilterTap()
        })
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 34).isActive = true
        btn.accessibilityLabel = title
        return btn
    }

    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileCell.self, forCellWithReuseIdentifier: ProfileCell.reuseID)
        collectionView.register(LoadMoreFooterView.self,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
                                withReuseIdentifier: LoadMoreFooterView.reuseID)

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        skeletonGrid.isHidden = true
        view.addSubview(skeletonGrid)
        view.addSubview(bottomSkeleton)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: controlsContainer.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            skeletonGrid.topAnchor.constraint(equalTo: controlsContainer.bottomAnchor),
            skeletonGrid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skeletonGrid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            skeletonGrid.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            bottomSkeleton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bottomSkeleton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            if self.showsVideos {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                if let video = self.videos.first(where: { $0.globalID == id || $0.videoID == id }) { cell.configure(with: video) }
                return cell
            }
            let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileCell.reuseID, for: ip) as! ProfileCell
            if let profile = self.profiles.first(where: { $0.globalID == id || $0.id == id }) {
                cell.configure(with: profile, kind: profile.kind)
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
                self?.loadNextPage()
            }
            return footer
        }
    }

    private func setupSuggestions() {
        suggestionsContainer.translatesAutoresizingMaskIntoConstraints = false
        suggestionsContainer.backgroundColor = .systemGroupedBackground
        suggestionsContainer.isHidden = true
        view.addSubview(suggestionsContainer)

        suggestionsTable.translatesAutoresizingMaskIntoConstraints = false
        suggestionsTable.dataSource = self
        suggestionsTable.delegate = self
        suggestionsTable.register(UITableViewCell.self, forCellReuseIdentifier: "SuggestionCell")
        suggestionsTable.backgroundColor = .clear
        suggestionsTable.keyboardDismissMode = .onDrag
        suggestionsTable.rowHeight = 56
        suggestionsContainer.addSubview(suggestionsTable)

        NSLayoutConstraint.activate([
            suggestionsContainer.topAnchor.constraint(equalTo: controlsContainer.bottomAnchor),
            suggestionsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            suggestionsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            suggestionsContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            suggestionsTable.topAnchor.constraint(equalTo: suggestionsContainer.topAnchor),
            suggestionsTable.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor),
            suggestionsTable.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor),
            suggestionsTable.bottomAnchor.constraint(equalTo: suggestionsContainer.bottomAnchor)
        ])
    }

    private func setupStateView() {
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
        stateIconWrap.addSubview(stateIconView)

        var actCfg = UIButton.Configuration.tinted()
        actCfg.title = "Explorer les comptes"
        actCfg.image = UIImage(systemName: "person.2.fill",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        actCfg.imagePadding = 6
        actCfg.cornerStyle = .capsule
        actCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        actCfg.baseBackgroundColor = ThemeManager.shared.accentColor
        actCfg.baseForegroundColor = ThemeManager.shared.accentColor
        actCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        stateActionButton.configuration = actCfg
        stateActionButton.translatesAutoresizingMaskIntoConstraints = false
        stateActionButton.isHidden = true
        stateActionButton.addAction(UIAction { [weak self] _ in self?.exploreAccounts() }, for: .touchUpInside)

        stateView.addArrangedSubview(stateIconWrap)
        stateView.addArrangedSubview(statusLabel)
        stateView.addArrangedSubview(stateActionButton)
        stateView.setCustomSpacing(14, after: stateIconWrap)
        stateView.setCustomSpacing(14, after: statusLabel)
        view.addSubview(stateView)

        NSLayoutConstraint.activate([
            stateIconWrap.widthAnchor.constraint(equalToConstant: 72),
            stateIconWrap.heightAnchor.constraint(equalToConstant: 72),
            stateIconView.centerXAnchor.constraint(equalTo: stateIconWrap.centerXAnchor),
            stateIconView.centerYAnchor.constraint(equalTo: stateIconWrap.centerYAnchor),

            stateView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stateView.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -8),
            stateView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 30),
            stateView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -30),
            statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 320)
        ])
    }

    private func applyStateTheme() {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        stateIconWrap.backgroundColor = incognito ? theme.accentColor.withAlphaComponent(0.16) : theme.accentColor.withAlphaComponent(0.14)
        stateIconWrap.layer.borderWidth = incognito ? 1 : 0
        stateIconWrap.layer.borderColor = theme.accentColor.withAlphaComponent(0.5).cgColor
        stateIconView.tintColor = theme.accentColor
        statusLabel.textColor = incognito ? ThemeManager.incognitoSecondaryText : .secondaryLabel
        var actCfg = stateActionButton.configuration
        actCfg?.baseBackgroundColor = theme.accentColor
        actCfg?.baseForegroundColor = theme.accentColor
        stateActionButton.configuration = actCfg
    }

    /// Ouvre l'annuaire des comptes depuis l'état vide de la recherche vidéo.
    private func exploreAccounts() {
        ThemeManager.shared.haptic()
        searchController.searchBar.selectedScopeButtonIndex = 1
        hideSuggestions()
        mode = .accounts
        updateScopeUI()
        restartSearch()
    }

    private func applyPresets() {
        if let index = presetKindIndex {
            setMode(.accounts)
            kindSegmented.selectedSegmentIndex = min(index, kindSegmented.numberOfSegments - 1)
            performSearch(reset: true)
        } else {
            updateScopeUI()
            showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
        }
    }

    private func showEmptyState(_ text: String) {
        hideLoadingState()
        statusLabel.text = text
        stateView.isHidden = false
        stateIconView.isHidden = false
        let lower = text.lowercased()
        let symbol: String
        if lower.contains("connexion") || lower.contains("réseau") || lower.contains("erreur")
            || lower.contains("indisponible") || lower.contains("expir") {
            symbol = "wifi.slash"
        } else {
            symbol = "magnifyingglass"
        }
        stateIconView.image = UIImage(systemName: symbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold))
        stateActionButton.isHidden = !(showsVideos && text.hasPrefix("Saisissez"))
        applyStateTheme()
    }

    // MARK: - V4.6.25 Squelettes de chargement

    private func showLoadingState() {
        stateView.isHidden = true
        skeletonGrid.isHidden = false
        skeletonGrid.setSkeletonAnimating(true)
    }

    private func hideLoadingState() {
        skeletonGrid.setSkeletonAnimating(false)
        skeletonGrid.isHidden = true
    }

    private func showLoadingMore(_ on: Bool) {
        // V4.6.26 : la pagination s'affiche dans le pied de liste (LoadMoreFooterView).
        if on {
            footerState = .loading
        } else if footerState == .loading {
            let empty = showsVideos ? videos.isEmpty : profiles.isEmpty
            footerState = (lastPageReached || empty) ? .hidden : .idle
        }
        reloadFooter()
    }

    private func reloadFooter() {
        for view in collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter) {
            (view as? LoadMoreFooterView)?.configure(state: footerState)
        }
    }

    /// Si le contenu affiché ne remplit pas l'écran, enchaîne la page suivante.
    private func ensureViewportFilled() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isViewLoaded, self.hasActiveSearch, !self.loading, !self.lastPageReached else { return }
            let count = self.showsVideos ? self.videos.count : self.profiles.count
            let visible = self.collectionView.bounds.height
            if count > 0, visible > 0, self.collectionView.contentSize.height <= visible + 8 {
                self.loadNextPage()
            }
        }
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] _, env in
            guard let self = self else { return nil }
            if self.showsVideos { return self.videoSection(env: env) }
            return self.profileSection(env: env)
        }
    }

    private func videoSection(env: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let containerWidth = max(320, env.container.effectiveContentSize.width)
        let columns = containerWidth >= 680 ? 3 : 2
        let sectionHorizontalInset: CGFloat = 12
        let itemHorizontalInset: CGFloat = 4
        let cardWidth = floor((containerWidth - sectionHorizontalInset * 2) / CGFloat(columns)) - itemHorizontalInset * 2
        let rowHeight = VideoCell.preferredHeight(forWidth: cardWidth) + 8

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                            heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: itemHorizontalInset, bottom: 4, trailing: itemHorizontalInset)
        let subitems = Array(repeating: item, count: columns)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                         heightDimension: .absolute(rowHeight)),
                                                       subitems: subitems)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: sectionHorizontalInset, bottom: 12, trailing: sectionHorizontalInset)
        section.boundarySupplementaryItems = [makeFooterItem()]
        return section
    }

    /// V4.6.26 : pied de liste (squelette / « Charger plus ») de la grille.
    private func makeFooterItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0),
                                          heightDimension: .absolute(64))
        return NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: size,
            elementKind: UICollectionView.elementKindSectionFooter,
            alignment: .bottom
        )
    }

    private func profileSection(env: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let containerWidth = max(320, env.container.effectiveContentSize.width)
        let columns = containerWidth >= 680 ? 5 : 3
        let cardWidth = floor((containerWidth - 20) / CGFloat(columns)) - 10
        let rowHeight = ceil(cardWidth * 0.68 + 68)

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                            heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        let subitems = Array(repeating: item, count: columns)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                         heightDimension: .absolute(rowHeight)),
                                                       subitems: subitems)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12)
        section.boundarySupplementaryItems = [makeFooterItem()]
        return section
    }

    private func updateScopeUI() {
        let videos = showsVideos
        kindContainer.isHidden = videos
        kindHeightConstraint.constant = videos ? 0 : 46
        filtersContainer.isHidden = !videos
        filtersHeightConstraint.constant = videos ? 46 : 0
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        rebuildFilterChips()
        view.layoutIfNeeded()
    }

    // MARK: - Suggestions (strictly gated by active keyboard editing)

    private func scheduleSuggestions(for text: String) {
        searchTask?.cancel()
        searchTask = nil
        suggestionGeneration += 1
        guard isEditingQuery, searchController.searchBar.isFirstResponder else {
            suggestionsContainer.isHidden = true
            return
        }
        let sGen = suggestionGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  sGen == self.suggestionGeneration,
                  self.isEditingQuery,
                  self.searchController.searchBar.isFirstResponder else { return }
            self.loadSuggestions(for: text, expectedGeneration: sGen)
        }
        searchTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func loadSuggestions(for text: String, expectedGeneration: Int) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else {
            suggestionSections = []
            isShowingRecentSearches = false
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
            if term.isEmpty {
                refreshRecentSearchSuggestions()
            }
            return
        }

        Task { [weak self] in
            guard let self = self else { return }
            let suggestions = (try? await ModernAPIService.shared.searchSuggestions(query: term)) ?? SearchSuggestions()
            await MainActor.run {
                guard expectedGeneration == self.suggestionGeneration,
                      self.isEditingQuery,
                      self.searchController.searchBar.isFirstResponder else {
                    self.suggestionsContainer.isHidden = true
                    return
                }
                let liveTerm = self.searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard liveTerm == term else { return }
                self.suggestionSections = self.buildSections(from: suggestions)
                self.isShowingRecentSearches = false
                self.suggestionsTable.reloadData()
                self.suggestionsContainer.isHidden = self.suggestionSections.isEmpty
            }
        }
    }

    // MARK: - V5.6.0 : recherches récentes (locales, max 12, jamais en incognito)

    /// Clé de comparaison : minuscules et sans accents pour éviter les doublons.
    private static func recentSearchKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private func storedRecentSearches() -> [String] {
        guard let raw = UserDefaults.standard.array(forKey: Self.recentSearchesKey) as? [String] else { return [] }
        var seen = Set<String>()
        var list: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = Self.recentSearchKey(trimmed)
            guard seen.insert(key).inserted else { continue }
            list.append(trimmed)
            if list.count >= Self.recentSearchesLimit { break }
        }
        return list
    }

    private func saveRecentSearches(_ list: [String]) {
        UserDefaults.standard.set(Array(list.prefix(Self.recentSearchesLimit)), forKey: Self.recentSearchesKey)
    }

    /// Enregistre une recherche validée (plus récente en tête, sans doublon).
    /// Ignorée en incognito : aucune trace.
    @discardableResult
    private func recordRecentSearch(_ term: String) -> Bool {
        guard !IncognitoManager.shared.isActive else { return false }
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let key = Self.recentSearchKey(trimmed)
        var list = storedRecentSearches().filter { Self.recentSearchKey($0) != key }
        list.insert(trimmed, at: 0)
        saveRecentSearches(list)
        return true
    }

    private func removeRecentSearch(_ term: String) {
        let key = Self.recentSearchKey(term)
        saveRecentSearches(storedRecentSearches().filter { Self.recentSearchKey($0) != key })
        // Laisse la fermeture du glissement se terminer avant de recharger la liste.
        DispatchQueue.main.async { [weak self] in
            self?.refreshRecentSearchSuggestions()
        }
    }

    private func clearRecentSearches() {
        UserDefaults.standard.removeObject(forKey: Self.recentSearchesKey)
        refreshRecentSearchSuggestions()
    }

    /// Affiche les recherches récentes sous la barre quand le champ est actif et vide.
    /// Jamais en incognito ; ne touche pas aux suggestions en cours sinon.
    private func refreshRecentSearchSuggestions() {
        guard !IncognitoManager.shared.isActive else {
            isShowingRecentSearches = false
            suggestionSections = []
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
            return
        }
        let liveText = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let recents = storedRecentSearches()
        guard isEditingQuery, searchController.searchBar.isFirstResponder, liveText.isEmpty, !recents.isEmpty else {
            if isShowingRecentSearches {
                isShowingRecentSearches = false
                suggestionSections = []
                suggestionsTable.reloadData()
            }
            suggestionsContainer.isHidden = true
            return
        }
        let header: String = Localizer.shared.translate("Recherches récentes")
        var rows: [SuggestionRow] = recents.map { .query($0) }
        rows.append(.clearRecent)
        suggestionSections = [SuggestionSection(title: header, rows: rows)]
        isShowingRecentSearches = true
        suggestionsTable.reloadData()
        suggestionsContainer.isHidden = false
    }

    private func buildSections(from suggestions: SearchSuggestions) -> [SuggestionSection] {
        var sections: [SuggestionSection] = []
        let base = AccountSession.shared.activeBaseURL

        let queries = Array(suggestions.queries.prefix(6))
        if !queries.isEmpty {
            sections.append(SuggestionSection(title: "Recherches suggérées", rows: queries.map { .query($0) }))
        }

        var profiles: [ProfileResult] = []
        var seen = Set<String>()
        for item in suggestions.pornstars {
            let key = item.name.lowercased()
            guard seen.insert(key).inserted else { continue }
            let slug = ModernAPIService.extractProfileSlug(from: item.slug) ?? item.slug
            let path = "\(base)/pornstar/\(slug)"
            profiles.append(AccountSession.normalizedSubscription(ProfileResult(
                id: path, name: item.name, kind: .pornstars,
                avatarURL: nil, videoCountText: nil, viewsText: nil, path: path
            )))
        }
        for item in suggestions.models {
            let key = item.name.lowercased()
            guard seen.insert(key).inserted else { continue }
            let slug = ModernAPIService.extractProfileSlug(from: item.slug) ?? item.slug
            let path = "\(base)/model/\(slug)"
            profiles.append(AccountSession.normalizedSubscription(ProfileResult(
                id: path, name: item.name, kind: .models,
                avatarURL: nil, videoCountText: nil, viewsText: nil, path: path
            )))
        }
        if !profiles.isEmpty {
            sections.append(SuggestionSection(title: "Stars et modèles", rows: profiles.prefix(8).map { .profile($0) }))
        }

        let channels = Array(suggestions.channels.prefix(6))
        if !channels.isEmpty {
            let rows = channels.map { item -> ProfileResult in
                let slug = ModernAPIService.extractProfileSlug(from: item.slug) ?? item.slug
                let path = "\(base)/channels/\(slug)"
                return AccountSession.normalizedSubscription(ProfileResult(
                    id: path, name: item.name, kind: .channels,
                    avatarURL: nil, videoCountText: nil, viewsText: nil, path: path
                ))
            }
            sections.append(SuggestionSection(title: "Chaînes", rows: rows.map { .profile($0) }))
        }

        return sections
    }

    // MARK: - Search & Popular Directory

    /// V4.6.26 : lance une NOUVELLE recherche (reset) — la suite passe par
    /// `loadNextPage()`. Les paramètres sont figés dans `request*`.
    private func performSearch(reset: Bool) {
        if reset { hideSuggestions() }
        guard reset else {
            loadNextPage()
            return
        }

        let term = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        currentQuery = term
        // V5.6.0 : mémorise la recherche validée (hors incognito et hors terme vide).
        if reset && !term.isEmpty && !IncognitoManager.shared.isActive {
            recordRecentSearch(term)
        }

        // Recherche vidéo sans terme et sans catégorie : rien à charger.
        if term.isEmpty && mode == .videos && filters.category == nil {
            cancelActiveSearch()
            videos = []
            profiles = []
            applySnapshot()
            rebuildFilterChips()
            showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
            return
        }

        // V4.6.26 : fige les paramètres de la recherche. Toutes les pages suivantes
        // utiliseront ce même instantané (+ page=N), même si le champ change ensuite.
        generation += 1
        requestTerm = term
        requestMode = mode
        requestKindIndex = kindIndex
        requestFilters = filters
        requestNextURL = nil
        hasActiveSearch = true
        page = 0
        videos = []
        profiles = []
        lastPageReached = false
        consecutiveEmptyPages = 0
        loading = false
        footerState = .hidden
        refreshControl.endRefreshing()
        rebuildFilterChips()
        applySnapshot()
        stateView.isHidden = true
        loadPage(1)
    }

    /// Annule toute recherche en cours (champ vidé, changement de mode…).
    private func cancelActiveSearch() {
        generation += 1
        loading = false
        hasActiveSearch = false
        page = 0
        lastPageReached = false
        consecutiveEmptyPages = 0
        requestTerm = ""
        requestNextURL = nil
        footerState = .hidden
        reloadFooter()
        hideLoadingState()
        refreshControl.endRefreshing()
    }

    /// Charge la page suivante de la recherche active (scroll, derniers éléments,
    /// pied de liste ou bouton « Charger plus »).
    private func loadNextPage() {
        guard hasActiveSearch, !loading, !lastPageReached else { return }
        if requestMode == .videos && requestTerm.isEmpty && requestFilters.category == nil { return }
        loadPage(page + 1)
    }

    /// Charge une page de la recherche active. `targetPage == 1` = première page.
    private func loadPage(_ targetPage: Int) {
        guard hasActiveSearch, !loading else { return }
        if targetPage > 1 {
            guard !lastPageReached, page < 100 else { return }
        }
        generation += 1
        let gen = generation
        loading = true
        let searchTerm = requestTerm
        let searchMode = requestMode
        let kindIdx = requestKindIndex
        let activeFilters = requestFilters
        let explicitNextURL = targetPage > 1 ? requestNextURL : nil

        if targetPage == 1 {
            stateView.isHidden = true
            footerState = .hidden
            reloadFooter()
            showLoadingState()
        } else {
            footerState = .loading
            reloadFooter()
        }

        Task { [weak self] in
            guard let self = self else { return }
            do {
                // V5.5.0 : la recherche (vidéos et profils) fusionne les sites affichés
                // dans la Recherche, triés par pertinence, via MultiSourceService.
                let multiActive = PlatformRegistry.shared.usesMixedFeeds(for: .search)
                if searchMode == .videos {
                    let found: [Video]
                    var more: Bool? = nil
                    var nextLink: String? = nil
                    if multiActive {
                        let pageResult = await MultiSourceService.shared.searchVideos(query: searchTerm,
                                                                                      filters: activeFilters,
                                                                                      page: targetPage)
                        found = pageResult.items
                        more = pageResult.hasMore
                    } else {
                        // Pagination réelle par lien de page du site (« page 1, 2, 3… »).
                        let pageResult = try await ModernAPIService.shared.searchVideosPage(query: searchTerm,
                                                                                            filters: activeFilters,
                                                                                            page: targetPage,
                                                                                            explicitURL: explicitNextURL)
                        found = pageResult.videos
                        more = pageResult.hasMore
                        nextLink = pageResult.nextURL
                    }
                    await MainActor.run {
                        guard gen == self.generation else { return }
                        self.loading = false
                        self.requestNextURL = nextLink
                        let known = Set(self.videos.map { $0.globalID })
                        var seen = known
                        let unique = found.filter { seen.insert($0.globalID).inserted }
                        self.videos.append(contentsOf: unique)
                        self.handleLoadedPage(targetPage: targetPage,
                                              serverCount: found.count,
                                              uniqueCount: unique.count,
                                              nextPageAvailable: more)
                    }
                } else if searchTerm.isEmpty {
                    if multiActive {
                        let kind: ProfileKind = kindIdx == 2 ? .models : (kindIdx == 3 ? .channels : .pornstars)
                        let pageResult = await MultiSourceService.shared.popularProfiles(kind: kind, page: targetPage)
                        await MainActor.run {
                            guard gen == self.generation else { return }
                            self.loading = false
                            let known = Set(self.profiles.map { $0.globalID })
                            var seen = known
                            let unique = pageResult.items.filter { seen.insert($0.globalID).inserted }
                            self.profiles.append(contentsOf: unique)
                            self.handleLoadedPage(targetPage: targetPage, serverCount: pageResult.items.count,
                                                  uniqueCount: unique.count, nextPageAvailable: pageResult.hasMore)
                        }
                    } else {
                        let found = try await ModernAPIService.shared.popularProfiles(kindIndex: kindIdx, page: targetPage)
                        await MainActor.run {
                            guard gen == self.generation else { return }
                            self.loading = false
                            let known = Set(self.profiles.map { $0.globalID })
                            var seen = known
                            let unique = found.filter { seen.insert($0.globalID).inserted }
                            self.profiles.append(contentsOf: unique)
                            self.handleLoadedPage(targetPage: targetPage, serverCount: found.count, uniqueCount: unique.count)
                        }
                    }
                } else {
                    var found: [ProfileResult] = []
                    var more: Bool? = nil
                    if multiActive {
                        if kindIdx == 0 {
                            let stars = await MultiSourceService.shared.searchProfiles(query: searchTerm, kind: .pornstars, page: targetPage)
                            let models = await MultiSourceService.shared.searchProfiles(query: searchTerm, kind: .models, page: targetPage)
                            let channels = await MultiSourceService.shared.searchProfiles(query: searchTerm, kind: .channels, page: targetPage)
                            // V5.6.0 : plus d'alternance entre types — fusion par pertinence.
                            found = Self.mergeProfilesByRelevance([stars.items, models.items, channels.items],
                                                                  query: searchTerm, page: targetPage)
                            more = stars.hasMore || models.hasMore || channels.hasMore
                        } else {
                            let pageResult = await MultiSourceService.shared.searchProfiles(query: searchTerm,
                                                                                          kind: self.kindForIndex(kindIdx),
                                                                                          page: targetPage)
                            found = pageResult.items
                            more = pageResult.hasMore
                        }
                    } else if kindIdx == 0 {
                        found = await ModernAPIService.shared.searchAllProfiles(query: searchTerm, page: targetPage)
                    } else {
                        found = (try? await ModernAPIService.shared.searchProfiles(query: searchTerm,
                                                                                  kind: self.kindForIndex(kindIdx),
                                                                                  page: targetPage)) ?? []
                    }
                    await MainActor.run {
                        guard gen == self.generation else { return }
                        self.loading = false
                        let known = Set(self.profiles.map { $0.globalID })
                        var seen = known
                        let unique = found.filter { seen.insert($0.globalID).inserted }
                        self.profiles.append(contentsOf: unique)
                        self.handleLoadedPage(targetPage: targetPage, serverCount: found.count, uniqueCount: unique.count, nextPageAvailable: more)
                    }
                }
            } catch {
                await MainActor.run {
                    guard gen == self.generation else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    self.hideLoadingState()
                    if targetPage == 1 {
                        // Première page en échec : message d'erreur, aucune pagination fantôme.
                        self.footerState = .hidden
                        self.hasActiveSearch = false
                        self.reloadFooter()
                        self.applySnapshot()
                        self.showEmptyState(error.localizedDescription)
                    } else {
                        // Les résultats restent affichés ; le pied de liste propose
                        // « Charger plus » pour réessayer immédiatement.
                        self.footerState = .idle
                        self.applySnapshot()
                    }
                }
            }
        }
    }

    /// Traite une page chargée : avance la pagination, met à jour le pied de liste
    /// et enchaîne si la page ne contenait que des doublons ou si l'écran n'est pas rempli.
    private func handleLoadedPage(targetPage: Int, serverCount: Int, uniqueCount: Int, nextPageAvailable: Bool? = nil) {
        refreshControl.endRefreshing()
        hideLoadingState()
        if uniqueCount > 0 {
            page = targetPage
            consecutiveEmptyPages = 0
            if let available = nextPageAvailable, !available {
                // V5.0.0 : le site n'a pas fourni de lien « page suivante » : fin de liste.
                lastPageReached = true
                footerState = .hidden
            } else {
                lastPageReached = false
                footerState = .idle
            }
        } else {
            page = targetPage
            consecutiveEmptyPages += 1
            if serverCount == 0 || consecutiveEmptyPages >= 2 || targetPage >= 100 {
                lastPageReached = true
                footerState = .hidden
            } else {
                footerState = .loading
            }
        }
        applySnapshot()
        let isEmpty = showsVideos ? videos.isEmpty : profiles.isEmpty
        if isEmpty {
            if showsVideos && requestTerm.isEmpty && requestFilters.category == nil {
                showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
            } else {
                showEmptyState(showsVideos
                    ? "Aucun résultat vidéo. Vérifiez la connexion ou changez de terme."
                    : "Aucun profil trouvé.")
            }
        } else {
            stateView.isHidden = true
        }
        if uniqueCount == 0 && !lastPageReached {
            // Page sans nouveauté mais flux non terminé : enchaîne sur la suivante.
            let next = page + 1
            DispatchQueue.main.async { [weak self] in
                self?.loadPage(next)
            }
        } else {
            ensureViewportFilled()
        }
    }

    private func setMode(_ newMode: SearchMode) {
        mode = newMode
        searchController.searchBar.selectedScopeButtonIndex = (newMode == .videos) ? 0 : 1
        suggestionSections = []
        suggestionsTable.reloadData()
        hideSuggestions()
        updateScopeUI()
    }

    private func restartSearch() {
        hideSuggestions()
        cancelActiveSearch()
        applySnapshot()
        rebuildFilterChips()
        let term = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if mode == .accounts || !term.isEmpty || filters.category != nil {
            performSearch(reset: true)
        } else {
            showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
        }
    }

    // MARK: - V5.6.0 : fusion par pertinence des profils « Tous » (stars, modèles, chaînes)

    private struct ProfileQueryContext {
        let query: String
        let tokens: [String]

        init(query raw: String) {
            let normalized = SearchViewController.normalizedProfileText(raw)
            self.query = normalized
            self.tokens = normalized.split(separator: " ").map(String.init)
        }
    }

    /// Normalise un nom ou une requête : minuscules, sans accents, séparateurs → espace.
    private static func normalizedProfileText(_ raw: String) -> String {
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                 locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var out = ""
        out.reserveCapacity(folded.count)
        var lastWasSpace = true
        for ch in folded {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Pertinence d'un nom : expression exacte, couverture des mots, début du nom.
    private static func profileTextRelevance(_ text: String, context: ProfileQueryContext) -> Double {
        guard !context.tokens.isEmpty else { return 0 }
        let normalized = normalizedProfileText(text)
        guard !normalized.isEmpty else { return 0 }
        var score = 0.0
        if !context.query.isEmpty && normalized.contains(context.query) {
            score += 0.70
        }
        let words = normalized.split(separator: " ").map(String.init)
        let wordSet = Set(words)
        var matched = 0
        for token in context.tokens {
            if wordSet.contains(token) {
                matched += 1
            } else if words.contains(where: { $0.hasPrefix(token) || (token.count >= 4 && $0.contains(token)) }) {
                matched += 1
            }
        }
        score += 0.55 * Double(matched) / Double(context.tokens.count)
        if matched == context.tokens.count {
            score += 0.15
            if let first = words.first, let token = context.tokens.first, first.hasPrefix(token) {
                score += 0.10
            }
        }
        return min(1.0, score)
    }

    /// Note d'un profil : correspondance du nom avec la requête, puis rang dans sa liste
    /// (même formule que MultiSourceService : 0,65 × nom + 0,35 × rang).
    private static func profileRelevanceScore(_ profile: ProfileResult, rank: Int, context: ProfileQueryContext) -> Double {
        let rankScore = 1.0 / (1.0 + 0.06 * Double(max(0, rank)))
        guard !context.tokens.isEmpty else { return rankScore }
        let name = profileTextRelevance(profile.name, context: context)
        return 0.65 * name + 0.35 * rankScore
    }

    /// Fusionne les listes de profils (stars, modèles, chaînes) en une seule liste
    /// triée par pertinence, sans alternance ni égalité entre types ni entre sites.
    /// Les doublons sont retirés dans l'ordre d'arrivée (le premier est le mieux classé).
    private static func mergeProfilesByRelevance(_ buckets: [[ProfileResult]], query: String, page: Int) -> [ProfileResult] {
        let context = ProfileQueryContext(query: query)
        var candidates: [(bucket: Int, rank: Int, profile: ProfileResult, score: Double)] = []
        // Chaque liste est déjà triée par pertinence par MultiSourceService (24 par page).
        for (bucketIndex, bucket) in buckets.enumerated() {
            for (offset, profile) in bucket.enumerated() {
                let rank = max(0, page - 1) * 24 + offset
                let score = profileRelevanceScore(profile, rank: rank, context: context)
                candidates.append((bucketIndex, rank, profile, score))
            }
        }
        candidates.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.bucket != b.bucket { return a.bucket < b.bucket }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.profile.name.localizedCaseInsensitiveCompare(b.profile.name) == .orderedAscending
        }
        var seen = Set<String>()
        var out: [ProfileResult] = []
        for cand in candidates where seen.insert(cand.profile.globalID).inserted {
            out.append(cand.profile)
        }
        return out
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        if showsVideos {
            snapshot.appendItems(videos.map { $0.globalID }, toSection: 0)
        } else {
            snapshot.appendItems(profiles.map { $0.globalID }, toSection: 0)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        reloadFooter()
        DispatchQueue.main.async { [weak self] in
            self?.reloadFooter()
        }
    }

    private func kindForIndex(_ idx: Int) -> ProfileKind {
        switch idx {
        case 1: return .pornstars
        case 2: return .models
        default: return .channels
        }
    }

    // MARK: - Actions

    @objc private func onKindChanged() {
        ThemeManager.shared.haptic()
        hideSuggestions()
        restartSearch()
    }

    @objc private func onRefresh() {
        let query = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        currentQuery = query
        if mode == .videos && query.isEmpty && filters.category == nil {
            refreshControl.endRefreshing()
            return
        }
        restartSearch()
    }

    @objc private func onFilterTap() {
        ThemeManager.shared.haptic()
        // V5.1.0 : fenêtre complète des filtres (comme les fiches profil/vidéo),
        // avec un bouton « Valider » en bas.
        let vc = SearchFiltersViewController(filters: filters)
        vc.onApply = { [weak self] newFilters in
            guard let self = self else { return }
            self.filters = newFilters
            self.performSearch(reset: true)
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            nav.sheetPresentationController?.detents = [.large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            nav.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(nav, animated: true)
    }

    /// V5.1.0 : fenêtre « Lien vidéo » pour coller le lien d'une vidéo et l'ouvrir.
    private func presentVideoLinkSheet() {
        ThemeManager.shared.haptic()
        let vc = VideoLinkViewController()
        vc.onOpen = { [weak self] video in
            guard let self = self else { return }
            self.presentedViewController?.dismiss(animated: true) {
                self.presentVideo(video)
            }
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            nav.sheetPresentationController?.detents = [.large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            nav.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(nav, animated: true)
    }

    private func hideSuggestions() {
        isEditingQuery = false
        isShowingRecentSearches = false
        searchTask?.cancel()
        searchTask = nil
        suggestionGeneration += 1
        suggestionsContainer.isHidden = true
    }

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

    private func presentProfile(_ profile: ProfileResult) {
        let detail = ProfileDetailViewController()
        detail.profile = profile
        detail.kind = profile.kind
        detail.initialSubscribedState = AccountSession.shared.knownSubscriptionState(for: profile)
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }
}

extension SearchViewController: UISearchControllerDelegate, UISearchBarDelegate {
    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        isEditingQuery = true
        let text = searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty {
            refreshRecentSearchSuggestions()
        } else if videos.isEmpty && profiles.isEmpty && !suggestionSections.isEmpty {
            suggestionsContainer.isHidden = false
        }
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        guard searchBar.isFirstResponder else { return }
        isEditingQuery = true
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            searchTask?.cancel()
            suggestionGeneration += 1
            refreshRecentSearchSuggestions()
            return
        }
        if isShowingRecentSearches {
            isShowingRecentSearches = false
            suggestionSections = []
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
        }
        scheduleSuggestions(for: trimmed)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        hideSuggestions()
        searchBar.resignFirstResponder()
        performSearch(reset: true)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        hideSuggestions()
        if mode == .accounts {
            searchBar.text = ""
            currentQuery = ""
            restartSearch()
        }
    }

    func willDismissSearchController(_ searchController: UISearchController) {
        hideSuggestions()
    }

    func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
        ThemeManager.shared.haptic()
        hideSuggestions()
        mode = (selectedScope == 0) ? .videos : .accounts
        updateScopeUI()
        let text = searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        currentQuery = text
        restartSearch()
    }
}

extension SearchViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        ThemeManager.shared.haptic()
        if showsVideos {
            if let video = videos.first(where: { $0.globalID == id || $0.videoID == id }) { presentVideo(video) }
        } else if let profile = profiles.first(where: { $0.globalID == id || $0.id == id }) {
            presentProfile(profile)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // V4.6.26 : seuil fiable (distance restante avant le bas), sans calcul d'insets.
        guard scrollView === collectionView else { return }
        guard hasActiveSearch, !loading, !lastPageReached else { return }
        let count = showsVideos ? videos.count : profiles.count
        guard count > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + scrollView.bounds.height)
        if remaining < 600 {
            loadNextPage()
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        // Charge la page suivante quand les derniers éléments approchent (écrans courts).
        guard hasActiveSearch, !loading, !lastPageReached else { return }
        let count = showsVideos ? videos.count : profiles.count
        guard count > 0, indexPath.item >= count - 6 else { return }
        loadNextPage()
    }

    func collectionView(_ collectionView: UICollectionView,
                        willDisplaySupplementaryView view: UICollectionReusableView,
                        forElementKind elementKind: String,
                        at indexPath: IndexPath) {
        // L'apparition du pied de liste déclenche aussi le chargement suivant.
        guard elementKind == UICollectionView.elementKindSectionFooter else { return }
        if footerState == .idle { loadNextPage() }
    }
}

extension SearchViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { suggestionSections.count }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        suggestionSections[section].title
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        suggestionSections[section].rows.count
    }

    /// V4.6.24 : pastille d'icône ronde aux coins doux pour les suggestions.
    private func makeSuggestionBadge(symbol: String, color: UIColor) -> UIImage? {
        let size = CGSize(width: 32, height: 32)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 9)
            color.setFill()
            path.fill()
            let cfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            if let sym = UIImage(systemName: symbol, withConfiguration: cfg)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                sym.draw(at: CGPoint(x: (size.width - sym.size.width) * 0.5,
                                     y: (size.height - sym.size.height) * 0.5))
            }
        }
    }

    private func suggestionAccessory(_ symbol: String) -> UIView {
        let iv = UIImageView(image: UIImage(systemName: symbol,
                                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
        iv.tintColor = .tertiaryLabel
        iv.contentMode = .center
        iv.frame = CGRect(x: 0, y: 0, width: 20, height: 22)
        return iv
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SuggestionCell", for: indexPath)
        let row = suggestionSections[indexPath.section].rows[indexPath.row]
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        let titleFont = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))

        switch row {
        case .query(let text):
            var config = UIListContentConfiguration.cell()
            config.text = text
            config.textProperties.font = titleFont
            config.textProperties.adjustsFontForContentSizeCategory = true
            config.textProperties.color = .label
            let symbol = isShowingRecentSearches ? "clock.arrow.circlepath" : "magnifyingglass"
            let badge = isShowingRecentSearches ? theme.accentBackgroundColor.withAlphaComponent(0.75) : theme.accentBackgroundColor
            config.image = makeSuggestionBadge(symbol: symbol, color: badge)
            config.imageToTextPadding = 12
            cell.contentConfiguration = config
            cell.accessoryView = suggestionAccessory("arrow.up.left")

        case .clearRecent:
            var config = UIListContentConfiguration.cell()
            let clearTitle: String = Localizer.shared.translate("Effacer les recherches récentes")
            config.text = clearTitle
            config.textProperties.font = titleFont
            config.textProperties.adjustsFontForContentSizeCategory = true
            config.textProperties.color = .systemRed
            config.image = makeSuggestionBadge(symbol: "trash", color: .systemRed)
            config.imageToTextPadding = 12
            cell.contentConfiguration = config
            cell.accessoryView = nil

        case .profile(let profile):
            var config = UIListContentConfiguration.subtitleCell()
            config.text = profile.name
            config.secondaryText = "\(profile.kind.label) · voir le profil"
            config.textProperties.font = titleFont
            config.textProperties.adjustsFontForContentSizeCategory = true
            config.textProperties.color = .label
            config.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
            config.secondaryTextProperties.adjustsFontForContentSizeCategory = true
            config.secondaryTextProperties.color = incognito ? ThemeManager.incognitoSecondaryText : .secondaryLabel
            let badgeColor: UIColor
            switch profile.kind {
            case .pornstars: badgeColor = .systemPink
            case .models: badgeColor = .systemPurple
            case .channels: badgeColor = .systemBlue
            }
            config.image = makeSuggestionBadge(symbol: profile.kind.systemImage, color: badgeColor)
            config.imageToTextPadding = 12
            cell.contentConfiguration = config
            cell.accessoryView = suggestionAccessory("chevron.right")
        }
        cell.backgroundColor = theme.cardColor
        cell.selectionStyle = .default
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section < suggestionSections.count,
              indexPath.row < suggestionSections[indexPath.section].rows.count else { return }
        ThemeManager.shared.haptic()
        let row = suggestionSections[indexPath.section].rows[indexPath.row]
        if case .clearRecent = row {
            clearRecentSearches()
            return
        }
        hideSuggestions()
        searchController.searchBar.resignFirstResponder()

        switch row {
        case .query(let text):
            searchController.searchBar.text = text
            setMode(.videos)
            performSearch(reset: true)
        case .profile(let profile):
            presentProfile(profile)
        case .clearRecent:
            break
        }
    }

    /// V5.6.0 : glisser vers la gauche sur une recherche récente pour la supprimer.
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard isShowingRecentSearches,
              indexPath.section < suggestionSections.count,
              indexPath.row < suggestionSections[indexPath.section].rows.count else { return nil }
        guard case .query(let text) = suggestionSections[indexPath.section].rows[indexPath.row] else { return nil }
        let deleteTitle: String = Localizer.shared.translate("Supprimer")
        let action = UIContextualAction(style: .destructive, title: deleteTitle) { [weak self] _, _, completion in
            self?.removeRecentSearch(text)
            completion(true)
        }
        action.image = UIImage(systemName: "trash")
        let configuration = UISwipeActionsConfiguration(actions: [action])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }
}

final class CategoryPickerViewController: UITableViewController {
    private let categories: [String]
    private let selected: String?
    var onSelect: ((String?) -> Void)?

    init(categories: [String], selected: String?) {
        self.categories = ["Toutes"] + categories
        self.selected = selected
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Catégorie"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "CategoryCell")
    }

    /// V5.1.0 : poussé depuis la fenêtre des filtres (retour arrière), ou fermé s'il est présenté seul.
    private func close() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        categories.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "CategoryCell", for: indexPath)
        let name = categories[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.text = name
        cell.contentConfiguration = config
        let isSelected = (name == "Toutes" && selected == nil) || name == selected
        cell.accessoryType = isSelected ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let name = categories[indexPath.row]
        onSelect?(name == "Toutes" ? nil : name)
        close()
    }
}

// MARK: - V5.1.0 : fenêtre complète des filtres (bouton « Valider » en bas)

/// Fenêtre entière de sélection des filtres, présentée comme les fiches profil/vidéo
/// (feuille plein écran). Le filtre Plateforme ne propose que les sites activés.
final class SearchFiltersViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    private var draft: SearchFilters
    private let platforms: [PlatformID]
    private let sorts = VideoSort.allCases
    private let durations = [0, 5, 10, 20, 30]
    private let ratings = [0, 50, 70, 80, 85, 90]
    var onApply: ((SearchFilters) -> Void)?

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let bottomBar = UIView()
    private let applyButton = UIButton(type: .system)
    private var loadingCategories = false

    init(filters: SearchFilters) {
        self.draft = filters
        // V5.5.0 : uniquement les plateformes affichées dans la Recherche.
        self.platforms = PlatformRegistry.shared.platforms(for: .search)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Filtres"
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Réinitialiser", style: .plain,
                                                           target: self, action: #selector(onReset))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Fermer", style: .done,
                                                            target: self, action: #selector(onClose))
        let theme = ThemeManager.shared
        view.backgroundColor = theme.backgroundColor

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "FilterCell")
        view.addSubview(tableView)

        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.backgroundColor = theme.cardColor
        view.addSubview(bottomBar)

        let separator = UIView()
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = UIColor.separator.withAlphaComponent(0.35)
        bottomBar.addSubview(separator)

        applyButton.translatesAutoresizingMaskIntoConstraints = false
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Valider"
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = theme.accentBackgroundColor
        cfg.baseForegroundColor = theme.accentForegroundColor
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
            return out
        }
        applyButton.configuration = cfg
        applyButton.addAction(UIAction { [weak self] _ in
            self?.onApplyTap()
        }, for: .touchUpInside)
        bottomBar.addSubview(applyButton)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            separator.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            separator.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),

            applyButton.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 10),
            applyButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 16),
            applyButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -16),
            applyButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            applyButton.heightAnchor.constraint(equalToConstant: 52)
        ])
    }

    @objc private func onReset() {
        ThemeManager.shared.haptic()
        draft = SearchFilters()
        tableView.reloadData()
    }

    @objc private func onClose() {
        dismiss(animated: true)
    }

    private func onApplyTap() {
        ThemeManager.shared.haptic(.medium)
        view.endEditing(true)
        onApply?(draft)
        dismiss(animated: true)
    }

    // MARK: - Table

    func numberOfSections(in tableView: UITableView) -> Int { 6 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "Plateforme"
        case 1: return "Tri"
        case 2: return "Catégorie"
        case 3: return "Durée minimale"
        case 4: return "Note minimale"
        default: return "Options"
        }
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 else { return nil }
        return platforms.count > 1
            ? "Seuls les sites activés dans Réglages → Sites partenaires sont proposés."
            : "Activez d'autres sites dans Réglages → Sites partenaires pour filtrer par plateforme."
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 1 + platforms.count
        case 1: return sorts.count
        case 2: return 1
        case 3: return durations.count
        case 4: return ratings.count
        default: return 1
        }
    }

    private func makeCell(_ tableView: UITableView, title: String, checked: Bool = false, badge: UIImage? = nil) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "FilterCell")
            ?? UITableViewCell(style: .default, reuseIdentifier: "FilterCell")
        let theme = ThemeManager.shared
        var config = UIListContentConfiguration.cell()
        config.text = title
        config.textProperties.font = UIFont.systemFont(ofSize: 16, weight: .regular)
        config.textProperties.color = .label
        if let badge = badge {
            config.image = badge
            config.imageToTextPadding = 10
        }
        cell.contentConfiguration = config
        cell.backgroundColor = theme.cardColor
        cell.accessoryView = nil
        cell.accessoryType = checked ? .checkmark : .none
        cell.tintColor = theme.accentColor
        cell.selectionStyle = .default
        let bg = UIView()
        bg.backgroundColor = theme.accentColor.withAlphaComponent(0.12)
        cell.selectedBackgroundView = bg
        return cell
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let theme = ThemeManager.shared
        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                return makeCell(tableView, title: "Toutes", checked: draft.platform == nil)
            }
            let p = platforms[indexPath.row - 1]
            return makeCell(tableView, title: p.displayName,
                            checked: draft.platform == p,
                            badge: PlatformBadgeRenderer.image(for: p, size: 20))
        case 1:
            let sort = sorts[indexPath.row]
            return makeCell(tableView, title: sort.label, checked: draft.sort == sort)
        case 2:
            let cell = makeCell(tableView, title: draft.categoryLabel ?? draft.category ?? "Toutes")
            cell.accessoryType = .disclosureIndicator
            return cell
        case 3:
            let value = durations[indexPath.row]
            return makeCell(tableView, title: value == 0 ? "Toutes" : "≥ \(value) min",
                            checked: draft.minimumDurationMinutes == value)
        case 4:
            let value = ratings[indexPath.row]
            return makeCell(tableView, title: value == 0 ? "Toutes" : "≥ \(value) %",
                            checked: draft.minimumRating == value)
        default:
            let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchCell")
                ?? UITableViewCell(style: .default, reuseIdentifier: "SwitchCell")
            var config = UIListContentConfiguration.cell()
            config.text = "HD uniquement"
            config.textProperties.font = UIFont.systemFont(ofSize: 16, weight: .regular)
            config.textProperties.color = .label
            cell.contentConfiguration = config
            cell.backgroundColor = theme.cardColor
            cell.selectionStyle = .none
            let sw = UISwitch()
            sw.isOn = draft.onlyHD
            sw.onTintColor = theme.accentColor
            sw.addAction(UIAction { [weak self] action in
                guard let self = self, let sender = action.sender as? UISwitch else { return }
                self.draft.onlyHD = sender.isOn
            }, for: .valueChanged)
            cell.accessoryView = sw
            return cell
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        ThemeManager.shared.haptic()
        switch indexPath.section {
        case 0:
            draft.platform = (indexPath.row == 0) ? nil : platforms[indexPath.row - 1]
            tableView.reloadData()
        case 1:
            draft.sort = sorts[indexPath.row]
            tableView.reloadData()
        case 2:
            openCategoryPicker()
        case 3:
            draft.minimumDurationMinutes = durations[indexPath.row]
            tableView.reloadData()
        case 4:
            draft.minimumRating = ratings[indexPath.row]
            tableView.reloadData()
        default:
            break
        }
    }

    private func openCategoryPicker() {
        guard !loadingCategories else { return }
        loadingCategories = true
        Task { [weak self] in
            let categories = (try? await ModernAPIService.shared.categories()) ?? []
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.loadingCategories = false
                let picker = CategoryPickerViewController(categories: categories.map { $0.name },
                                                          selected: self.draft.category)
                picker.onSelect = { [weak self] name in
                    guard let self = self else { return }
                    self.draft.category = name
                    self.draft.categoryLabel = name
                    self.tableView.reloadData()
                }
                self.navigationController?.pushViewController(picker, animated: true)
            }
        }
    }
}

// MARK: - V5.1.0 : fenêtre « Lien vidéo » (coller un lien et ouvrir la vidéo)

final class VideoLinkViewController: UIViewController, UITextFieldDelegate {

    var onOpen: ((Video) -> Void)?

    private let textField = UITextField()
    private let errorLabel = UILabel()
    private let openButton = UIButton(type: .system)
    private var busy = false

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Lien vidéo"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Fermer", style: .done,
                                                            target: self, action: #selector(onClose))
        let theme = ThemeManager.shared
        view.backgroundColor = theme.backgroundColor

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        view.addSubview(stack)

        let info = UILabel()
        info.numberOfLines = 0
        info.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .medium))
        info.adjustsFontForContentSizeCategory = true
        info.textColor = .secondaryLabel
        info.text = "Collez le lien d'une vidéo (Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang ou Eporner) pour l'ouvrir directement."
        stack.addArrangedSubview(info)

        let fieldContainer = UIView()
        fieldContainer.translatesAutoresizingMaskIntoConstraints = false
        fieldContainer.backgroundColor = theme.cardColor
        fieldContainer.layer.cornerRadius = 14
        fieldContainer.layer.cornerCurve = .continuous
        fieldContainer.layer.borderWidth = 1
        fieldContainer.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        stack.addArrangedSubview(fieldContainer)

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.placeholder = "https://…"
        textField.keyboardType = .URL
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.returnKeyType = .go
        textField.clearButtonMode = .whileEditing
        textField.textColor = .label
        textField.font = UIFont.systemFont(ofSize: 16, weight: .regular)
        textField.delegate = self
        fieldContainer.addSubview(textField)
        NSLayoutConstraint.activate([
            textField.topAnchor.constraint(equalTo: fieldContainer.topAnchor),
            textField.bottomAnchor.constraint(equalTo: fieldContainer.bottomAnchor),
            textField.leadingAnchor.constraint(equalTo: fieldContainer.leadingAnchor, constant: 14),
            textField.trailingAnchor.constraint(equalTo: fieldContainer.trailingAnchor, constant: -10),
            textField.heightAnchor.constraint(equalToConstant: 50)
        ])

        errorLabel.numberOfLines = 0
        errorLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true
        stack.addArrangedSubview(errorLabel)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        ])

        openButton.translatesAutoresizingMaskIntoConstraints = false
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Ouvrir la vidéo"
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = theme.accentBackgroundColor
        cfg.baseForegroundColor = theme.accentForegroundColor
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
            return out
        }
        openButton.configuration = cfg
        openButton.addAction(UIAction { [weak self] _ in
            self?.submit()
        }, for: .touchUpInside)
        view.addSubview(openButton)
        NSLayoutConstraint.activate([
            openButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            openButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            openButton.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12),
            openButton.heightAnchor.constraint(equalToConstant: 52)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textField.becomeFirstResponder()
    }

    @objc private func onClose() {
        dismiss(animated: true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit()
        return true
    }

    private func setBusy(_ value: Bool) {
        busy = value
        openButton.isEnabled = !value
        var cfg = openButton.configuration
        cfg?.showsActivityIndicator = value
        openButton.configuration = cfg
        textField.isEnabled = !value
    }

    private func showError(_ message: String) {
        errorLabel.text = message
        errorLabel.isHidden = false
    }

    private func submit() {
        guard !busy else { return }
        view.endEditing(true)
        let raw = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else {
            showError("Collez d'abord le lien d'une vidéo.")
            return
        }
        errorLabel.isHidden = true
        setBusy(true)
        Task { [weak self] in
            do {
                let video = try await VideoLinkResolver.resolve(raw)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.setBusy(false)
                    ThemeManager.shared.haptic(.medium)
                    self.onOpen?(video)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.setBusy(false)
                    self.showError(error.localizedDescription)
                }
            }
        }
    }
}

extension SearchViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip) else { continue }
            if showsVideos {
                if let video = videos.first(where: { $0.globalID == id || $0.videoID == id }),
                   let url = VideoCell.rankedThumbnailURLs(for: video).first {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            } else {
                if let profile = profiles.first(where: { $0.globalID == id || $0.id == id }),
                   let raw = profile.avatarURL,
                   let url = URL(string: raw) {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            }
        }
    }
}
