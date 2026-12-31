//
//  SkeletonView.swift
//  calcul'ette
//
//  V4.6.25 : chargement « squelette » (shimmer) à la place des roues d'attente.
//  Les blocs reprennent la forme du contenu attendu pour donner une sensation de
//  rapidité. Ils suivent le thème clair / sombre / incognito et respectent
//  « Réduire les animations » (aucun balayage, simple bloc fixe).
//

import UIKit

/// Bloc rectangulaire animé (shimmer) qui dessine un morceau de squelette.
final class SkeletonShimmerView: UIView {
    private let gradientLayer = CAGradientLayer()
    private var isShimmering = false

    var cornerRadius: CGFloat = 8 {
        didSet { applyCornerRadius() }
    }

    /// Force la palette sombre (écrans toujours noirs comme Shorties).
    var forcedDark = false {
        didSet { applyColors() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func commonInit() {
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.cornerCurve = .continuous
        gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        layer.addSublayer(gradientLayer)
        applyColors()
        applyCornerRadius()
        NotificationCenter.default.addObserver(self, selector: #selector(onThemeChanged),
                                               name: IncognitoManager.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onThemeChanged),
                                               name: .didChangeAccentColor, object: nil)
    }

    @objc private func onThemeChanged() {
        applyColors()
    }

    private func applyCornerRadius() {
        layer.cornerRadius = cornerRadius
        gradientLayer.cornerRadius = cornerRadius
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            applyColors()
        }
    }

    private func palette() -> (base: UIColor, highlight: UIColor) {
        let incognito = IncognitoManager.shared.isActive
        let dark = forcedDark || ThemeManager.shared.effectiveIsDark
        if incognito {
            return (ThemeManager.incognitoCard,
                    UIColor(red: 0.235, green: 0.170, blue: 0.400, alpha: 1.0))
        }
        if dark {
            return (UIColor(white: 0.17, alpha: 1.0), UIColor(white: 0.27, alpha: 1.0))
        }
        return (UIColor(white: 0.90, alpha: 1.0), UIColor(white: 0.985, alpha: 1.0))
    }

    func applyColors() {
        let p = palette()
        backgroundColor = p.base
        gradientLayer.colors = [p.base.cgColor, p.highlight.cgColor, p.base.cgColor]
        if isShimmering && !UIAccessibility.isReduceMotionEnabled {
            startShimmerAnimation()
        }
    }

    private func startShimmerAnimation() {
        gradientLayer.removeAnimation(forKey: "shimmer")
        let anim = CABasicAnimation(keyPath: "locations")
        anim.fromValue = [-1.0, -0.5, 0.0]
        anim.toValue = [1.0, 1.5, 2.0]
        anim.duration = 1.15
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        gradientLayer.add(anim, forKey: "shimmer")
    }

    func startShimmer() {
        isShimmering = true
        guard !UIAccessibility.isReduceMotionEnabled else {
            gradientLayer.removeAnimation(forKey: "shimmer")
            return
        }
        startShimmerAnimation()
    }

    func stopShimmer() {
        isShimmering = false
        gradientLayer.removeAnimation(forKey: "shimmer")
    }
}

// MARK: - Animation récursive

private func collectShimmers(in view: UIView) -> [SkeletonShimmerView] {
    var found: [SkeletonShimmerView] = []
    for sub in view.subviews {
        if let shimmer = sub as? SkeletonShimmerView {
            found.append(shimmer)
        }
        found.append(contentsOf: collectShimmers(in: sub))
    }
    return found
}

extension UIView {
    /// Démarre (ou arrête) le balayage de tous les blocs squelettes contenus dans la vue.
    func setSkeletonAnimating(_ on: Bool) {
        for shimmer in collectShimmers(in: self) {
            if on { shimmer.startShimmer() } else { shimmer.stopShimmer() }
        }
    }
}

// MARK: - Briques de squelette

/// Carte vidéo squelette : bloc 16:9 puis deux lignes de titre et une méta.
final class SkeletonVideoCardView: UIView {
    private let thumb: SkeletonShimmerView
    private let line1 = SkeletonShimmerView()
    private let line2 = SkeletonShimmerView()
    private let meta = SkeletonShimmerView()

    init(cornerRadius: CGFloat = 14) {
        thumb = SkeletonShimmerView()
        thumb.cornerRadius = cornerRadius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false

        line1.cornerRadius = 5
        line2.cornerRadius = 5
        meta.cornerRadius = 4

        addSubview(thumb)
        addSubview(line1)
        addSubview(line2)
        addSubview(meta)

        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor),
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor),
            thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0 / 16.0),

            line1.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 9),
            line1.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            line1.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            line1.heightAnchor.constraint(equalToConstant: 11),

            line2.topAnchor.constraint(equalTo: line1.bottomAnchor, constant: 6),
            line2.leadingAnchor.constraint(equalTo: line1.leadingAnchor),
            line2.widthAnchor.constraint(equalTo: line1.widthAnchor, multiplier: 0.62),
            line2.heightAnchor.constraint(equalToConstant: 11),

            meta.topAnchor.constraint(equalTo: line2.bottomAnchor, constant: 7),
            meta.leadingAnchor.constraint(equalTo: line1.leadingAnchor),
            meta.widthAnchor.constraint(equalToConstant: 64),
            meta.heightAnchor.constraint(equalToConstant: 9),
            meta.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Grille de cartes squelettes (2 colonnes sur iPhone, 3 sur iPad) pour la recherche.
final class SkeletonGridView: UIView {
    private let stack = UIStackView()
    private var rows: [UIStackView] = []
    private var columns = 2
    private let rowCount = 4

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        clipsToBounds = true

        stack.axis = .vertical
        stack.spacing = 18
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        ])
        buildRows()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildRows() {
        rows.forEach { $0.removeFromSuperview() }
        rows = []
        for _ in 0..<rowCount {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 12
            row.alignment = .top
            row.distribution = .fillEqually
            for _ in 0..<columns {
                row.addArrangedSubview(SkeletonVideoCardView(cornerRadius: 14))
            }
            rows.append(row)
            stack.addArrangedSubview(row)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let wanted = bounds.width >= 640 ? 3 : 2
        guard wanted != columns else { return }
        columns = wanted
        buildRows()
    }
}

/// Liste verticale de grandes cartes éditoriales squelettes (onglet Suggestions).
final class SkeletonEditorialListView: UIView {
    private let stack = UIStackView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        clipsToBounds = true

        stack.axis = .vertical
        stack.spacing = 18
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        ])
        for _ in 0..<2 {
            stack.addArrangedSubview(SkeletonVideoCardView(cornerRadius: 20))
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Rangées de l'accueil squelette : titre de section puis deux cartes horizontales.
final class SkeletonHomeView: UIView {
    private let stack = UIStackView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        clipsToBounds = true

        stack.axis = .vertical
        stack.spacing = 22
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        ])

        for _ in 0..<2 {
            let title = SkeletonShimmerView()
            title.cornerRadius = 6
            title.translatesAutoresizingMaskIntoConstraints = false
            title.widthAnchor.constraint(equalToConstant: 138).isActive = true
            title.heightAnchor.constraint(equalToConstant: 16).isActive = true
            stack.addArrangedSubview(title)

            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .top
            row.translatesAutoresizingMaskIntoConstraints = false
            for _ in 0..<2 {
                let card = SkeletonVideoCardView(cornerRadius: 14)
                card.widthAnchor.constraint(equalToConstant: 162).isActive = true
                row.addArrangedSubview(card)
            }
            stack.addArrangedSubview(row)
            stack.setCustomSpacing(22, after: row)
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Petit bloc « chargement de la suite » affiché en bas d'une liste pendant la pagination.
final class SkeletonFooterView: UIView {
    private let thumb = SkeletonShimmerView()
    private let line1 = SkeletonShimmerView()
    private let line2 = SkeletonShimmerView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        isHidden = true

        thumb.cornerRadius = 8
        line1.cornerRadius = 5
        line2.cornerRadius = 5
        addSubview(thumb)
        addSubview(line1)
        addSubview(line2)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 212),
            heightAnchor.constraint(equalToConstant: 52),

            thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            thumb.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 64),
            thumb.heightAnchor.constraint(equalToConstant: 36),

            line1.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 10),
            line1.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            line1.topAnchor.constraint(equalTo: thumb.topAnchor, constant: 3),
            line1.heightAnchor.constraint(equalToConstant: 10),

            line2.leadingAnchor.constraint(equalTo: line1.leadingAnchor),
            line2.widthAnchor.constraint(equalTo: line1.widthAnchor, multiplier: 0.58),
            line2.topAnchor.constraint(equalTo: line1.bottomAnchor, constant: 8),
            line2.heightAnchor.constraint(equalToConstant: 10)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Grand squelette plein écran des Shorties (bloc portrait + lignes de titre).
final class SkeletonShortiesView: UIView {
    private let thumb = SkeletonShimmerView()
    private let line1 = SkeletonShimmerView()
    private let line2 = SkeletonShimmerView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        backgroundColor = .black

        thumb.cornerRadius = 22
        thumb.forcedDark = true
        line1.cornerRadius = 6
        line1.forcedDark = true
        line2.cornerRadius = 6
        line2.forcedDark = true

        addSubview(thumb)
        addSubview(line1)
        addSubview(line2)

        NSLayoutConstraint.activate([
            thumb.centerXAnchor.constraint(equalTo: centerXAnchor),
            thumb.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -30),
            thumb.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.62),
            thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 16.0 / 9.0),

            line1.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 22),
            line1.centerXAnchor.constraint(equalTo: centerXAnchor),
            line1.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.58),
            line1.heightAnchor.constraint(equalToConstant: 14),

            line2.topAnchor.constraint(equalTo: line1.bottomAnchor, constant: 10),
            line2.centerXAnchor.constraint(equalTo: centerXAnchor),
            line2.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.34),
            line2.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}
