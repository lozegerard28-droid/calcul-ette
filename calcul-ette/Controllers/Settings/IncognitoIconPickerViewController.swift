//
//  IncognitoIconPickerViewController.swift
//  calcul'ette
//
//  V4.6.18 : sous-menu des Réglages pour personnaliser l'icône permanente du mode
//  incognito. Galerie d'icônes SF Symbols pertinentes avec APERÇUS (prévisualisation).
//  La sélection est immédiate et se reflète dans l'en-tête d'Accueil.
//

import UIKit

final class IncognitoIconPickerViewController: UIViewController {

    // Icônes pertinentes pour un mode « incognito / sans trace ».
    private static let options: [(name: String, label: String)] = [
        ("eyeglasses.and.shield.lefthalf.filled", "Lunettes + bouclier"),
        ("eyeglasses", "Lunettes"),
        ("eye.slash.fill", "Œil barré"),
        ("eye.slash", "Œil barré (simple)"),
        ("binoculars", "Jumelles"),
        ("smoke", "Fumée (anonymat)"),
        ("shield.lefthalf.filled", "Bouclier"),
        ("shield.slash.fill", "Bouclier barré"),
        ("lock.shield.fill", "Cadenas + bouclier"),
        ("lock.fill", "Cadenas"),
        ("moon.stars.fill", "Lune (incognito)"),
        ("cloud.snow", "Nuage (froid)"),
        ("goggles", "Lunettes de protection"),
        ("figure.incognito", "Figure incognito"),
        ("bubble.left.and.bubble.right.slash.fill", "Messages privés"),
        ("flame", "Flamme"),
        ("star.fill", "Étoile"),
        ("circle.fill", "Cercle"),
        ("square.fill", "Carré"),
        ("circle.grid.3x3.fill", "Grille anonyme"),
        ("rectangle.3.group.fill", "Regroupement"),
        ("waveform.path.ecg", "Signal"),
        ("hourglass", "Horloge"),
        ("tornado", "Vortex"),
        ("sparkles", "Éclats"),
        ("star.circle.fill", "Étoile en cercle")
    ]

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Icône incognito"
        view.backgroundColor = .systemGroupedBackground
        setupTable()
    }

    private func setupTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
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

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: IconCell.reuseID, for: indexPath) as! IconCell
        let opt = Self.options[indexPath.row]
        let current = AppSettings.shared.incognitoIconName
        cell.configure(name: opt.name, label: opt.label, selected: opt.name == current)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let opt = Self.options[indexPath.row]
        AppSettings.shared.incognitoIconName = opt.name
        ThemeManager.shared.selectionHaptic()
        // La notification didChangeAppSettings rafraîchit l'icône dans l'en-tête.
        NotificationCenter.default.post(name: IncognitoManager.didChange, object: nil)
        NotificationCenter.default.post(name: .didChangeAccentColor, object: nil)
        dismiss(animated: true)
    }
}

/// Cellule avec APERÇU de l'icône + libellé + coche de sélection.
private final class IconCell: UITableViewCell {

    static let reuseID = "IconCell"

    private let iconView: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFit
        iv.tintColor = ThemeManager.shared.accentColor
        iv.backgroundColor = UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        iv.layer.cornerRadius = 18
        iv.layer.masksToBounds = true
        return iv
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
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
        selectionStyle = .gray
    }

    func configure(name: String, label: String, selected: Bool) {
        iconView.image = UIImage(systemName: name,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .medium))
        titleLabel.text = name
        subLabel.text = label
        checkLabel.isHidden = !selected
        iconView.tintColor = ThemeManager.shared.accentColor
    }
}
