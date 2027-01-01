//
//  ThemeSelectionViewController_V29.swift
//  calcul'ette
//
//  V4.6.23 : feuille « Apparence » redessinée — trois cartes (Auto, Clair, Sombre)
//  avec aperçu, description et pastille de sélection à l'accent de l'app.
//  Le thème est verrouillé pendant le mode incognito.
//

import UIKit

final class ThemeSelectionViewController_V29: UIViewController {
    var onSelect: ((ThemeManager.Mode) -> Void)?

    private let modes: [ThemeManager.Mode] = [.system, .light, .dark]
    private var optionViews: [ThemeOptionView] = []

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = "Apparence"
        l.font = .systemFont(ofSize: 24, weight: .bold)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .label
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = "Choisissez le thème de l'interface."
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .secondaryLabel
        return l
    }()

    private let closeButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        b.setImage(UIImage(systemName: "xmark", withConfiguration: cfg), for: .normal)
        b.tintColor = .secondaryLabel
        b.backgroundColor = .tertiarySystemFill
        b.layer.cornerRadius = 16
        b.layer.cornerCurve = .continuous
        b.accessibilityLabel = "Fermer"
        return b
    }()

    private let optionsStack: UIStackView = {
        let s = UIStackView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.axis = .vertical
        s.spacing = 10
        return s
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            // V5.6.0 : le grand format permet de voir les 3 options avec un très grand texte.
            sheetPresentationController?.detents = [.medium(), .large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }

        view.addSubview(titleLabel)
        view.addSubview(subtitleLabel)
        view.addSubview(closeButton)
        view.addSubview(optionsStack)

        for mode in modes {
            let option = ThemeOptionView(mode: mode)
            option.addAction(UIAction { [weak self] _ in
                self?.select(mode)
            }, for: .touchUpInside)
            // V5.6.0 : hauteur minimale (plus de hauteur fixe) pour Dynamic Type.
            option.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
            optionViews.append(option)
            optionsStack.addArrangedSubview(option)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),

            optionsStack.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            optionsStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            optionsStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            optionsStack.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        ])

        closeButton.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }, for: .touchUpInside)
        refreshSelection(animated: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshSelection(animated: false)
    }

    private func select(_ mode: ThemeManager.Mode) {
        // V4.6.23 : aucun changement de thème possible en incognito.
        guard !IncognitoManager.shared.isActive else {
            ThemeManager.shared.notificationHaptic(.warning)
            dismiss(animated: true)
            return
        }
        ThemeManager.shared.selectionHaptic()
        ThemeManager.shared.mode = mode
        refreshSelection(animated: true)
        onSelect?(mode)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.dismiss(animated: true)
        }
    }

    private func refreshSelection(animated: Bool) {
        let current = ThemeManager.shared.mode
        let apply = {
            for view in self.optionViews {
                view.setChosen(view.mode == current)
            }
        }
        if animated {
            UIView.animate(withDuration: 0.18, animations: apply)
        } else {
            apply()
        }
    }
}

// MARK: - Carte d'un thème (aperçu + titre + description + pastille)

private final class ThemeOptionView: UIControl {
    let mode: ThemeManager.Mode

    private let preview: UIView
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let radio = UIView()
    private let radioDot = UIView()

    init(mode: ThemeManager.Mode) {
        self.mode = mode
        self.preview = ThemeOptionView.makePreview(for: mode)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = ThemeManager.shared.cardColor
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.7
        layer.borderColor = ThemeManager.shared.cardBorderColor.cgColor

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        // V5.6.0 : police réellement adaptée à la taille de texte choisie.
        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        titleLabel.textColor = .label
        titleLabel.adjustsFontForContentSizeCategory = true

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .preferredFont(forTextStyle: .caption1)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.numberOfLines = 2

        switch mode {
        case .system:
            titleLabel.text = "Auto"
            subtitleLabel.text = "Suit le réglage de l'iPhone"
        case .light:
            titleLabel.text = "Clair"
            subtitleLabel.text = "Toujours lumineux"
        case .dark:
            titleLabel.text = "Sombre"
            subtitleLabel.text = "Toujours sombre"
        }

        radio.translatesAutoresizingMaskIntoConstraints = false
        radio.layer.cornerRadius = 11
        radio.layer.borderWidth = 1.5
        radio.layer.borderColor = UIColor.separator.withAlphaComponent(0.5).cgColor
        radio.isUserInteractionEnabled = false

        radioDot.translatesAutoresizingMaskIntoConstraints = false
        radioDot.layer.cornerRadius = 5
        radioDot.backgroundColor = ThemeManager.shared.accentColor
        radioDot.isUserInteractionEnabled = false
        radioDot.alpha = 0
        radioDot.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
        radio.addSubview(radioDot)

        addSubview(preview)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(radio)

        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            preview.centerYAnchor.constraint(equalTo: centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: radio.leadingAnchor, constant: -10),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 12),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),

            radio.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            radio.centerYAnchor.constraint(equalTo: centerYAnchor),
            radio.widthAnchor.constraint(equalToConstant: 22),
            radio.heightAnchor.constraint(equalToConstant: 22),

            radioDot.centerXAnchor.constraint(equalTo: radio.centerXAnchor),
            radioDot.centerYAnchor.constraint(equalTo: radio.centerYAnchor),
            radioDot.widthAnchor.constraint(equalToConstant: 10),
            radioDot.heightAnchor.constraint(equalToConstant: 10)
        ])
        // V5.6.0 : la carte grandit avec son texte (la hauteur minimale de 64 pt reste un plancher).
        let subtitleBottom = subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        subtitleBottom.priority = UILayoutPriority(999)
        subtitleBottom.isActive = true

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = titleLabel.text
        accessibilityValue = subtitleLabel.text
    }

    required init?(coder: NSCoder) { fatalError() }

    func setChosen(_ chosen: Bool) {
        radio.backgroundColor = chosen ? ThemeManager.shared.accentColor.withAlphaComponent(0.14) : .clear
        radio.layer.borderColor = (chosen ? ThemeManager.shared.accentColor : UIColor.separator.withAlphaComponent(0.5)).cgColor
        layer.borderColor = (chosen ? ThemeManager.shared.accentColor.withAlphaComponent(0.7)
                                    : ThemeManager.shared.cardBorderColor).cgColor
        layer.borderWidth = chosen ? 1.5 : 0.7
        accessibilityTraits = chosen ? [.button, .selected] : .button
        radioDot.backgroundColor = ThemeManager.shared.accentColor
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.radioDot.alpha = chosen ? 1 : 0
            self.radioDot.transform = chosen ? .identity : CGAffineTransform(scaleX: 0.3, y: 0.3)
        }
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
            }
        }
    }

    private static func makePreview(for mode: ThemeManager.Mode) -> UIView {
        let chip = UIView()
        chip.translatesAutoresizingMaskIntoConstraints = false
        chip.layer.cornerRadius = 12
        chip.layer.cornerCurve = .continuous
        chip.layer.masksToBounds = true
        chip.layer.borderWidth = 0.7
        chip.layer.borderColor = UIColor.separator.withAlphaComponent(0.4).cgColor

        let light = UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
        let dark = UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1)

        let icon = UIImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .center

        switch mode {
        case .light:
            chip.backgroundColor = light
            icon.image = UIImage(systemName: "sun.max.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
            icon.tintColor = UIColor(red: 0.98, green: 0.62, blue: 0.04, alpha: 1)
        case .dark:
            chip.backgroundColor = dark
            icon.image = UIImage(systemName: "moon.stars.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
            icon.tintColor = UIColor(white: 0.96, alpha: 1)
        case .system:
            chip.backgroundColor = dark
            let half = UIView()
            half.translatesAutoresizingMaskIntoConstraints = false
            half.backgroundColor = light
            half.isUserInteractionEnabled = false
            chip.addSubview(half)
            NSLayoutConstraint.activate([
                half.leadingAnchor.constraint(equalTo: chip.leadingAnchor),
                half.topAnchor.constraint(equalTo: chip.topAnchor),
                half.bottomAnchor.constraint(equalTo: chip.bottomAnchor),
                half.widthAnchor.constraint(equalTo: chip.widthAnchor, multiplier: 0.5)
            ])
            icon.image = UIImage(systemName: "circle.lefthalf.filled",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
            icon.tintColor = ThemeManager.shared.accentColor
        }

        chip.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: chip.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
            chip.widthAnchor.constraint(equalToConstant: 56),
            chip.heightAnchor.constraint(equalToConstant: 46)
        ])
        return chip
    }
}
