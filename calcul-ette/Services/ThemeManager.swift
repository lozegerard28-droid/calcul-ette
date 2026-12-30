//
//  ThemeManager_V36.swift
//  calcul'ette
//
//  V36: Native theme & haptics manager — supports System/Light/Dark appearance,
//  configurable accent colors from `AppSettings`, and user-toggleable haptics.
//
//  V4.6.19 : Mode incognito — l'interface bascule automatiquement en sombre,
//  l'accent « noir » devient dynamique (noir en clair, blanc en sombre) pour
//  rester lisible dans les deux thèmes, et le fond change complètement.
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

    private let key = "appThemeMode"

    var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            apply()
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        }
    }

    var isDark: Bool {
        switch mode {
        case .dark: return true
        case .light: return false
        case .system: return UITraitCollection.current.userInterfaceStyle == .dark
        }
    }

    /// V4.6.19 : le mode incognito force le thème sombre (sauf si désactivé dans les Réglages).
    var forcesIncognitoDark: Bool {
        IncognitoManager.shared.isActive && AppSettings.shared.incognitoAutoDark
    }

    /// Sombre effectif (thème choisi ou incognito).
    var effectiveIsDark: Bool {
        forcesIncognitoDark || isDark
    }

    /// Fond principal : noir bleuté profond en incognito, fond groupé iOS sinon.
    var backgroundColor: UIColor {
        if IncognitoManager.shared.isActive {
            return UIColor(red: 0.035, green: 0.035, blue: 0.06, alpha: 1.0)
        }
        return .systemGroupedBackground
    }

    /// Cartes / bandeaux : gris très foncé en incognito, carte groupée iOS sinon.
    var cardColor: UIColor {
        if IncognitoManager.shared.isActive {
            return UIColor(red: 0.10, green: 0.10, blue: 0.14, alpha: 1.0)
        }
        return .secondarySystemGroupedBackground
    }

    var labelColor: UIColor { .label }
    var secondaryLabelColor: UIColor { .secondaryLabel }

    /// Accent normal, ou accent « noir » pendant le mode incognito (V4.6.18).
    /// V4.6.19 : en incognito l'accent noir est dynamique — noir en thème clair,
    /// blanc en thème sombre — pour que les icônes restent toujours visibles.
    var accentColor: UIColor {
        if IncognitoManager.shared.usesBlackAccent {
            return .label
        }
        return AppSettings.shared.accentChoice.color
    }

    /// Couleur du texte/des icônes posés SUR un fond d'accent (boutons pleins).
    /// Accent noir en clair → texte blanc ; accent blanc en sombre → texte noir.
    var accentForegroundColor: UIColor {
        if IncognitoManager.shared.usesBlackAccent {
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? .black : .white
            }
        }
        return .white
    }

    /// Couleur de fond des boutons d'accent : noire en clair, blanche en sombre en incognito.
    var accentBackgroundColor: UIColor {
        if IncognitoManager.shared.usesBlackAccent {
            return .label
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
