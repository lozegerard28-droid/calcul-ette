//
//  ProfileDetailViewController_V38.swift
//  calcul'ette
//
//  V38: Complete Native Profile Page — fixes the 1-video profile truncation bug and upgrades
//  profile sheets into a full scrollable creator/channel page:
//    - Full video filmography via tag-balanced HTML section extraction (36–41 videos/page + infinite pagination).
//    - Wide 16:5 cover banner, overlapping avatar, verified & trophy badges, 4-metric stats card
//      (Rang, Abonnés, Vues, Vidéos), optional expandable bio, and live subscribe/unsubscribe button.
//    - Interactive sort filter pills (Récentes, Plus vues, Mieux notées, Plus longues) adapted per profile type.
//

import UIKit

// MARK: - Scrollable Rich Profile Header

private final class ProfileHeroHeaderReusableView: UICollectionReusableView {
    static let reuseID = "ProfileHeroHeaderReusableView_V38"

    struct ViewModel {
        let profile: ProfileResult
        let kind: ProfileKind
        let richMeta: HtmlParserService.RichProfileHeaderMetadata?
        let isSubscribed: Bool?
        let canSubscribe: Bool
        let isSubscribeLoading: Bool
        let availableSorts: [ModernAPIService.ProfileVideoSort]
        let selectedSort: ModernAPIService.ProfileVideoSort
        let loadedVideoCount: Int
        let isLoadingInitial: Bool
        let isBioExpanded: Bool
    }

    var onSubscribeTap: (() -> Void)?
    var onSortSelected: ((ModernAPIService.ProfileVideoSort) -> Void)?
    var onToggleBio: (() -> Void)?

    private let bannerContainer = UIView()
    private let bannerGradient = CAGradientLayer()
    private let bannerImageView = UIImageView()
    private let bannerScrim = CAGradientLayer()

    private let avatarContainer = UIView()
    private let avatarImageView = UIImageView()

    private let kindBadgeLabel = UILabel()
    private let awardBadgeLabel = UILabel()
    private let subscribeButton = UIButton(type: .system)

    private let nameLabel = UILabel()
    private let verifiedIconView = UIImageView()
    /// V5.0.0 : plateforme d'origine du profil (badge + nom).
    private let platformBadge = PlatformBadgeView(platform: .pornhub, size: 22)
    private let platformNameLabel = UILabel()

    private let statsCard = UIView()
    private let statsStack = UIStackView()

    private let bioLabel = UILabel()
    private let sortsScrollView = UIScrollView()
    private let sortsStack = UIStackView()
    private let sectionTitleLabel = UILabel()
    private let countBadgeLabel = UILabel()

    private var lastCoverURL: String?
    private var lastAvatarURL: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bannerGradient.frame = bannerContainer.bounds
        bannerScrim.frame = bannerContainer.bounds
    }

    private func setupViews() {
        backgroundColor = .clear
        let accent = ThemeManager.shared.accentColor

        // 1. Cover Banner
        bannerContainer.translatesAutoresizingMaskIntoConstraints = false
        bannerContainer.clipsToBounds = true
        bannerContainer.backgroundColor = .secondarySystemGroupedBackground
        addSubview(bannerContainer)

        bannerGradient.colors = [
            accent.withAlphaComponent(0.48).cgColor,
            UIColor.black.withAlphaComponent(0.85).cgColor
        ]
        bannerGradient.startPoint = CGPoint(x: 0, y: 0)
        bannerGradient.endPoint = CGPoint(x: 1, y: 1)
        bannerContainer.layer.addSublayer(bannerGradient)

        bannerImageView.translatesAutoresizingMaskIntoConstraints = false
        bannerImageView.contentMode = .scaleAspectFill
        bannerImageView.clipsToBounds = true
        bannerContainer.addSubview(bannerImageView)

        bannerScrim.colors = [
            UIColor.black.withAlphaComponent(0.18).cgColor,
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.58).cgColor
        ]
        bannerScrim.locations = [0.0, 0.45, 1.0]
        bannerContainer.layer.addSublayer(bannerScrim)

        // 2. Overlapping Avatar
        avatarContainer.translatesAutoresizingMaskIntoConstraints = false
        avatarContainer.backgroundColor = .systemGroupedBackground
        avatarContainer.layer.cornerRadius = 40
        avatarContainer.clipsToBounds = true
        addSubview(avatarContainer)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.backgroundColor = .secondarySystemGroupedBackground
        avatarImageView.layer.cornerRadius = 36
        avatarImageView.layer.borderWidth = 2
        avatarImageView.layer.borderColor = accent.withAlphaComponent(0.65).cgColor
        avatarContainer.addSubview(avatarImageView)

        // 3. Badges + Subscribe Row
        kindBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        kindBadgeLabel.font = .systemFont(ofSize: 11, weight: .bold)
        kindBadgeLabel.textColor = accent
        kindBadgeLabel.backgroundColor = accent.withAlphaComponent(0.14)
        kindBadgeLabel.layer.cornerRadius = 8
        kindBadgeLabel.clipsToBounds = true
        kindBadgeLabel.textAlignment = .center

        awardBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        awardBadgeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        awardBadgeLabel.textColor = .systemOrange
        awardBadgeLabel.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.14)
        awardBadgeLabel.layer.cornerRadius = 8
        awardBadgeLabel.clipsToBounds = true
        awardBadgeLabel.textAlignment = .center
        awardBadgeLabel.text = "  🏆 Primé  "
        awardBadgeLabel.isHidden = true

        platformNameLabel.translatesAutoresizingMaskIntoConstraints = false
        platformNameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        platformNameLabel.textColor = .secondaryLabel
        platformNameLabel.numberOfLines = 1
        platformNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let badgesStack = UIStackView(arrangedSubviews: [platformBadge, platformNameLabel, kindBadgeLabel, awardBadgeLabel])
        badgesStack.translatesAutoresizingMaskIntoConstraints = false
        badgesStack.axis = .horizontal
        badgesStack.spacing = 6
        badgesStack.alignment = .center

        var subCfg = UIButton.Configuration.filled()
        subCfg.title = "S'abonner"
        subCfg.image = UIImage(systemName: "bell.badge")
        subCfg.imagePadding = 6
        subCfg.buttonSize = .medium
        subCfg.cornerStyle = .capsule
        subCfg.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
        subCfg.baseForegroundColor = ThemeManager.shared.accentForegroundColor
        subscribeButton.configuration = subCfg
        subscribeButton.translatesAutoresizingMaskIntoConstraints = false
        subscribeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        subscribeButton.addTarget(self, action: #selector(handleSubscribe), for: .touchUpInside)

        // 4. Name + Verified Seal
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 22, weight: .bold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 2
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        verifiedIconView.translatesAutoresizingMaskIntoConstraints = false
        verifiedIconView.image = UIImage(systemName: "checkmark.seal.fill")
        verifiedIconView.tintColor = accent
        verifiedIconView.contentMode = .scaleAspectFit
        verifiedIconView.isHidden = true
        NSLayoutConstraint.activate([
            verifiedIconView.widthAnchor.constraint(equalToConstant: 20),
            verifiedIconView.heightAnchor.constraint(equalToConstant: 20)
        ])

        let titleRow = UIStackView(arrangedSubviews: [nameLabel, verifiedIconView, UIView()])
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        titleRow.axis = .horizontal
        titleRow.spacing = 6
        titleRow.alignment = .center

        // 5. Stats Card
        statsCard.translatesAutoresizingMaskIntoConstraints = false
        statsCard.backgroundColor = .secondarySystemGroupedBackground
        statsCard.layer.cornerRadius = 14
        statsCard.layer.cornerCurve = .continuous

        statsStack.translatesAutoresizingMaskIntoConstraints = false
        statsStack.axis = .horizontal
        statsStack.distribution = .fillEqually
        statsStack.alignment = .center
        statsStack.spacing = 4
        statsCard.addSubview(statsStack)
        NSLayoutConstraint.activate([
            statsStack.topAnchor.constraint(equalTo: statsCard.topAnchor, constant: 10),
            statsStack.bottomAnchor.constraint(equalTo: statsCard.bottomAnchor, constant: -10),
            statsStack.leadingAnchor.constraint(equalTo: statsCard.leadingAnchor, constant: 8),
            statsStack.trailingAnchor.constraint(equalTo: statsCard.trailingAnchor, constant: -8)
        ])

        // 6. Optional Bio
        bioLabel.translatesAutoresizingMaskIntoConstraints = false
        bioLabel.font = .preferredFont(forTextStyle: .footnote)
        bioLabel.textColor = .secondaryLabel
        bioLabel.numberOfLines = 2
        bioLabel.isUserInteractionEnabled = true
        bioLabel.isHidden = true
        let bioTap = UITapGestureRecognizer(target: self, action: #selector(handleBioTap))
        bioLabel.addGestureRecognizer(bioTap)

        // 7. Sort Filter Pills + Video Count Header
        sectionTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        sectionTitleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        sectionTitleLabel.textColor = .label
        sectionTitleLabel.text = "Vidéos du profil"

        countBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        countBadgeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        countBadgeLabel.textColor = .secondaryLabel

        let sectionHeaderRow = UIStackView(arrangedSubviews: [sectionTitleLabel, UIView(), countBadgeLabel])
        sectionHeaderRow.translatesAutoresizingMaskIntoConstraints = false
        sectionHeaderRow.axis = .horizontal
        sectionHeaderRow.alignment = .center

        sortsScrollView.translatesAutoresizingMaskIntoConstraints = false
        sortsScrollView.showsHorizontalScrollIndicator = false
        sortsStack.translatesAutoresizingMaskIntoConstraints = false
        sortsStack.axis = .horizontal
        sortsStack.spacing = 8
        sortsStack.alignment = .center
        sortsScrollView.addSubview(sortsStack)

        NSLayoutConstraint.activate([
            sortsStack.topAnchor.constraint(equalTo: sortsScrollView.contentLayoutGuide.topAnchor),
            sortsStack.bottomAnchor.constraint(equalTo: sortsScrollView.contentLayoutGuide.bottomAnchor),
            sortsStack.leadingAnchor.constraint(equalTo: sortsScrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            sortsStack.trailingAnchor.constraint(equalTo: sortsScrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            sortsScrollView.heightAnchor.constraint(equalTo: sortsStack.heightAnchor)
        ])

        let bodyStack = UIStackView(arrangedSubviews: [
            titleRow,
            statsCard,
            bioLabel,
            sectionHeaderRow
        ])
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.axis = .vertical
        bodyStack.spacing = 12
        addSubview(badgesStack)
        addSubview(subscribeButton)
        addSubview(bodyStack)
        addSubview(sortsScrollView)

        NSLayoutConstraint.activate([
            bannerContainer.topAnchor.constraint(equalTo: topAnchor),
            bannerContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            bannerContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            bannerContainer.heightAnchor.constraint(equalToConstant: 132),

            bannerImageView.topAnchor.constraint(equalTo: bannerContainer.topAnchor),
            bannerImageView.bottomAnchor.constraint(equalTo: bannerContainer.bottomAnchor),
            bannerImageView.leadingAnchor.constraint(equalTo: bannerContainer.leadingAnchor),
            bannerImageView.trailingAnchor.constraint(equalTo: bannerContainer.trailingAnchor),

            avatarContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            avatarContainer.centerYAnchor.constraint(equalTo: bannerContainer.bottomAnchor, constant: 4),
            avatarContainer.widthAnchor.constraint(equalToConstant: 80),
            avatarContainer.heightAnchor.constraint(equalToConstant: 80),

            avatarImageView.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            avatarImageView.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),
            avatarImageView.widthAnchor.constraint(equalToConstant: 72),
            avatarImageView.heightAnchor.constraint(equalToConstant: 72),

            kindBadgeLabel.heightAnchor.constraint(equalToConstant: 24),
            awardBadgeLabel.heightAnchor.constraint(equalToConstant: 24),

            badgesStack.leadingAnchor.constraint(equalTo: avatarContainer.trailingAnchor, constant: 12),
            badgesStack.centerYAnchor.constraint(equalTo: subscribeButton.centerYAnchor),
            badgesStack.trailingAnchor.constraint(lessThanOrEqualTo: subscribeButton.leadingAnchor, constant: -8),

            subscribeButton.topAnchor.constraint(equalTo: bannerContainer.bottomAnchor, constant: 8),
            subscribeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            bodyStack.topAnchor.constraint(equalTo: avatarContainer.bottomAnchor, constant: 10),
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            sortsScrollView.topAnchor.constraint(equalTo: bodyStack.bottomAnchor, constant: 10),
            sortsScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            sortsScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            sortsScrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])
    }

    func configure(with vm: ViewModel) {
        let accent = ThemeManager.shared.accentColor
        // V4.6.22 : cartes violettes bordées en incognito.
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        bannerContainer.backgroundColor = theme.cardColor
        statsCard.backgroundColor = theme.cardColor
        statsCard.layer.borderWidth = incognito ? 1 : 0
        statsCard.layer.borderColor = theme.accentColor.withAlphaComponent(0.32).cgColor
        avatarContainer.backgroundColor = theme.backgroundColor
        avatarImageView.backgroundColor = theme.cardColor
        bannerGradient.colors = [
            accent.withAlphaComponent(0.48).cgColor,
            UIColor.black.withAlphaComponent(0.85).cgColor
        ]
        avatarImageView.layer.borderColor = accent.withAlphaComponent(0.65).cgColor

        let resolvedName = vm.richMeta?.displayName ?? vm.profile.name
        nameLabel.text = resolvedName
        let showPlatform = AppSettings.shared.multiSiteEnabled || vm.profile.platform != .pornhub
        platformBadge.isHidden = !showPlatform
        platformNameLabel.isHidden = !showPlatform
        platformBadge.configure(platform: vm.profile.platform)
        platformNameLabel.text = vm.profile.platform.displayName
        verifiedIconView.tintColor = accent
        verifiedIconView.isHidden = !(vm.richMeta?.isVerified ?? false)
        awardBadgeLabel.isHidden = !(vm.richMeta?.hasAward ?? false)

        let kindText: String = {
            if vm.profile.platform != .pornhub { return "  Compte  " }
            if vm.profile.path.lowercased().contains("/users/") { return "  Membre  " }
            return "  \(vm.kind.label)  "
        }()
        kindBadgeLabel.text = kindText
        kindBadgeLabel.textColor = accent
        kindBadgeLabel.backgroundColor = accent.withAlphaComponent(0.14)

        // Cover Banner Image
        if let coverStr = vm.richMeta?.coverURL, !coverStr.isEmpty, let coverURL = URL(string: coverStr) {
            if lastCoverURL != coverStr {
                lastCoverURL = coverStr
                bannerImageView.setImage(with: coverURL, placeholder: nil)
            }
            bannerImageView.isHidden = false
        } else {
            lastCoverURL = nil
            bannerImageView.image = nil
            bannerImageView.isHidden = true
        }

        // Avatar Image
        let avatarCandidate = vm.richMeta?.avatarURL ?? vm.profile.avatarURL
        let placeholder = UIImage(systemName: vm.kind == .channels ? "tv.circle.fill" : "person.crop.circle.fill")?
            .withTintColor(accent.withAlphaComponent(0.85), renderingMode: .alwaysOriginal)
        if let avStr = avatarCandidate, !avStr.isEmpty, let avURL = URL(string: avStr) {
            if lastAvatarURL != avStr {
                lastAvatarURL = avStr
                avatarImageView.contentMode = .scaleAspectFill
                avatarImageView.setImage(with: avURL, placeholder: placeholder)
            }
        } else {
            lastAvatarURL = nil
            avatarImageView.contentMode = .center
            avatarImageView.image = placeholder
        }

        // V5.3.0 : l'abonnement natif n'existe que pour Pornhub ; on masque le bouton
        // pour les sites partenaires (le profil reste consultable).
        subscribeButton.isHidden = vm.profile.platform != .pornhub

        // Subscribe Button
        var subCfg = subscribeButton.configuration ?? .filled()
        subCfg.showsActivityIndicator = vm.isSubscribeLoading
        if !vm.canSubscribe {
            subCfg.title = "Privé"
            subCfg.image = UIImage(systemName: "lock.fill")
            subCfg.baseBackgroundColor = .tertiarySystemFill
            subCfg.baseForegroundColor = .secondaryLabel
            subscribeButton.isEnabled = false
        } else if vm.isSubscribed == true {
            subCfg.title = "Abonné ✓"
            subCfg.image = UIImage(systemName: "bell.fill")
            subCfg.baseBackgroundColor = .tertiarySystemFill
            subCfg.baseForegroundColor = accent
            subscribeButton.isEnabled = !vm.isSubscribeLoading
        } else {
            subCfg.title = "S'abonner"
            subCfg.image = UIImage(systemName: "bell.badge")
            subCfg.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
            subCfg.baseForegroundColor = ThemeManager.shared.accentForegroundColor
            subscribeButton.isEnabled = !vm.isSubscribeLoading
        }
        subscribeButton.configuration = subCfg

        // V4.6.18 : abonnements grisés pendant l'incognito si activé dans les Réglages.
        if IncognitoManager.shared.isFeatureDisabled(.subscriptions) {
            subscribeButton.isEnabled = false
            subscribeButton.alpha = 0.45
        } else if vm.canSubscribe {
            subscribeButton.alpha = 1.0
        }

        // 4-Metric Stats Card
        statsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var metrics: [(String, String)] = []
        if let rank = vm.richMeta?.rankText, !rank.isEmpty {
            metrics.append((rank, "Rang"))
        }
        let subsVal = vm.richMeta?.subscribersText ?? cleanStatToken(vm.profile.viewsText, stripWords: ["abonnés", "subscribers", "abonné"])
        if let s = subsVal, !s.isEmpty {
            metrics.append((s, "Abonnés"))
        }
        if let views = vm.richMeta?.viewsText, !views.isEmpty {
            metrics.append((views, "Vues"))
        }
        let vidsVal = vm.richMeta?.videosCountText
            ?? cleanStatToken(vm.profile.videoCountText, stripWords: ["vidéos", "videos", "vidéo", "video"])
            ?? (vm.loadedVideoCount > 0 ? "\(vm.loadedVideoCount)+" : nil)
        if let v = vidsVal, !v.isEmpty {
            metrics.append((v, "Vidéos"))
        }

        statsCard.isHidden = metrics.isEmpty
        for (value, label) in metrics {
            let vLabel = UILabel()
            vLabel.font = .systemFont(ofSize: 15, weight: .bold)
            vLabel.textColor = .label
            vLabel.textAlignment = .center
            vLabel.text = value

            let kLabel = UILabel()
            kLabel.font = .systemFont(ofSize: 11, weight: .medium)
            kLabel.textColor = .secondaryLabel
            kLabel.textAlignment = .center
            kLabel.text = label

            let col = UIStackView(arrangedSubviews: [vLabel, kLabel])
            col.axis = .vertical
            col.spacing = 2
            col.alignment = .center
            statsStack.addArrangedSubview(col)
        }

        // Bio
        if let bio = vm.richMeta?.bioText, !bio.isEmpty {
            bioLabel.isHidden = false
            bioLabel.numberOfLines = vm.isBioExpanded ? 0 : 2
            bioLabel.text = bio
        } else {
            bioLabel.isHidden = true
            bioLabel.text = nil
        }

        // Loaded count
        if vm.isLoadingInitial && vm.loadedVideoCount == 0 {
            countBadgeLabel.text = "Chargement…"
        } else if vm.loadedVideoCount > 0 {
            countBadgeLabel.text = "\(vm.loadedVideoCount) affichées"
        } else {
            countBadgeLabel.text = nil
        }

        // Sort Pills
        sortsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        sortsScrollView.isHidden = vm.availableSorts.count <= 1
        for sort in vm.availableSorts {
            let isSelected = (sort == vm.selectedSort)
            var pillCfg = isSelected ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
            pillCfg.title = sort.title
            pillCfg.image = UIImage(systemName: sort.iconName)
            pillCfg.imagePadding = 5
            pillCfg.buttonSize = .small
            pillCfg.cornerStyle = .capsule
            if isSelected {
                pillCfg.baseBackgroundColor = accent
                pillCfg.baseForegroundColor = .white
            } else {
                pillCfg.baseBackgroundColor = .secondarySystemFill
                pillCfg.baseForegroundColor = .label
            }
            let btn = UIButton(configuration: pillCfg, primaryAction: UIAction { [weak self] _ in
                self?.onSortSelected?(sort)
            })
            sortsStack.addArrangedSubview(btn)
        }
    }

    private func cleanStatToken(_ raw: String?, stripWords: [String]) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        for w in stripWords {
            s = s.replacingOccurrences(of: w, with: "", options: [.caseInsensitive])
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    @objc private func handleSubscribe() {
        onSubscribeTap?()
    }

    @objc private func handleBioTap() {
        onToggleBio?()
    }
}

// MARK: - ProfileDetailViewController (V38)

final class ProfileDetailViewController: UIViewController {
    var profile: ProfileResult!
    var kind: ProfileKind = .pornstars
    /// Optional explicit subscription state passed by caller (e.g. `true` from `Abonnements` or `VideoDetail`).
    var initialSubscribedState: Bool?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    private let closeButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    // V4.6.25 : squelette de pagination à la place de la roue d'attente.
    private let bottomSkeleton = SkeletonFooterView()
    // V4.6.26 : bouton « Voir en incognito » / « Voir avec historique » (bascule fiable).
    private let modeSwitchBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let modeSwitchButton = UIButton(type: .system)

    private var videos: [Video] = []
    private var richHeaderMeta: HtmlParserService.RichProfileHeaderMetadata?
    private var selectedSort: ModernAPIService.ProfileVideoSort = .recent
    private var page = 1
    private var loading = false
    private var lastPage = false
    private var loadGeneration = 0

    private var isSubscribed: Bool?
    private var canSubscribe = true
    private var isSubscribeLoading = false
    private var isBioExpanded = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor

        if AccountSession.shared.isLoggedIn, profile.platform == .pornhub {
            isSubscribed = initialSubscribedState ?? AccountSession.shared.knownSubscriptionState(for: profile)
        }
        if profile.platform != .pornhub {
            canSubscribe = false
        }

        setupCollectionView()
        setupFloatingCloseButton()
        setupModeSwitchButton()
        setupStatusLabel()
        applySnapshot(reconfigureHeader: true)

        loadLiveProfileState()
        loadPage(reset: true)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onSubscriptionsUpdatedExternally),
            name: .didUpdateAccountSubscriptions,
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
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// V4.6.19 : fond distinct + header reconfiguré quand l'incognito change.
    @objc private func onIncognitoChanged() {
        view.backgroundColor = ThemeManager.shared.backgroundColor
        refreshControl.tintColor = ThemeManager.shared.accentColor
        applyModeSwitchStyle()
        collectionView.reloadData()
        applySnapshot(reconfigureHeader: true)
    }

    // MARK: - V4.6.26 : bascule « Voir en incognito » / « Voir avec historique »

    private func setupModeSwitchButton() {
        modeSwitchBar.translatesAutoresizingMaskIntoConstraints = false
        modeSwitchBar.layer.cornerRadius = 24
        modeSwitchBar.layer.cornerCurve = .continuous
        modeSwitchBar.clipsToBounds = true
        view.addSubview(modeSwitchBar)

        modeSwitchButton.translatesAutoresizingMaskIntoConstraints = false
        modeSwitchButton.titleLabel?.numberOfLines = 0
        modeSwitchButton.titleLabel?.textAlignment = .center
        modeSwitchButton.addTarget(self, action: #selector(onModeSwitchTap), for: .touchUpInside)
        modeSwitchBar.contentView.addSubview(modeSwitchButton)

        NSLayoutConstraint.activate([
            modeSwitchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            modeSwitchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            modeSwitchBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),

            modeSwitchButton.topAnchor.constraint(equalTo: modeSwitchBar.contentView.topAnchor, constant: 6),
            modeSwitchButton.bottomAnchor.constraint(equalTo: modeSwitchBar.contentView.bottomAnchor, constant: -6),
            modeSwitchButton.leadingAnchor.constraint(equalTo: modeSwitchBar.contentView.leadingAnchor, constant: 6),
            modeSwitchButton.trailingAnchor.constraint(equalTo: modeSwitchBar.contentView.trailingAnchor, constant: -6),
            modeSwitchButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
        ])
        applyModeSwitchStyle()
    }

    private func applyModeSwitchStyle() {
        let incognito = IncognitoManager.shared.isActive
        let title = incognito ? "Voir avec historique" : "Voir en incognito"
        let symbol = incognito ? "clock.arrow.circlepath" : "eye.slash.fill"
        ModeSwitchCoordinator.applyStyle(to: modeSwitchButton, symbolName: symbol, title: title)
    }

    @objc private func onModeSwitchTap() {
        ThemeManager.shared.haptic(.medium)
        let goingIncognito = !IncognitoManager.shared.isActive
        let title = goingIncognito ? "Voir en incognito ?" : "Voir avec historique ?"
        let message = goingIncognito
            ? "Ce profil va s'ouvrir dans une nouvelle session incognito : rien ne sera enregistré. Votre session normale reste intacte."
            : "Ce profil va s'ouvrir en mode normal, avec l'historique de votre compte. La session incognito actuelle sera fermée et purgée."
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: goingIncognito ? "Voir en incognito" : "Voir avec historique",
                                      style: goingIncognito ? .default : .destructive) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.switchMode(goingIncognito: goingIncognito)
            }
        })
        if let pop = alert.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        present(alert, animated: true)
    }

    /// Bascule confirmée : reconstruit la fiche du profil dans le mode d'arrivée
    /// (données publiques uniquement ; session incognito neuve ou mode normal intact).
    private func switchMode(goingIncognito: Bool) {
        guard let profileToOpen = profile else { return }
        let kindToOpen = kind
        let subscribed = initialSubscribedState
        ModeSwitchCoordinator.switchMode(toIncognito: goingIncognito, from: self) {
            let detail = ProfileDetailViewController()
            detail.profile = profileToOpen
            detail.kind = kindToOpen
            detail.initialSubscribedState = subscribed
            return detail
        }
    }

    // MARK: - UI Setup

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { _, env in
            let containerWidth = max(320, env.container.effectiveContentSize.width)
            let columns = containerWidth >= 680 ? 3 : 2
            let cardWidth = floor((containerWidth - 20) / CGFloat(columns)) - 10
            let rowHeight = VideoCell.preferredHeight(forWidth: cardWidth) + 10

            let item = NSCollectionLayoutItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                  heightDimension: .fractionalHeight(1))
            )
            item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5)

            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1),
                                  heightDimension: .absolute(rowHeight)),
                subitems: Array(repeating: item, count: columns)
            )

            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 32, trailing: 10)

            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(310)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            section.boundarySupplementaryItems = [header]
            return section
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.contentInsetAdjustmentBehavior = .never
        // V4.6.26 : place pour la barre du bouton « Voir en incognito » en bas.
        collectionView.contentInset.bottom = 86
        collectionView.verticalScrollIndicatorInsets.bottom = 86
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(
            ProfileHeroHeaderReusableView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: ProfileHeroHeaderReusableView.reuseID
        )

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
            if let v = self?.videos.first(where: { $0.globalID == id }) {
                cell.configure(with: v)
            }
            return cell
        }

        dataSource.supplementaryViewProvider = { [weak self] cv, kindStr, ip in
            let header = cv.dequeueReusableSupplementaryView(
                ofKind: kindStr,
                withReuseIdentifier: ProfileHeroHeaderReusableView.reuseID,
                for: ip
            ) as! ProfileHeroHeaderReusableView
            if let self = self {
                header.configure(with: self.makeHeaderViewModel())
                header.onSubscribeTap = { [weak self] in
                    self?.onSubscribeTap()
                }
                header.onSortSelected = { [weak self] newSort in
                    self?.selectSort(newSort)
                }
                header.onToggleBio = { [weak self] in
                    guard let self = self else { return }
                    self.isBioExpanded.toggle()
                    self.reconfigureVisibleHeader()
                    self.collectionView.collectionViewLayout.invalidateLayout()
                }
            }
            return header
        }
    }

    private func setupFloatingCloseButton() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 18
        blur.clipsToBounds = true
        view.addSubview(blur)

        var closeCfg = UIButton.Configuration.plain()
        closeCfg.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))
        closeCfg.baseForegroundColor = .white
        closeButton.configuration = closeCfg
        closeButton.accessibilityLabel = "Fermer"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addTarget(self, action: #selector(onClose), for: .touchUpInside)
        blur.contentView.addSubview(closeButton)

        view.addSubview(bottomSkeleton)

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            blur.widthAnchor.constraint(equalToConstant: 36),
            blur.heightAnchor.constraint(equalToConstant: 36),

            closeButton.topAnchor.constraint(equalTo: blur.contentView.topAnchor),
            closeButton.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor),
            closeButton.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor),
            closeButton.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor),

            bottomSkeleton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bottomSkeleton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -92)
        ])
    }

    private func setupStatusLabel() {
        view.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.textColor = .secondaryLabel
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 110),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    private func makeHeaderViewModel() -> ProfileHeroHeaderReusableView.ViewModel {
        let sorts = ModernAPIService.ProfileVideoSort.availableSorts(for: kind, path: profile.path)
        return ProfileHeroHeaderReusableView.ViewModel(
            profile: profile,
            kind: kind,
            richMeta: richHeaderMeta,
            isSubscribed: isSubscribed,
            canSubscribe: canSubscribe,
            isSubscribeLoading: isSubscribeLoading,
            availableSorts: sorts,
            selectedSort: sorts.contains(selectedSort) ? selectedSort : .recent,
            loadedVideoCount: videos.count,
            isLoadingInitial: loading && videos.isEmpty,
            isBioExpanded: isBioExpanded
        )
    }

    private func reconfigureVisibleHeader() {
        let vm = makeHeaderViewModel()
        for view in collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            if let header = view as? ProfileHeroHeaderReusableView {
                header.configure(with: vm)
            }
        }
    }

    // MARK: - Live Profile Status & Video Loading

    private func loadLiveProfileState() {
        // V5.3.0 : pour un site partenaire, on lit la page publique du profil
        // (icône, nom, statistiques) et on enrichit l'en-tête.
        if profile.platform != .pornhub {
            let p = profile!
            let provider = PlatformRegistry.shared.provider(for: p.platform)
            Task { [weak self] in
                let info = try? await provider.profileInfo(profile: p)
                await MainActor.run { [weak self] in
                    guard let self = self, let info = info else { return }
                    let newName = (info.name?.isEmpty == false) ? info.name! : p.name
                    let newPath = (info.path?.isEmpty == false) ? info.path! : p.path
                    let newAvatar = info.avatarURL ?? p.avatarURL
                    let newKind = info.kind ?? p.kind
                    let pathChanged = newPath != p.path
                    self.profile = ProfileResult(id: p.id,
                                                 name: newName,
                                                 kind: newKind,
                                                 avatarURL: newAvatar,
                                                 videoCountText: info.videoCountText ?? p.videoCountText,
                                                 viewsText: info.subscribersText ?? info.viewsText ?? p.viewsText,
                                                 path: newPath,
                                                 platform: p.platform)
                    self.kind = newKind
                    self.richHeaderMeta = HtmlParserService.RichProfileHeaderMetadata(
                        displayName: newName,
                        coverURL: info.coverURL,
                        avatarURL: newAvatar,
                        isVerified: false,
                        hasAward: false,
                        rankText: nil,
                        subscribersText: info.subscribersText,
                        viewsText: info.viewsText,
                        videosCountText: info.videoCountText,
                        bioText: info.bioText
                    )
                    self.reconfigureVisibleHeader()
                    if pathChanged, self.videos.isEmpty {
                        self.loadPage(reset: true)
                    }
                }
            }
            return
        }
        let p = profile!
        let k = kind
        Task { [weak self] in
            guard let state = await ModernAPIService.shared.profilePageStatus(for: p, kind: k) else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.canSubscribe = state.canSubscribe
                if AccountSession.shared.isLoggedIn {
                    if let explicit = self.initialSubscribedState {
                        self.isSubscribed = state.isAuthenticatedRead ? state.isSubscribed : explicit
                    } else if let known = AccountSession.shared.knownSubscriptionState(for: self.profile) {
                        self.isSubscribed = state.isAuthenticatedRead ? state.isSubscribed : known
                    } else if state.isAuthenticatedRead {
                        self.isSubscribed = state.isSubscribed
                    }
                    if state.isAuthenticatedRead {
                        AccountSession.shared.recordSubscriptionChange(self.profile, isSubscribed: state.isSubscribed)
                    }
                }

                if (self.profile.avatarURL ?? "").isEmpty, let avatar = state.avatarURL, !avatar.isEmpty {
                    self.profile = ProfileResult(
                        id: self.profile.id,
                        name: self.profile.name,
                        kind: self.profile.kind,
                        avatarURL: avatar,
                        videoCountText: self.profile.videoCountText,
                        viewsText: self.profile.viewsText ?? state.subscribersText,
                        path: self.profile.path
                    )
                }
                self.reconfigureVisibleHeader()
            }
        }
    }

    private func selectSort(_ sort: ModernAPIService.ProfileVideoSort) {
        guard sort != selectedSort else { return }
        ThemeManager.shared.haptic()
        selectedSort = sort
        loadPage(reset: true)
    }

    private func loadPage(reset: Bool) {
        if reset {
            loadGeneration += 1
            page = 1
            videos = []
            lastPage = false
            loading = false
            applySnapshot(reconfigureHeader: true)
        } else {
            guard !loading, !lastPage else { return }
        }

        loading = true
        let reqGen = loadGeneration
        let currentPage = page
        let currentSort = selectedSort
        let p = profile!
        let k = kind

        if videos.isEmpty {
            statusLabel.text = "Chargement du profil complet…"
            statusLabel.isHidden = false
        } else {
            bottomSkeleton.isHidden = false
            bottomSkeleton.setSkeletonAnimating(true)
        }
        reconfigureVisibleHeader()

        Task { [weak self] in
            if p.platform != .pornhub {
                // V5.3.0 : profils des sites partenaires — provider direct (vraie
                // pagination par page, erreur explicite au lieu d'une liste vide).
                do {
                    let res = try await PlatformRegistry.shared.provider(for: p.platform).profileVideos(profile: p, page: currentPage)
                    await MainActor.run { [weak self] in
                        guard let self = self, self.loadGeneration == reqGen else { return }
                        self.loading = false
                        self.refreshControl.endRefreshing()
                        self.bottomSkeleton.isHidden = true
                        self.bottomSkeleton.setSkeletonAnimating(false)
                        let existing = Set(self.videos.map(\.globalID))
                        let unique = res.items.filter { !existing.contains($0.globalID) }
                        self.videos.append(contentsOf: unique)
                        self.lastPage = !res.hasMore || res.items.isEmpty || currentPage >= 100 || (unique.isEmpty && currentPage > 1)
                        self.applySnapshot(reconfigureHeader: true)
                        self.collectionView.collectionViewLayout.invalidateLayout()
                        self.statusLabel.isHidden = !self.videos.isEmpty
                        if self.videos.isEmpty {
                            self.statusLabel.text = "Aucune vidéo publique trouvée pour ce profil."
                            self.statusLabel.isHidden = false
                        }
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        guard let self = self, self.loadGeneration == reqGen else { return }
                        self.loading = false
                        if currentPage > 1 { self.page = currentPage - 1 }
                        self.refreshControl.endRefreshing()
                        self.bottomSkeleton.isHidden = true
                        self.bottomSkeleton.setSkeletonAnimating(false)
                        self.reconfigureVisibleHeader()
                        if self.videos.isEmpty {
                            self.statusLabel.text = "Impossible de charger ce profil.\nTirez vers le bas pour réessayer."
                            self.statusLabel.isHidden = false
                        }
                    }
                }
                return
            }
            do {
                let res = try await ModernAPIService.shared.fetchFullProfilePage(
                    for: p,
                    kind: k,
                    page: currentPage,
                    sort: currentSort
                )
                await MainActor.run { [weak self] in
                    guard let self = self, self.loadGeneration == reqGen else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    self.bottomSkeleton.isHidden = true
                    self.bottomSkeleton.setSkeletonAnimating(false)

                    if currentPage == 1 {
                        var updatedName = self.profile.name
                        var updatedAvatar = self.profile.avatarURL
                        var updatedPath = self.profile.path
                        var updatedKind = res.resolvedKind

                        if let meta = res.header {
                            self.richHeaderMeta = meta
                            if let dn = meta.displayName, !dn.isEmpty {
                                updatedName = dn
                            }
                            if let av = meta.avatarURL, !av.isEmpty {
                                updatedAvatar = av
                            }
                        }
                        if let resolvedBase = res.resolvedBaseURL, !resolvedBase.isEmpty {
                            updatedPath = resolvedBase
                        }
                        self.kind = updatedKind
                        self.profile = AccountSession.normalizedSubscription(ProfileResult(
                            id: self.profile.id,
                            name: updatedName,
                            kind: updatedKind,
                            avatarURL: updatedAvatar,
                            videoCountText: res.header?.videosCountText ?? self.profile.videoCountText,
                            viewsText: res.header?.subscribersText ?? self.profile.viewsText,
                            path: updatedPath
                        ))
                    }

                    let existing = Set(self.videos.map(\.videoID))
                    let unique = res.videos.filter { !existing.contains($0.videoID) }
                    self.videos.append(contentsOf: unique)
                    // V4.6.19 : scroll infini jusqu'à une page vide (ou sans nouveau résultat).
                    self.lastPage = res.videos.isEmpty || unique.isEmpty || currentPage >= 100

                    self.applySnapshot(reconfigureHeader: true)
                    self.collectionView.collectionViewLayout.invalidateLayout()
                    self.statusLabel.isHidden = !self.videos.isEmpty
                    if self.videos.isEmpty {
                        self.statusLabel.text = "Aucune vidéo trouvée pour ce profil."
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self, self.loadGeneration == reqGen else { return }
                    self.loading = false
                    // V4.6.19 : en cas d'échec, on revient à la page précédente pour
                    // pouvoir réessayer sans sauter de résultats.
                    if currentPage > 1 { self.page = currentPage - 1 }
                    self.refreshControl.endRefreshing()
                    self.bottomSkeleton.isHidden = true
                    self.bottomSkeleton.setSkeletonAnimating(false)
                    self.reconfigureVisibleHeader()
                    if self.videos.isEmpty {
                        self.statusLabel.text = "Impossible de charger ce profil.\nTirez vers le bas pour réessayer."
                        self.statusLabel.isHidden = false
                    }
                }
            }
        }
    }

    private func applySnapshot(reconfigureHeader: Bool = false) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        var seen = Set<String>()
        let ids = videos.map(\.globalID).filter { seen.insert($0).inserted }
        snapshot.appendItems(ids, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: true)
        if reconfigureHeader {
            reconfigureVisibleHeader()
        }
    }

    // MARK: - Actions & Observers

    @objc private func onRefresh() {
        loadLiveProfileState()
        loadPage(reset: true)
    }

    @objc private func onClose() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    @objc private func onSubscriptionsUpdatedExternally() {
        guard AccountSession.shared.isLoggedIn,
              let known = AccountSession.shared.knownSubscriptionState(for: profile) else { return }
        if isSubscribed != known {
            isSubscribed = known
            initialSubscribedState = known
            reconfigureVisibleHeader()
        }
    }

    @objc private func onAccentChanged() {
        let accent = ThemeManager.shared.accentColor
        view.backgroundColor = ThemeManager.shared.backgroundColor
        refreshControl.tintColor = accent
        applyModeSwitchStyle()
        reconfigureVisibleHeader()
        collectionView.reloadData()
    }

    private func onSubscribeTap() {
        ThemeManager.shared.haptic()
        // V5.0.0 : abonnement distant Pornhub uniquement.
        guard profile.platform == .pornhub else { return }
        guard AccountSession.shared.isLoggedIn else {
            let alert = UIAlertController(
                title: "Connexion requise",
                message: "Connectez-vous à votre compte dans l'onglet Compte pour vous abonner à \(profile.name).",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
            alert.addAction(UIAlertAction(title: "Se connecter", style: .default) { [weak self] _ in
                guard let self = self else { return }
                let login = LoginViewController()
                login.delegate = self
                self.present(login, animated: true)
            })
            present(alert, animated: true)
            return
        }

        isSubscribeLoading = true
        reconfigureVisibleHeader()

        let p = profile!
        let k = kind
        let currentState = isSubscribed

        Task { [weak self] in
            let res = await ModernAPIService.shared.toggleSubscription(
                profile: p,
                kind: k,
                currentlySubscribed: currentState
            )
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isSubscribeLoading = false
                if res.ok {
                    ThemeManager.shared.haptic(.medium)
                    self.isSubscribed = res.isSubscribed
                    self.initialSubscribedState = res.isSubscribed
                }
                self.reconfigureVisibleHeader()
                self.showToast(res.message)
            }
        }
    }

    private func showToast(_ msg: String) {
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
}

extension ProfileDetailViewController: LoginViewControllerDelegate {
    func loginDidSucceed() {
        dismiss(animated: true) { [weak self] in
            self?.loadLiveProfileState()
        }
    }

    func loginDidCancel() {
        dismiss(animated: true)
    }
}

extension ProfileDetailViewController: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        guard let id = dataSource.itemIdentifier(for: ip),
              let v = videos.first(where: { $0.globalID == id }) else { return }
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

    func collectionView(_ cv: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard !loading, !lastPage, !videos.isEmpty, page < 100 else { return }
        if indexPath.item >= max(0, videos.count - 6) {
            page += 1
            loadPage(reset: false)
        }
    }

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip),
                  let v = videos.first(where: { $0.globalID == id }),
                  let url = VideoCell.rankedThumbnailURLs(for: v).first else { continue }
            NativeImageLoader.shared.prefetch(with: url)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, !loading, !lastPage, !videos.isEmpty, page < 100 else { return }
        guard scrollView.contentSize.height > scrollView.bounds.height else { return }
        if scrollView.contentOffset.y > scrollView.contentSize.height - scrollView.bounds.height - 340 {
            page += 1
            loadPage(reset: false)
        }
    }
}
