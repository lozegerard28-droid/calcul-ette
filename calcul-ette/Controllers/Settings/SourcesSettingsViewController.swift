//
//  SourcesSettingsViewController.swift
//  calcul'ette
//
//  V5.0.0 : sous-menu « Sites partenaires » des Réglages. On y active l'option
//  « Autres sites », on coche les sites à inclure dans le mix (Accueil, Suggestions,
//  Recherche) et on gère LA CONNEXION de chaque site, uniquement ici : connexion
//  native et connexion par navigateur, état de connexion, déconnexion.
//

import UIKit

final class SourcesSettingsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    private enum Row {
        case masterToggle
        case platformToggle(PlatformID)
        case status(PlatformID)
        case action(title: String, symbol: String, destructive: Bool, handler: () -> Void)
    }

    private struct SectionModel {
        let header: String?
        let footer: String?
        let rows: [Row]
    }

    private var sections: [SectionModel] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Sites partenaires"
        view.backgroundColor = ThemeManager.shared.backgroundColor

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 54
        tableView.register(SourceToggleCell.self, forCellReuseIdentifier: SourceToggleCell.reuseID)
        tableView.register(SourceStatusCell.self, forCellReuseIdentifier: SourceStatusCell.reuseID)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "actionCell")
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reload), name: .didUpdateAccountSession, object: nil)
        center.addObserver(self, selector: #selector(reload), name: .platformSettingsDidChange, object: nil)
        center.addObserver(self, selector: #selector(reload), name: .didUpdateAppSettings, object: nil)
        center.addObserver(self, selector: #selector(reload), name: IncognitoManager.didChange, object: nil)

        rebuildSections()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func reload() {
        rebuildSections()
        tableView.reloadData()
    }

    // MARK: - Construction des sections

    private func rebuildSections() {
        let settings = AppSettings.shared
        let multiOn = settings.multiSiteEnabled

        // 1. Interrupteur général
        // V5.3.0 : type String explicite (Xcode 26.3 voit deux surcharges ambiguës).
        let masterFooter: String = Localizer.shared.translate("Pornhub reste le site principal et toujours actif. Activez d'autres sites pour mélanger équitablement leurs vidéos avec celles de Pornhub dans l'accueil, les suggestions et la recherche.")
        let master = SectionModel(
            header: nil,
            footer: masterFooter,
            rows: [.masterToggle]
        )

        // 2. Sites affichés dans les flux (V5.4.0 : un interrupteur devant chaque site)
        var siteRows: [Row] = []
        for platform in PlatformRegistry.shared.allPlatforms {
            siteRows.append(.platformToggle(platform))
        }
        let sitesFooter: String = Localizer.shared.translate("Chaque site affiché alimente l'accueil, les suggestions et la recherche. Pornhub alimente aussi les shorties, seul site qui en propose.")
        let sitesSection = SectionModel(header: "Sites inclus", footer: sitesFooter, rows: siteRows)

        // 3. Connexions (uniquement les sites actifs : Pornhub + sites cochés)
        var built: [SectionModel] = [master, sitesSection]
        let active = PlatformRegistry.shared.enabledPlatforms
        for (index, platform) in active.enumerated() {
            var rows: [Row] = [.status(platform)]
            rows.append(.action(title: "Connexion native", symbol: "person.crop.circle.badge.checkmark", destructive: false) { [weak self] in
                self?.openNativeLogin(platform)
            })
            rows.append(.action(title: "Connexion par navigateur", symbol: "safari.fill", destructive: false) { [weak self] in
                self?.openBrowserLogin(platform)
            })
            if isConnected(platform) {
                rows.append(.action(title: "Se déconnecter", symbol: "rectangle.portrait.and.arrow.right", destructive: true) { [weak self] in
                    self?.confirmLogout(platform)
                })
            }
            let footerText: String = Localizer.shared.translate("La connexion se fait uniquement dans les Réglages. Pornhub propose la connexion native et la connexion par navigateur ; les autres sites se connectent par navigateur.")
            let footer: String? = index == 0 ? footerText : nil
            built.append(SectionModel(header: platform.displayName, footer: footer, rows: rows))
        }
        // L'option « Autres sites » est désactivée : rappeler que les sites cochés ne
        // participent pas au mix tant qu'elle reste coupée.
        _ = multiOn
        sections = built
    }

    private func isConnected(_ platform: PlatformID) -> Bool {
        if platform == .pornhub { return AccountSession.shared.isLoggedIn }
        return PlatformSessionStore.shared.isConnected(platform)
    }

    private func statusText(for platform: PlatformID) -> String {
        if platform == .pornhub {
            let session = AccountSession.shared
            if session.isTemporarilyRestricted {
                return String(format: "Temporairement limité (%@ min)", "\(max(1, session.restrictionRemainingMinutes))")
            }
            guard session.isLoggedIn else { return "Non connecté" }
            let name = session.accountUsername
            if !name.isEmpty && !name.contains("@") {
                return String(format: "Connecté · %@", name)
            }
            return "Connecté"
        }
        guard PlatformSessionStore.shared.isConnected(platform) else { return "Non connecté" }
        if let name = PlatformSessionStore.shared.username(for: platform), !name.isEmpty {
            return String(format: "Connecté · %@", name)
        }
        return "Connecté"
    }

    // MARK: - UITableView

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].header
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].footer
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .masterToggle:
            let cell = tableView.dequeueReusableCell(withIdentifier: SourceToggleCell.reuseID, for: indexPath) as! SourceToggleCell
            cell.configure(platform: nil,
                           title: "Autres sites",
                           subtitle: nil,
                           isOn: AppSettings.shared.multiSiteEnabled,
                           isEnabled: true) { [weak self] on in
                AppSettings.shared.multiSiteEnabled = on
                ThemeManager.shared.haptic()
                self?.reload()
            }
            return cell

        case .platformToggle(let platform):
            let cell = tableView.dequeueReusableCell(withIdentifier: SourceToggleCell.reuseID, for: indexPath) as! SourceToggleCell
            let multiOn = AppSettings.shared.multiSiteEnabled
            let isPrimary = platform.isPrimary
            let isOn = isPrimary ? true : (multiOn && AppSettings.shared.isPlatformEnabled(platform))
            let primarySubtitle: String = Localizer.shared.translate("Site principal")
            let subtitle: String? = isPrimary ? primarySubtitle : nil
            cell.configure(platform: platform,
                           title: platform.displayName,
                           subtitle: subtitle,
                           isOn: isOn,
                           isEnabled: !isPrimary && multiOn) { [weak self] on in
                AppSettings.shared.setPlatform(platform, enabled: on)
                ThemeManager.shared.haptic()
                self?.reload()
            }
            return cell

        case .status(let platform):
            let cell = tableView.dequeueReusableCell(withIdentifier: SourceStatusCell.reuseID, for: indexPath) as! SourceStatusCell
            let restricted: Bool = platform == .pornhub && AccountSession.shared.isTemporarilyRestricted
            // V5.4.0 : interrupteur devant chaque site pour l'afficher ou non dans l'Accueil,
            // les Suggestions, la Recherche et les Shorties (Pornhub uniquement).
            let visible = PlatformRegistry.shared.feedPlatforms.contains(platform)
            let canToggle = platform == .pornhub ? PlatformRegistry.shared.canHidePornhubFromFeeds : true
            cell.configure(platform: platform,
                           status: Localizer.shared.translate(statusText(for: platform)),
                           isWarning: restricted,
                           isVisibleInFeeds: visible,
                           canToggleFeeds: canToggle) { [weak self] on in
                AppSettings.shared.setPlatform(platform, visibleInFeeds: on)
                ThemeManager.shared.haptic()
                self?.reload()
            }
            cell.selectionStyle = .none
            return cell

        case .action(let title, let symbol, let destructive, _):
            let cell = tableView.dequeueReusableCell(withIdentifier: "actionCell", for: indexPath)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = Localizer.shared.translate(title)
            cfg.image = UIImage(systemName: symbol)
            let tint: UIColor = destructive ? .systemRed : ThemeManager.shared.accentColor
            cfg.imageProperties.tintColor = tint
            cfg.textProperties.color = destructive ? .systemRed : .label
            cell.contentConfiguration = cfg
            cell.accessoryType = .none
            return cell
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        if case .action(_, _, _, let handler) = row {
            ThemeManager.shared.haptic()
            handler()
        }
    }

    // MARK: - Connexions

    private func openNativeLogin(_ platform: PlatformID) {
        if platform == .pornhub {
            let login = LoginViewController()
            login.delegate = self
            login.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) {
                login.sheetPresentationController?.detents = [.large()]
                login.sheetPresentationController?.prefersGrabberVisible = true
                login.sheetPresentationController?.preferredCornerRadius = 24
            }
            present(login, animated: true)
            return
        }
        guard platform.supportsNativeLogin else {
            let alert = UIAlertController(
                title: "Connexion native",
                message: String(format: "Connexion native indisponible pour %@. Utilisez la connexion par navigateur.", platform.displayName),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        let vc = PlatformNativeLoginViewController(platform: platform)
        vc.onSuccess = { [weak self] in
            ThemeManager.shared.notificationHaptic(.success)
            self?.reload()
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

    private func openBrowserLogin(_ platform: PlatformID) {
        if platform == .pornhub {
            let web = WebLoginViewController()
            web.delegate = self
            web.modalPresentationStyle = .fullScreen
            present(web, animated: true)
            return
        }
        let vc = PlatformWebLoginViewController(platform: platform)
        vc.onFinished = { [weak self] success in
            if success {
                ThemeManager.shared.notificationHaptic(.success)
            }
            self?.reload()
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func confirmLogout(_ platform: PlatformID) {
        let alert = UIAlertController(
            title: "Se déconnecter ?",
            message: String(format: "La session de %@ sera fermée sur cet appareil.", platform.displayName),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Se déconnecter", style: .destructive) { [weak self] _ in
            if platform == .pornhub {
                AccountSession.shared.logout {
                    self?.reload()
                }
            } else {
                PlatformSessionStore.shared.logout(platform: platform)
                self?.reload()
            }
        })
        present(alert, animated: true)
    }
}

// MARK: - Délégués de connexion Pornhub

extension SourcesSettingsViewController: LoginViewControllerDelegate {
    func loginDidSucceed() {
        ThemeManager.shared.notificationHaptic(.success)
        reload()
    }

    func loginDidCancel() {}
}

extension SourcesSettingsViewController: WebLoginViewControllerDelegate {
    func webLoginDidSucceed() {
        ThemeManager.shared.notificationHaptic(.success)
        reload()
    }

    func webLoginDidCancel() {}
}

// MARK: - Cellules

private final class SourceToggleCell: UITableViewCell {

    static let reuseID = "SourceToggleCell"

    private let badgeView = PlatformBadgeView(platform: .pornhub, size: 28)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let toggle = UISwitch()
    private let textStack = UIStackView()
    private let rowStack = UIStackView()
    private var onChange: ((Bool) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .secondarySystemGroupedBackground

        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0

        subtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0
        subtitleLabel.isHidden = true

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)

        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.spacing = 12
        rowStack.alignment = .center
        rowStack.addArrangedSubview(badgeView)
        rowStack.addArrangedSubview(textStack)
        rowStack.addArrangedSubview(toggle)
        contentView.addSubview(rowStack)

        toggle.addTarget(self, action: #selector(toggleChanged), for: .valueChanged)

        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            rowStack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            rowStack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            badgeView.widthAnchor.constraint(equalToConstant: 28),
            badgeView.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(platform: PlatformID?, title: String, subtitle: String?, isOn: Bool, isEnabled: Bool, onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        toggle.isOn = isOn
        toggle.isEnabled = isEnabled
        toggle.onTintColor = ThemeManager.shared.accentColor
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = (subtitle ?? "").isEmpty
        if let platform = platform {
            badgeView.isHidden = false
            badgeView.configure(platform: platform)
        } else {
            badgeView.isHidden = true
        }
        contentView.alpha = (isEnabled || platform == nil || (platform?.isPrimary ?? false)) ? 1 : 0.55
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onChange = nil
    }

    @objc private func toggleChanged() {
        onChange?(toggle.isOn)
    }
}

private final class SourceStatusCell: UITableViewCell {

    static let reuseID = "SourceStatusCell"

    private let badgeView = PlatformBadgeView(platform: .pornhub, size: 28)
    private let nameLabel = UILabel()
    private let statusLabel = UILabel()
    private let textStack = UIStackView()
    private let rowStack = UIStackView()
    /// V5.4.0 : affichage du site dans les flux (Accueil, Suggestions, Recherche, Shorties).
    private let toggle = UISwitch()
    private var onToggleFeeds: ((Bool) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .secondarySystemGroupedBackground

        nameLabel.font = ThemeManager.roundedFont(size: 16, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1

        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.addArrangedSubview(nameLabel)
        textStack.addArrangedSubview(statusLabel)

        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.spacing = 12
        rowStack.alignment = .center
        rowStack.addArrangedSubview(badgeView)
        rowStack.addArrangedSubview(textStack)
        toggle.addTarget(self, action: #selector(toggleChanged), for: .valueChanged)
        toggle.isHidden = true
        rowStack.addArrangedSubview(toggle)
        contentView.addSubview(rowStack)

        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            rowStack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            rowStack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            badgeView.widthAnchor.constraint(equalToConstant: 28),
            badgeView.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        onToggleFeeds = nil
    }

    func configure(platform: PlatformID,
                   status: String,
                   isWarning: Bool,
                   isVisibleInFeeds: Bool? = nil,
                   canToggleFeeds: Bool = false,
                   onToggleFeeds: ((Bool) -> Void)? = nil) {
        badgeView.configure(platform: platform)
        nameLabel.text = platform.displayName
        statusLabel.text = status
        statusLabel.textColor = isWarning ? .systemOrange : .secondaryLabel
        if let visible = isVisibleInFeeds {
            toggle.isHidden = false
            toggle.isOn = visible
            toggle.isEnabled = canToggleFeeds
            toggle.onTintColor = ThemeManager.shared.accentColor
            self.onToggleFeeds = onToggleFeeds
        } else {
            toggle.isHidden = true
            self.onToggleFeeds = nil
        }
    }

    @objc private func toggleChanged() {
        onToggleFeeds?(toggle.isOn)
    }
}
