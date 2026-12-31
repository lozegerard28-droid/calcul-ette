//
//  ThemeManager_V36.swift
//  calcul'ette
//
//  V36: Native theme & haptics manager — supports System/Light/Dark appearance,
//  configurable accent colors from `AppSettings`, and user-toggleable haptics.
//
//  V4.6.22 : Mode incognito — identité visuelle propre et toujours sombre :
//  fond noir violacé, cartes violettes bordées, accent violet néon, boutons
//  pleins violets. L'interface incognito ne ressemble plus au thème normal.
//

import UIKit

final class ThemeManager {
    static let shared = ThemeManager()
    private init() {}

    enum Mode: String, CaseIterable {
        case system
        case light
        case dark

        var label: String {
            switch self {
            case .system: return "Système"
            case .light: return "Clair"
            case .dark: return "Sombre"
            }
        }
    }

    // MARK: - Palette incognito (V4.6.22)

    /// Fond principal de l'interface incognito : noir violacé profond.
    static let incognitoBackground = UIColor(red: 0.043, green: 0.027, blue: 0.086, alpha: 1.0)
    /// Cartes et panneaux de l'interface incognito : violet très sombre.
    static let incognitoCard = UIColor(red: 0.106, green: 0.075, blue: 0.184, alpha: 1.0)
    /// Accent violet clair, lisible sur le fond sombre (icônes, titres).
    static let incognitoAccent = UIColor(red: 0.780, green: 0.580, blue: 1.000, alpha: 1.0)
    /// Violet soutenu des boutons pleins (texte blanc par-dessus).
    static let incognitoAccentFill = UIColor(red: 0.470, green: 0.190, blue: 0.940, alpha: 1.0)
    /// Texte secondaire lavande de l'interface incognito.
    static let incognitoSecondaryText = UIColor(red: 0.760, green: 0.700, blue: 0.900, alpha: 1.0)

    private let key = "appThemeMode"

    var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set {
            // V4.6.23 : le thème est verrouillé pendant l'incognito (toujours sombre).
            guard !IncognitoManager.shared.isActive else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            apply()
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        }
    }

    /// V4.6.23 : segments (Account/Search) assortis à l'identité incognito.
    static func styleSegmentedControl(_ control: UISegmentedControl) {
        if IncognitoManager.shared.isActive {
            control.selectedSegmentTintColor = incognitoAccentFill
            control.backgroundColor = incognitoCard
            control.setTitleTextAttributes([.foregroundColor: UIColor.white,
                                            .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
            control.setTitleTextAttributes([.foregroundColor: incognitoSecondaryText,
                                            .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)
        } else {
            control.selectedSegmentTintColor = nil
            control.backgroundColor = nil
            control.setTitleTextAttributes(nil, for: .selected)
            control.setTitleTextAttributes(nil, for: .normal)
        }
    }

    /// Police arrondie (titres, boutons).
    static func roundedFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: d, size: size)
        }
        return base
    }

    var isDark: Bool {
        switch mode {
        case .dark: return true
        case .light: return false
        case .system: return UITraitCollection.current.userInterfaceStyle == .dark
        }
    }

    /// V4.6.22 : l'interface incognito a sa propre identité, toujours en thème sombre
    /// (le thème choisi par l'utilisateur est restauré à la sortie).
    var forcesIncognitoDark: Bool {
        IncognitoManager.shared.isActive
    }

    /// Sombre effectif (thème choisi ou incognito).
    var effectiveIsDark: Bool {
        forcesIncognitoDark || isDark
    }

    /// Fond principal : noir violacé en incognito, fond groupé iOS sinon.
    var backgroundColor: UIColor {
        if IncognitoManager.shared.isActive {
            return Self.incognitoBackground
        }
        return .systemGroupedBackground
    }

    /// Cartes / bandeaux : violet sombre en incognito, carte groupée iOS sinon.
    var cardColor: UIColor {
        if IncognitoManager.shared.isActive {
            return Self.incognitoCard
        }
        return .secondarySystemGroupedBackground
    }

    /// Bordure des cartes : liseré violet en incognito, séparateur discret sinon.
    var cardBorderColor: UIColor {
        if IncognitoManager.shared.isActive {
            return Self.incognitoAccent.withAlphaComponent(0.34)
        }
        return UIColor.separator.withAlphaComponent(0.28)
    }

    var labelColor: UIColor { .label }

    /// Texte secondaire : lavande en incognito, gris système sinon.
    var secondaryLabelColor: UIColor {
        IncognitoManager.shared.isActive ? Self.incognitoSecondaryText : .secondaryLabel
    }

    /// Accent normal, ou accent violet propre à l'incognito (V4.6.22).
    /// Si l'utilisateur coupe l'option dans les Réglages, son accent habituel revient.
    var accentColor: UIColor {
        if IncognitoManager.shared.usesBlackAccent {
            return Self.incognitoAccent
        }
        return AppSettings.shared.accentChoice.color
    }

    /// Couleur du texte/des icônes posés SUR un fond d'accent (boutons pleins).
    var accentForegroundColor: UIColor {
        return .white
    }

    /// Couleur de fond des boutons d'accent : violet soutenu en incognito.
    var accentBackgroundColor: UIColor {
        if IncognitoManager.shared.usesBlackAccent {
            return Self.incognitoAccentFill
        }
        return AppSettings.shared.accentChoice.color
    }

    func apply() {
        var style: UIUserInterfaceStyle
        if forcesIncognitoDark {
            style = .dark
        } else {
            style = mode == .dark ? .dark : (mode == .light ? .light : .unspecified)
        }
        let accent = accentColor
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.tag != 99_036 {
                // Tag 99_036 is reserved for the OLED-dark Apple Calculator window
                window.overrideUserInterfaceStyle = style
                window.tintColor = accent
            }
        }
    }

    func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard AppSettings.shared.hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    func notificationHaptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard AppSettings.shared.hapticsEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    func selectionHaptic() {
        guard AppSettings.shared.hapticsEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
