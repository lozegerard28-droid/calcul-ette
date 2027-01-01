//
//  WhatsNew.swift
//  calcul'ette
//
//  V5.6.0 — Écran « Quoi de neuf » : à chaque mise à jour, présente les nouveautés
//  de la version installée dans la langue choisie, puis se marque comme vu.
//
//  Pour une future mise à jour : ajouter une entrée en tête de `WhatsNew.releases`
//  (version, build, puces en français) et ses traductions dans Localization.swift.
//  L'écran s'affiche alors automatiquement une fois, et reste accessible dans
//  Réglages › À propos › Quoi de neuf.
//

import UIKit

// MARK: - Modèle

struct WhatsNewRelease {
    /// Version marketing (ex. « 5.6.0 »).
    let version: String
    /// Numéro de build (CFBundleVersion) : sert de repère persistant.
    let build: Int
    /// Puces en français : chaque élément est une clé de Localization.swift.
    let highlights: [String]

    /// Puces traduites dans la langue choisie (repli : français).
    var localizedHighlights: [String] {
        highlights.map { key -> String in
            let translated: String = Localizer.shared.translate(key)
            return translated
        }
    }
}

enum WhatsNew {
    /// Registre des versions, de la plus récente à la plus ancienne.
    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(version: "5.6.1", build: 97, highlights: [
            "Code d'accès : un code erroné ouvre toujours la Calculatrice leurre, sans blocage ; dans cette calculatrice, tapez le code puis « = » pour ouvrir l'application.",
            "Pornhub est de nouveau affiché dans l'Accueil, les Suggestions, la Recherche et les Shorties."
        ]),
        WhatsNewRelease(version: "5.6.0", build: 96, highlights: [
            "Écran Quoi de neuf : après chaque mise à jour, les nouveautés s'affichent automatiquement ; vous pouvez les revoir dans Réglages › À propos.",
            "Corrections : téléchargements hors ligne, flux des sites partenaires, lecteur, déconnexion du compte et connexion aux sites partenaires."
        ])
    ]

    /// Texte d'introduction (clé française traduite par Localizer).
    static let introKey = "Découvrez ici les nouveautés de chaque mise à jour, dans la langue de votre choix."
    /// Dernier build pour lequel l'écran a été vu (ou premier lancement enregistré).
    static let lastSeenBuildKey = "whatsNewSeenBuild_V1"

    /// Traduction d'une clé française (repli : le texte français).
    static func localized(_ key: String) -> String {
        let translated: String = Localizer.shared.translate(key)
        return translated
    }

    static func localizedIntro() -> String {
        localized(introKey)
    }

    static var currentBuild: Int {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Int(raw) ?? 0
    }

    /// Releases à présenter (build > dernier vu et <= build installé), la plus récente en tête.
    static func pendingReleases() -> [WhatsNewRelease] {
        let current = currentBuild
        guard current > 0 else { return [] }
        let defaults = UserDefaults.standard
        if let seen = defaults.object(forKey: lastSeenBuildKey) as? Int {
            guard seen < current else { return [] }
            return releases
                .filter { $0.build > seen && $0.build <= current }
                .sorted { $0.build > $1.build }
        }
        // Aucune trace : nouvelle installation ou mise à jour depuis une version
        // qui ne tenait pas encore de compteur de build.
        if hasExistingInstallEvidence {
            return releases
                .filter { $0.build <= current }
                .sorted { $0.build > $1.build }
        }
        // Première installation : ne rien montrer et prendre le build installé comme repère.
        defaults.set(current, forKey: lastSeenBuildKey)
        return []
    }

    /// Version la plus récente connue (ligne « Quoi de neuf » des Réglages).
    static var latestRelease: WhatsNewRelease? {
        let current = currentBuild
        let known = releases.filter { $0.build <= current }.sorted { $0.build > $1.build }
        return known.first ?? releases.sorted { $0.build > $1.build }.first
    }

    /// Marque les nouveautés comme vues jusqu'au build installé.
    static func markSeen() {
        let current = currentBuild
        guard current > 0 else { return }
        UserDefaults.standard.set(current, forKey: lastSeenBuildKey)
    }

    /// L'app a-t-elle déjà été utilisée avant cette version ? Sert uniquement à
    /// distinguer une mise à jour d'une première installation (réglages enregistrés,
    /// code d'accès, fichiers téléchargés…).
    private static var hasExistingInstallEvidence: Bool {
        if AppSettings.shared.appPasscode != nil { return true }
        let defaults = UserDefaults.standard
        let bundleID = Bundle.main.bundleIdentifier ?? "com.anonymousdev-1.calcul-ette"
        if let domain = defaults.persistentDomain(forName: bundleID) {
            let prefixes = ["v36.", "v4", "v5", "app_language_", "updateSourceURL_"]
            for key in domain.keys {
                if prefixes.contains(where: { key.hasPrefix($0) }) { return true }
            }
        }
        // Anciennes clés locales (favoris « à regarder plus tard », thème, code PIN).
        for key in ["userPin", "themeMode", "starToFind"] where defaults.object(forKey: key) != nil {
            return true
        }
        // Fichiers déposés par l'utilisateur (IPA dans Mises à jour, vidéos hors ligne…).
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let items = try? FileManager.default.contentsOfDirectory(atPath: docs.path),
           items.contains(where: { !$0.hasPrefix(".") }) {
            return true
        }
        return false
    }
}

// MARK: - Présentation

enum WhatsNewCoordinator {
    /// Présente l'écran si une version n'a pas encore été vue. Retourne true si présenté.
    @discardableResult
    static func presentIfNeeded(from presenter: UIViewController) -> Bool {
        let pending = WhatsNew.pendingReleases()
        guard !pending.isEmpty else { return false }
        let controller = WhatsNewViewController(releases: pending, marksSeenOnClose: true)
        return present(controller, from: presenter)
    }

    /// Ouvre toujours la dernière version (ligne « Quoi de neuf » des Réglages).
    @discardableResult
    static func presentLatest(from presenter: UIViewController) -> Bool {
        guard let latest = WhatsNew.latestRelease else { return false }
        let controller = WhatsNewViewController(releases: [latest], marksSeenOnClose: true)
        return present(controller, from: presenter)
    }

    private static func present(_ controller: UIViewController, from presenter: UIViewController) -> Bool {
        guard presenter.viewIfLoaded?.window != nil else { return false }
        var top = presenter
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        controller.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            if let sheet = controller.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.preferredCornerRadius = 28
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            }
        }
        top.present(controller, animated: true)
        return true
    }
}

// MARK: - Écran

final class WhatsNewViewController: UIViewController, UIAdaptivePresentationControllerDelegate {

    private let releases: [WhatsNewRelease]
    private let marksSeenOnClose: Bool
    private var didMarkSeen = false

    init(releases: [WhatsNewRelease], marksSeenOnClose: Bool) {
        self.releases = releases
        self.marksSeenOnClose = marksSeenOnClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor
        presentationController?.delegate = self
        buildLayout()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        presentationController?.delegate = self
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { markSeenIfNeeded() }
    }

    // MARK: Mise en page

    private func buildLayout() {
        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = true
        view.addSubview(scrollView)

        let contentStack = UIStackView()
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 14
        scrollView.addSubview(contentStack)

        // Icône
        let iconWrapper = UIView()
        iconWrapper.translatesAutoresizingMaskIntoConstraints = false
        iconWrapper.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let iconContainer = UIView()
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.backgroundColor = ThemeManager.shared.accentBackgroundColor
        iconContainer.layer.cornerRadius = 18
        iconContainer.layer.cornerCurve = .continuous
        let iconView = UIImageView(image: UIImage(systemName: "sparkles"))
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold)
        iconView.tintColor = ThemeManager.shared.accentForegroundColor
        iconView.contentMode = .scaleAspectFit
        iconContainer.addSubview(iconView)
        iconWrapper.addSubview(iconContainer)
        NSLayoutConstraint.activate([
            iconContainer.centerXAnchor.constraint(equalTo: iconWrapper.centerXAnchor),
            iconContainer.centerYAnchor.constraint(equalTo: iconWrapper.centerYAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 64),
            iconContainer.heightAnchor.constraint(equalToConstant: 64),
            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32)
        ])

        // Titre
        let titleLabel = UILabel()
        titleLabel.text = WhatsNew.localized("Quoi de neuf")
        titleLabel.font = UIFontMetrics(forTextStyle: .largeTitle)
            .scaledFont(for: UIFont.systemFont(ofSize: 28, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = ThemeManager.shared.labelColor
        titleLabel.numberOfLines = 0
        titleLabel.textAlignment = .center
        titleLabel.accessibilityTraits = .header

        // Version installée
        let versionLabel = UILabel()
        let versionWord = WhatsNew.localized("Version")
        if let latest = releases.first {
            versionLabel.text = "\(versionWord) \(latest.version) (\(latest.build))"
        }
        versionLabel.font = UIFont.preferredFont(forTextStyle: .subheadline)
        versionLabel.adjustsFontForContentSizeCategory = true
        versionLabel.textColor = ThemeManager.shared.accentColor
        versionLabel.numberOfLines = 0
        versionLabel.textAlignment = .center

        // Introduction
        let introLabel = UILabel()
        introLabel.text = WhatsNew.localizedIntro()
        introLabel.font = UIFont.preferredFont(forTextStyle: .body)
        introLabel.adjustsFontForContentSizeCategory = true
        introLabel.textColor = ThemeManager.shared.secondaryLabelColor
        introLabel.numberOfLines = 0
        introLabel.textAlignment = .center

        contentStack.addArrangedSubview(iconWrapper)
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(versionLabel)
        contentStack.setCustomSpacing(6, after: titleLabel)
        contentStack.setCustomSpacing(10, after: versionLabel)
        contentStack.addArrangedSubview(introLabel)
        contentStack.setCustomSpacing(18, after: introLabel)

        // Une carte par release (la plus récente en tête). Plusieurs versions si
        // l'utilisateur a sauté plusieurs mises à jour.
        let showsVersionHeader = releases.count > 1
        for release in releases {
            contentStack.addArrangedSubview(makeCard(for: release, showsVersionHeader: showsVersionHeader))
        }

        // Bouton « Continuer »
        let continueButton = UIButton(type: .system)
        continueButton.translatesAutoresizingMaskIntoConstraints = false
        continueButton.setTitle(WhatsNew.localized("Continuer"), for: .normal)
        continueButton.setTitleColor(ThemeManager.shared.accentForegroundColor, for: .normal)
        continueButton.backgroundColor = ThemeManager.shared.accentBackgroundColor
        continueButton.titleLabel?.font = UIFontMetrics(forTextStyle: .headline)
            .scaledFont(for: UIFont.systemFont(ofSize: 17, weight: .semibold))
        continueButton.titleLabel?.adjustsFontForContentSizeCategory = true
        continueButton.titleLabel?.adjustsFontSizeToFitWidth = true
        continueButton.titleLabel?.minimumScaleFactor = 0.7
        continueButton.titleLabel?.textAlignment = .center
        continueButton.layer.cornerRadius = 16
        continueButton.layer.cornerCurve = .continuous
        continueButton.accessibilityHint = nil
        continueButton.addAction(UIAction { [weak self] _ in
            self?.close()
        }, for: .touchUpInside)
        view.addSubview(continueButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: continueButton.topAnchor, constant: -12),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 22),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -20),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 24),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -24),

            continueButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            continueButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            continueButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            continueButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50)
        ])
    }

    private func makeCard(for release: WhatsNewRelease, showsVersionHeader: Bool) -> UIStackView {
        let card = UIStackView()
        card.axis = .vertical
        card.alignment = .fill
        card.spacing = 12
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18)
        card.backgroundColor = ThemeManager.shared.cardColor
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous

        if showsVersionHeader {
            let header = UILabel()
            let versionWord = WhatsNew.localized("Version")
            header.text = "\(versionWord) \(release.version) (\(release.build))"
            header.font = UIFontMetrics(forTextStyle: .headline)
                .scaledFont(for: UIFont.systemFont(ofSize: 17, weight: .semibold))
            header.adjustsFontForContentSizeCategory = true
            header.textColor = ThemeManager.shared.accentColor
            header.numberOfLines = 0
            header.accessibilityTraits = .header
            card.addArrangedSubview(header)
        }

        for highlight in release.localizedHighlights {
            card.addArrangedSubview(makeBulletRow(highlight))
        }
        return card
    }

    private func makeBulletRow(_ text: String) -> UIStackView {
        let icon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        icon.tintColor = ThemeManager.shared.accentColor
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22)
        ])

        let label = UILabel()
        label.text = text
        label.font = UIFont.preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemeManager.shared.labelColor
        label.numberOfLines = 0

        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 10
        return row
    }

    // MARK: Fermeture

    private func close() {
        ThemeManager.shared.haptic()
        markSeenIfNeeded()
        dismiss(animated: true)
    }

    private func markSeenIfNeeded() {
        guard marksSeenOnClose, !didMarkSeen else { return }
        didMarkSeen = true
        WhatsNew.markSeen()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        markSeenIfNeeded()
    }
}
