//
//  PlatformBadgeView.swift
//  calcul'ette
//
//  V5.0.0 : badge de plateforme (logo/monogramme aux couleurs de marque), réutilisable
//  sur les miniatures de vidéos, les cartes de profils, l'historique, les fiches
//  vidéo/profil et les Réglages. `PlatformBadgeRenderer.image(for:size:)` fournit la
//  même icône en UIImage (pour les cellules ou les composants qui n'utilisent pas de UIView).
//

import UIKit

final class PlatformBadgeView: UIView {

    private let gradientLayer = CAGradientLayer()
    private let label = UILabel()
    private var platform: PlatformID
    private let badgeSize: CGFloat

    init(platform: PlatformID = .pornhub, size: CGFloat = 20) {
        self.platform = platform
        self.badgeSize = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
        layer.insertSublayer(gradientLayer, at: 0)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.isUserInteractionEnabled = false
        addSubview(label)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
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
        self.platform = platform
        let brand = platform.brandColor
        let deep = brand.badgeAdjusted(by: -0.18)
        gradientLayer.colors = [brand.cgColor, deep.cgColor]
        gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        label.text = platform.monogram
        label.font = ThemeManager.roundedFont(size: badgeSize * 0.46, weight: .heavy)
        let fg = brand.badgeReadableForeground
        label.textColor = fg
        layer.borderWidth = max(1, badgeSize * 0.06)
        layer.borderColor = (fg == .white ? UIColor.white.withAlphaComponent(0.35) : UIColor.black.withAlphaComponent(0.18)).cgColor
        layer.cornerRadius = badgeSize * 0.28
        accessibilityLabel = platform.displayName
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
        layer.cornerRadius = bounds.height * 0.28
    }
}

enum PlatformBadgeRenderer {

    private static let cache = NSCache<NSString, UIImage>()

    /// Rend le badge en UIImage (mise en cache mémoire).
    static func image(for platform: PlatformID, size: CGFloat = 18) -> UIImage {
        let key = "\(platform.rawValue)-\(Int(size * UIScreen.main.scale))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let dimension = max(12, size)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: dimension, height: dimension))
        let brand = platform.brandColor
        let deep = brand.badgeAdjusted(by: -0.18)
        let fg = brand.badgeReadableForeground
        let image = renderer.image { ctx in
            let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: dimension * 0.28)
            path.addClip()
            let colors = [brand.cgColor, deep.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient,
                                                 start: CGPoint(x: 0, y: 0),
                                                 end: CGPoint(x: dimension, y: dimension),
                                                 options: [])
            }
            let text = platform.monogram as NSString
            let font = ThemeManager.roundedFont(size: dimension * 0.46, weight: .heavy)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: fg
            ]
            let textSize = text.size(withAttributes: attributes)
            let textRect = CGRect(x: (dimension - textSize.width) / 2,
                                  y: (dimension - textSize.height) / 2,
                                  width: textSize.width,
                                  height: textSize.height)
            text.draw(in: textRect, withAttributes: attributes)
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

private extension UIColor {

    /// Variante plus claire ou plus sombre (même teinte) pour le dégradé du badge.
    func badgeAdjusted(by amount: CGFloat) -> UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 1
        guard getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return self
        }
        let newBrightness = min(max(brightness + amount, 0), 1)
        return UIColor(hue: hue, saturation: saturation, brightness: newBrightness, alpha: alpha)
    }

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
