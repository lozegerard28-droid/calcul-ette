//
//  LoadMoreFooterView.swift
//  calcul'ette
//
//  V4.6.26 : pied de liste « charger la suite » pour les grilles à défilement infini
//  (Recherche, Suggestions, Tendances). Trois états :
//    • loading : bloc squelette animé + « Chargement… » ;
//    • idle    : bouton « Charger plus » (relance manuelle garantie si le
//                déclenchement automatique au scroll n'a pas eu lieu) ;
//    • hidden / end : rien (fin de liste ou pas de pagination en cours).
//  Utilisé comme élément supplémentaire (footer) de section de la collection.
//

import UIKit

final class LoadMoreFooterView: UICollectionReusableView {

    static let reuseID = "LoadMoreFooterView"

    enum State: Equatable {
        case hidden
        case loading
        case idle
        case end
    }

    var onTap: (() -> Void)?

    private let loadingStack = UIStackView()
    private let shimmer = SkeletonShimmerView()
    private let loadingLabel = UILabel()
    private let loadButton = UIButton(type: .system)
    private var state: State = .hidden

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        shimmer.translatesAutoresizingMaskIntoConstraints = false
        shimmer.cornerRadius = 17
        shimmer.isHidden = true

        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        loadingLabel.text = "Chargement…"
        loadingLabel.font = .preferredFont(forTextStyle: .subheadline)
        loadingLabel.adjustsFontForContentSizeCategory = true
        loadingLabel.textColor = .secondaryLabel
        loadingLabel.textAlignment = .center
        loadingLabel.numberOfLines = 1

        loadingStack.translatesAutoresizingMaskIntoConstraints = false
        loadingStack.axis = .vertical
        loadingStack.alignment = .center
        loadingStack.spacing = 8
        loadingStack.isUserInteractionEnabled = false
        loadingStack.addArrangedSubview(shimmer)
        loadingStack.addArrangedSubview(loadingLabel)
        loadingStack.isHidden = true
        addSubview(loadingStack)

        var cfg = UIButton.Configuration.filled()
        cfg.title = "Charger plus"
        cfg.image = UIImage(systemName: "arrow.down.circle.fill",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        cfg.imagePadding = 8
        cfg.imagePlacement = .leading
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            return out
        }
        loadButton.configuration = cfg
        loadButton.translatesAutoresizingMaskIntoConstraints = false
        loadButton.isHidden = true
        loadButton.accessibilityLabel = "Charger plus"
        loadButton.addAction(UIAction { [weak self] _ in
            guard let self = self, self.state == .idle else { return }
            ThemeManager.shared.haptic()
            self.onTap?()
        }, for: .touchUpInside)
        addSubview(loadButton)

        NSLayoutConstraint.activate([
            loadingStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            loadingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            shimmer.widthAnchor.constraint(equalToConstant: 190),
            shimmer.heightAnchor.constraint(equalToConstant: 34),
            loadingStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            loadingStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

            loadButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            loadButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            loadButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            loadButton.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            loadButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            loadButton.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            loadButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
        ])
        applyTheme()
        configure(state: .hidden)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { applyTheme() }
    }

    private func applyTheme() {
        let theme = ThemeManager.shared
        var cfg = loadButton.configuration
        cfg?.baseBackgroundColor = theme.accentBackgroundColor
        cfg?.baseForegroundColor = theme.accentForegroundColor
        loadButton.configuration = cfg
        loadingLabel.textColor = IncognitoManager.shared.isActive
            ? ThemeManager.incognitoSecondaryText
            : .secondaryLabel
    }

    func configure(state newState: State) {
        state = newState
        applyTheme()
        switch newState {
        case .hidden, .end:
            loadingStack.isHidden = true
            shimmer.setSkeletonAnimating(false)
            loadButton.isHidden = true
            isAccessibilityElement = false
            accessibilityElements = []
        case .loading:
            loadingStack.isHidden = false
            shimmer.setSkeletonAnimating(true)
            loadButton.isHidden = true
            isAccessibilityElement = true
            accessibilityLabel = "Chargement…"
            accessibilityTraits = .updatesFrequently
        case .idle:
            loadingStack.isHidden = true
            shimmer.setSkeletonAnimating(false)
            loadButton.isHidden = false
            isAccessibilityElement = false
            accessibilityElements = [loadButton]
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onTap = nil
        configure(state: .hidden)
    }
}
