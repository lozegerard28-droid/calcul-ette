//
//  PlatformBadgeView.swift
//  calcul'ette
//
//  V5.0.1 : badge de plateforme avec le VRAI logo du site, intégré dans l'IPA
//  (images `site_logo_*` du catalogue d'assets, aucune URL). Réutilisable sur les
//  miniatures de vidéos, les cartes de profils, l'historique, les fiches
//  vidéo/profil et les Réglages. `PlatformBadgeRenderer.image(for:size:)` fournit
//  le même logo en UIImage (pour les cellules ou les composants sans UIView).
//  Repli sur un monogramme aux couleurs de marque si une image manque.
//

import UIKit

/// Logos réels des plateformes (catalogue d'assets local, embarqués dans l'app).
enum PlatformLogo {

    struct Style {
        /// Nom de l'imageset dans Assets.xcassets.
        let assetName: String
        /// Couleur du carré arrondi derrière le logo (pour les logos à fond transparent).
        let tileColor: UIColor
        /// Marge intérieure proportionnelle (0 = logo plein cadre).
        let paddingRatio: CGFloat
        /// Couleur et opacité de la fine bordure du badge.
        let borderColor: UIColor
        let borderAlpha: CGFloat
        /// Logo opaque qui remplit tout le carré.
        let isFullBleed: Bool
    }

    static func style(for platform: PlatformID) -> Style {
        switch platform {
        case .pornhub:
            // Logo « Pornhub » officiel (Porn blanc + hub orange), lisible sur fond sombre.
            return Style(assetName: "site_logo_pornhub",
                         tileColor: UIColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1),
                         paddingRatio: 0.10,
                         borderColor: .white, borderAlpha: 0.22, isFullBleed: false)
        case .thisvid:
            // Icône ThisVid : pastille sombre et triangle de lecture rouge.
            return Style(assetName: "site_logo_thisvid",
                         tileColor: UIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1),
                         paddingRatio: 0.03,
                         borderColor: .white, borderAlpha: 0.18, isFullBleed: false)
        case .xvideos:
            // Logo XVideos : X rouge sur fond blanc.
            return Style(assetName: "site_logo_xvideos",
                         tileColor: .white,
                         paddingRatio: 0.12,
                         borderColor: .black, borderAlpha: 0.10, isFullBleed: false)
        case .xhamster:
            // Icône xHamster : hamster blanc sur carré sombre.
            return Style(assetName: "site_logo_xhamster",
                         tileColor: UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1),
                         paddingRatio: 0.0,
                         borderColor: .white, borderAlpha: 0.18, isFullBleed: true)
        case .redtube:
            // Icône RedTube : R/triangle de lecture sur carré rouge.
            return Style(assetName: "site_logo_redtube",
                         tileColor: UIColor(red: 0.75, green: 0.08, blue: 0.10, alpha: 1),
                         paddingRatio: 0.0,
                         borderColor: .white, borderAlpha: 0.18, isFullBleed: true)
        case .spankbang:
            // Logo SpankBang : cœur rose sur fond blanc.
            return Style(assetName: "site_logo_spankbang",
                         tileColor: .white,
                         paddingRatio: 0.09,
                         borderColor: .black, borderAlpha: 0.10, isFullBleed: false)
        case .eporner:
            // Logo Eporner : carré rouge avec le mot-symbole EPORNER.
            return Style(assetName: "site_logo_eporner",
                         tileColor: UIColor(red: 0.64, green: 0.07, blue: 0.10, alpha: 1),
                         paddingRatio: 0.0,
                         borderColor: .white, borderAlpha: 0.18, isFullBleed: true)
        }
    }

    /// Image du logo intégré dans l'IPA (nil si l'asset est indisponible → repli monogramme).
    static func image(for platform: PlatformID) -> UIImage? {
        UIImage(named: style(for: platform).assetName)
    }
}

final class PlatformBadgeView: UIView {

    private let logoView = UIImageView()
    private let label = UILabel()
    private let badgeSize: CGFloat
    private var logoConstraints: [NSLayoutConstraint] = []

    init(platform: PlatformID = .pornhub, size: CGFloat = 20) {
        self.badgeSize = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
        layer.cornerRadius = size * 0.28

        logoView.translatesAutoresizingMaskIntoConstraints = false
        logoView.isUserInteractionEnabled = false
        logoView.contentMode = .scaleAspectFit
        logoView.clipsToBounds = true
        addSubview(logoView)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.isUserInteractionEnabled = false
        label.isHidden = true
        addSubview(label)

        let top = logoView.topAnchor.constraint(equalTo: topAnchor)
        let bottom = logoView.bottomAnchor.constraint(equalTo: bottomAnchor)
        let leading = logoView.leadingAnchor.constraint(equalTo: leadingAnchor)
        let trailing = logoView.trailingAnchor.constraint(equalTo: trailingAnchor)
        logoConstraints = [top, bottom, leading, trailing]

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            top, bottom, leading, trailing,
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2)
        ])
        configure(platform: platform)
        isAccessibilityElement = true
        accessibilityLabel = platform.displayName
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: badgeSize, height: badgeSize) }

    func configure(platform: PlatformID) {
        let style = PlatformLogo.style(for: platform)
        layer.cornerRadius = badgeSize * 0.28
        layer.borderWidth = max(1, badgeSize * 0.05)
        layer.borderColor = style.borderColor.withAlphaComponent(style.borderAlpha).cgColor

        if let logo = PlatformLogo.image(for: platform) {
            // Vrai logo du site, embarqué dans l'IPA.
            logoView.image = logo
            logoView.isHidden = false
            label.isHidden = true
            logoView.contentMode = style.isFullBleed ? .scaleAspectFill : .scaleAspectFit
            let pad = badgeSize * style.paddingRatio
            logoConstraints.forEach { $0.constant = pad }
            backgroundColor = style.tileColor
        } else {
            // Repli : monogramme aux couleurs de marque.
            logoView.image = nil
            logoView.isHidden = true
            label.isHidden = false
            backgroundColor = platform.brandColor
            label.text = platform.monogram
            label.font = ThemeManager.roundedFont(size: badgeSize * 0.46, weight: .heavy)
            label.textColor = platform.brandColor.badgeReadableForeground
            logoConstraints.forEach { $0.constant = 0 }
        }
        accessibilityLabel = platform.displayName
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.28
    }
}

enum PlatformBadgeRenderer {

    private static let cache = NSCache<NSString, UIImage>()

    /// Rend le badge (vrai logo du site) en UIImage, mis en cache mémoire.
    static func image(for platform: PlatformID, size: CGFloat = 18) -> UIImage {
        let scale = UIScreen.main.scale
        let key = "\(platform.rawValue)-logo-\(Int(size * scale))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let dimension = max(12, size)
        let style = PlatformLogo.style(for: platform)
        let logo = PlatformLogo.image(for: platform)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: dimension, height: dimension))
        let image = renderer.image { ctx in
            let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
            let cg = ctx.cgContext
            let cornerRadius = dimension * 0.28
            let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)

            cg.saveGState()
            path.addClip()
            if let logo = logo {
                style.tileColor.setFill()
                cg.fill(rect)
                let inset = dimension * style.paddingRatio
                let box = rect.insetBy(dx: inset, dy: inset)
                let logoSize = logo.size
                guard logoSize.width > 0, logoSize.height > 0 else { cg.restoreGState(); return }
                let ratio = min(box.width / logoSize.width, box.height / logoSize.height)
                let drawSize = CGSize(width: logoSize.width * ratio, height: logoSize.height * ratio)
                let drawRect = CGRect(x: box.midX - drawSize.width / 2,
                                      y: box.midY - drawSize.height / 2,
                                      width: drawSize.width,
                                      height: drawSize.height)
                logo.draw(in: drawRect)
            } else {
                let brand = platform.brandColor
                brand.setFill()
                cg.fill(rect)
                let text = platform.monogram as NSString
                let font = ThemeManager.roundedFont(size: dimension * 0.46, weight: .heavy)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: brand.badgeReadableForeground
                ]
                let textSize = text.size(withAttributes: attributes)
                let textRect = CGRect(x: (dimension - textSize.width) / 2,
                                      y: (dimension - textSize.height) / 2,
                                      width: textSize.width,
                                      height: textSize.height)
                text.draw(in: textRect, withAttributes: attributes)
            }
            cg.restoreGState()

            // Fine bordure pour détacher le badge des miniatures.
            let borderWidth = max(0.75, dimension * 0.045)
            let borderPath = UIBezierPath(roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2),
                                          cornerRadius: max(0, cornerRadius - borderWidth / 2))
            borderPath.lineWidth = borderWidth
            style.borderColor.withAlphaComponent(style.borderAlpha).setStroke()
            borderPath.stroke()
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

private extension UIColor {

    /// Couleur de texte/icône lisible sur cette couleur (blanc ou presque noir).
    var badgeReadableForeground: UIColor {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if !getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            if getWhite(&white, alpha: &a) {
                r = white; g = white; b = white
            }
        }
        func linear(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return luminance > 0.42 ? UIColor(white: 0.07, alpha: 1) : .white
    }
}
