//
//  ProfileCell_V36.swift
//  calcul'ette
//
//  V35: High-sharpness native profile cell with trilinear avatar scaling,
//  subtle accent ring, clean fallback symbol, and reuse-safe cancellation.
//

import UIKit

final class ProfileCell: UICollectionViewCell {
    static let reuseID = "ProfileCell"

    private let containerView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .secondarySystemGroupedBackground
        v.layer.cornerRadius = 16
        v.layer.cornerCurve = .continuous
        v.layer.borderWidth = 0.6
        v.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
        v.clipsToBounds = true
        return v
    }()

    private let avatarView: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.backgroundColor = .tertiarySystemGroupedBackground
        iv.layer.borderWidth = 1.5
        iv.layer.borderColor = ThemeManager.shared.accentColor.withAlphaComponent(0.45).cgColor
        iv.layer.minificationFilter = .trilinear
        iv.layer.magnificationFilter = .linear
        return iv
    }()

    /// V5.0.0 : badge de la plateforme d'origine (coin haut gauche de la carte).
    private let platformBadge: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFit
        iv.isHidden = true
        iv.isUserInteractionEnabled = false
        return iv
    }()

    private let nameLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 2
        l.textAlignment = .center
        l.font = .systemFont(ofSize: 13.5, weight: .semibold)
        l.textColor = .label
        return l
    }()

    private let metaLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 1
        l.textAlignment = .center
        l.font = .systemFont(ofSize: 11, weight: .medium)
        l.textColor = .secondaryLabel
        return l
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(containerView)
        containerView.addSubview(avatarView)
        containerView.addSubview(platformBadge)
        containerView.addSubview(nameLabel)
        containerView.addSubview(metaLabel)

        NSLayoutConstraint.activate([
            containerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            containerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            avatarView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 10),
            avatarView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            avatarView.widthAnchor.constraint(equalTo: containerView.widthAnchor, multiplier: 0.68),
            avatarView.heightAnchor.constraint(equalTo: avatarView.widthAnchor),

            platformBadge.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 7),
            platformBadge.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 7),
            platformBadge.widthAnchor.constraint(equalToConstant: 20),
            platformBadge.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.topAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -6),

            metaLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: containerView.bottomAnchor, constant: -8)
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        avatarView.layer.cornerRadius = avatarView.bounds.width / 2
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarView.cancelImageLoad()
        avatarView.image = nil
        platformBadge.image = nil
        platformBadge.isHidden = true
        nameLabel.text = nil
        metaLabel.text = nil
        contentView.transform = .identity
    }

    /// V4.6.23 : léger enfoncement au toucher.
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
            }
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            applyThemeColors()
        }
    }

    /// V4.6.22 : cartes violettes bordées en incognito, style habituel sinon.
    private func applyThemeColors() {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        containerView.backgroundColor = theme.cardColor
        containerView.layer.cornerRadius = 16
        containerView.layer.borderWidth = incognito ? 1 : 0.6
        containerView.layer.borderColor = theme.cardBorderColor.cgColor
        avatarView.backgroundColor = incognito ? ThemeManager.incognitoCard : .tertiarySystemGroupedBackground
        avatarView.layer.borderWidth = incognito ? 2 : 1.5
        avatarView.layer.borderColor = theme.accentColor.withAlphaComponent(0.5).cgColor
        nameLabel.textColor = incognito ? .white : .label
        metaLabel.textColor = theme.secondaryLabelColor
    }

    func configure(with profile: ProfileResult, kind: ProfileKind) {
        applyThemeColors()
        let showPlatform = AppSettings.shared.multiSiteEnabled || profile.platform != .pornhub
        platformBadge.isHidden = !showPlatform
        platformBadge.image = showPlatform ? PlatformBadgeRenderer.image(for: profile.platform, size: 20) : nil
        nameLabel.text = profile.name
        var meta: [String] = []
        if let c = profile.videoCountText, !c.isEmpty { meta.append(c) }
        if let v = profile.viewsText, !v.isEmpty { meta.append(v) }
        if meta.isEmpty { meta.append(kind.label) }
        metaLabel.text = meta.joined(separator: " · ")

        let symbolName = (kind == .channels) ? "tv.circle.fill" : "person.crop.circle.fill"
        let cfg = UIImage.SymbolConfiguration(pointSize: 34, weight: .regular)
        let placeholder = UIImage(systemName: symbolName, withConfiguration: cfg)?
            .withTintColor(ThemeManager.shared.accentColor.withAlphaComponent(0.75), renderingMode: .alwaysOriginal)

        if let raw = profile.avatarURL, !raw.isEmpty, let url = URL(string: raw) {
            avatarView.contentMode = .scaleAspectFill
            avatarView.setImage(with: url, placeholder: placeholder) { [weak self] img in
                self?.avatarView.contentMode = (img == nil) ? .center : .scaleAspectFill
            }
        } else {
            avatarView.cancelImageLoad()
            avatarView.contentMode = .center
            avatarView.image = placeholder
        }

        accessibilityLabel = profile.name
        accessibilityHint = kind.label
    }
}
