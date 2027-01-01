//
//  IncognitoIconPickerViewController.swift
//  calcul'ette
//
//  V4.6.19 : icônes filtrées sur celles qui existent réellement sur l'appareil
//  (plus d'aperçu vide), contraste correct en thème clair/sombre/incognito,
//  fond de cellule dynamique et sélection immédiate.
//

import UIKit

final class IncognitoIconPickerViewController: UIViewController {

    // Icônes candidates pour un mode « incognito / sans trace ».
    private static let candidates: [(name: String, label: String)] = [
        ("eye.slash.fill", "Œil barré"),
        ("eye.slash", "Œil barré (simple)"),
        ("eyeglasses", "Lunettes"),
        ("eyeglasses.and.shield.lefthalf.filled", "Lunettes + bouclier"),
        ("shield.lefthalf.filled", "Bouclier"),
        ("shield.slash.fill", "Bouclier barré"),
        ("lock.shield.fill", "Cadenas + bouclier"),
        ("lock.fill", "Cadenas"),
        ("moon.stars.fill", "Lune (incognito)"),
        ("moon.fill", "Lune"),
        ("binoculars.fill", "Jumelles"),
        ("binoculars", "Jumelles (simple)"),
        ("smoke.fill", "Fumée (anonymat)"),
        ("smoke", "Fumée"),
        ("cloud.snow.fill", "Nuage"),
        ("goggles", "Lunettes de protection"),
        ("figure.incognito", "Figure incognito"),
        ("bubble.left.and.bubble.right.slash.fill", "Messages privés"),
        ("flame.fill", "Flamme"),
        ("star.fill", "Étoile"),
        ("circle.fill", "Cercle"),
        ("square.fill", "Carré"),
        ("circle.grid.3x3.fill", "Grille anonyme"),
        ("rectangle.3.group.fill", "Regroupement"),
        ("waveform.path.ecg", "Signal"),
        ("hourglass", "Horloge"),
        ("tornado", "Vortex"),
        ("sparkles", "Éclats"),
        ("star.circle.fill", "Étoile en cercle"),
        ("hand.raised.fill", "Main levée"),
        ("nosign", "Interdit"),
        ("person.crop.circle.badge.questionmark", "Profil masqué")
    ]

    /// Uniquement les symboles disponibles sur cet iOS + l'icône actuelle si valide.
    private static let options: [(name: String, label: String)] = {
        var list = candidates.filter { IncognitoManager.symbolExists($0.name) }
        let current = AppSettings.shared.incognitoIconName
        if !current.isEmpty, IncognitoManager.symbolExists(current), !list.contains(where: { $0.name == current }) {
            list.insert((current, "Icône actuelle"), at: 0)
        }
        return list
    }()

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Icône incognito"
        view.backgroundColor = ThemeManager.shared.backgroundColor
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close, target: self, action: #selector(close)
        )
        setupTable()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(reloadTheme), name: .didChangeAccentColor, object: nil)
        nc.addObserver(self, selector: #selector(reloadTheme), name: .didUpdateAppSettings, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func close() { dismiss(animated: true) }

    @objc private func reloadTheme() {
        view.backgroundColor = ThemeManager.shared.backgroundColor
        tableView.reloadData()
    }

    private func setupTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.register(IconCell.self, forCellReuseIdentifier: IconCell.reuseID)
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }
}

extension IncognitoIconPickerViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Self.options.count
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "L'icône choisie remplace celle du bouton incognito en haut de l'Accueil. Elle reste visible en thème clair comme en thème sombre."
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: IconCell.reuseID, for: indexPath) as! IconCell
        let opt = Self.options[indexPath.row]
        let current = IncognitoManager.shared.iconName
        cell.configure(name: opt.name, label: opt.label, selected: opt.name == current)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let opt = Self.options[indexPath.row]
        AppSettings.shared.incognitoIconName = opt.name
        ThemeManager.shared.selectionHaptic()
        // V5.6.0 : un simple changement d'icône n'est PAS une bascule de mode.
        // On ne poste plus IncognitoManager.didChange (qui réinitialisait Recherche,
        // Suggestions, Shorties et reconstruisait la barre d'onglets) : une
        // notification dédiée rafraîchit seulement l'icône et le bandeau.
        NotificationCenter.default.post(name: .incognitoIconDidChange, object: nil)
        NotificationCenter.default.post(name: .didChangeAccentColor, object: nil)
        IncognitoManager.shared.refreshBanner()
        dismiss(animated: true)
    }
}

// MARK: - V5.6.0 : notification dédiée au changement d'icône incognito

extension Notification.Name {
    /// Postée quand seule l'icône incognito change (pas le mode incognito).
    static let incognitoIconDidChange = Notification.Name("incognitoIconDidChange_V1")
}

/// Cellule avec APERÇU de l'icône + libellé + coche de sélection.
private final class IconCell: UITableViewCell {

    static let reuseID = "IconCell"

    private let iconView: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFit
        iv.layer.cornerRadius = 18
        iv.layer.cornerCurve = .continuous
        iv.layer.masksToBounds = true
        return iv
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .label
        return l
    }()

    private let subLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .caption1)
        l.textColor = .secondaryLabel
        l.adjustsFontForContentSizeCategory = true
        return l
    }()

    private let checkLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = "✓"
        l.font = .systemFont(ofSize: 18, weight: .bold)
        l.textColor = .systemGreen
        l.textAlignment = .right
        l.isHidden = true
        return l
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = .clear
        contentView.backgroundColor = ThemeManager.shared.cardColor
        contentView.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subLabel)
        contentView.addSubview(checkLabel)
        let s = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: s.leadingAnchor),
            iconView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 52),
            iconView.heightAnchor.constraint(equalToConstant: 52),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 14),
            titleLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: checkLabel.leadingAnchor, constant: -8),

            subLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            subLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            checkLabel.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            checkLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor)
        ])
        selectionStyle = .default
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            contentView.backgroundColor = ThemeManager.shared.cardColor
            iconView.backgroundColor = ThemeManager.shared.backgroundColor
        }
    }

    func configure(name: String, label: String, selected: Bool) {
        let accent = ThemeManager.shared.accentColor
        iconView.image = UIImage(systemName: name,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .medium))
        iconView.tintColor = accent
        iconView.backgroundColor = ThemeManager.shared.backgroundColor
        iconView.layer.borderWidth = 1
        iconView.layer.borderColor = accent.withAlphaComponent(0.25).cgColor
        titleLabel.text = label
        subLabel.text = name
        checkLabel.isHidden = !selected
        accessoryType = .none
    }
}
