//
//  AppSettings_V36.swift
//  calcul'ette
//
//  V36: Centralized Keychain + UserDefaults settings store:
//    - Keychain-stored numeric app passcode (4–8 digits)
//    - Lock delay, stealth direct-calculator mode, Face ID/Touch ID, multitask privacy blur
//    - Preferred video quality (Auto 720p / 1080p / 720p / 480p), mute on start, PiP, autoplay
//    - Accent color, 16:9 black-bar trimming, thumbnail prefetching, HD-only filter, haptics
//

import UIKit
import Security

extension Notification.Name {
    static let didUpdateAppSettings = Notification.Name("didUpdateAppSettings")
    static let didChangeAccentColor = Notification.Name("didChangeAccentColor")
}

final class AppSettings {
    static let shared = AppSettings()

    // MARK: - Enums

    enum LockDelay: String, CaseIterable {
        case immediately = "immediate"
        case oneMinute = "1m"
        case fiveMinutes = "5m"

        var seconds: TimeInterval {
            switch self {
            case .immediately: return 0
            case .oneMinute: return 60
            case .fiveMinutes: return 300
            }
        }

        var label: String {
            switch self {
            case .immediately: return "À chaque ouverture"
            case .oneMinute: return "Après 1 minute"
            case .fiveMinutes: return "Après 5 minutes"
            }
        }
    }

    enum VideoQuality: String, CaseIterable {
        case auto720 = "auto720"
        case p1080 = "1080"
        case p720 = "720"
        case p480 = "480"

        var targetHeight: Int {
            switch self {
            case .auto720, .p720: return 720
            case .p1080: return 1080
            case .p480: return 480
            }
        }

        var label: String {
            switch self {
            case .auto720: return "Auto (720p recommandé)"
            case .p1080: return "1080p Full HD"
            case .p720: return "720p HD"
            case .p480: return "480p (Économie)"
            }
        }
    }

    enum AccentChoice: String, CaseIterable {
        case orange = "orange"
        case coral = "coral"
        case blue = "blue"
        case purple = "purple"
        case emerald = "emerald"

        var label: String {
            switch self {
            case .orange: return "Orange"
            case .coral: return "Rouge corail"
            case .blue: return "Bleu iOS"
            case .purple: return "Violet"
            case .emerald: return "Émeraude"
            }
        }

        var color: UIColor {
            switch self {
            case .orange: return .systemOrange
            case .coral: return .systemPink
            case .blue: return .systemBlue
            case .purple: return .systemIndigo
            case .emerald: return .systemGreen
            }
        }
    }

    // MARK: - Keys

    private let keychainService = "com.anonymousdev-1.calcul-ette.applock.v36"
    private let keychainAccount = "app_passcode_digits"
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let lockEnabled = "v36.lockEnabled"
        static let lockDelay = "v36.lockDelay"
        static let directCalculatorMode = "v36.directCalculatorMode"
        static let biometricsEnabled = "v36.biometricsEnabled"
        static let privacyBlurInSwitcher = "v36.privacyBlurInSwitcher"
        static let preferredVideoQuality = "v36.preferredVideoQuality"
        static let playbackQuality = "v45.playbackQuality"
        static let startVideosMuted = "v36.startVideosMuted"
        static let allowPictureInPicture = "v36.allowPictureInPicture"
        static let autoPlayOnOpen = "v36.autoPlayOnOpen"
        static let accentChoice = "v36.accentChoice"
        static let trimThumbnailBlackBars = "v36.trimThumbnailBlackBars"
        static let prefetchThumbnails = "v36.prefetchThumbnails"
        static let onlyHDByDefault = "v36.onlyHDByDefault"
        static let hapticsEnabled = "v36.hapticsEnabled"
        // V4.6.18 — Mode incognito (fonctions désactivables/modifiables dans les Réglages)
        static let incognitoAccentBlack = "v4618.incognitoAccentBlack"
        static let incognitoAutoDark = "v4619.incognitoAutoDark"
        static let incognitoHideAccountTab = "v4618.incognitoHideAccountTab"
        static let incognitoHideHistoryBanner = "v4618.incognitoHideHistoryBanner"
        static let incognitoDisableFavorites = "v4618.incognitoDisableFavorites"
        static let incognitoDisablePlaylists = "v4618.incognitoDisablePlaylists"
        static let incognitoDisableSubscriptions = "v4618.incognitoDisableSubscriptions"
        static let incognitoDisableRecording = "v4618.incognitoDisableRecording"
        static let incognitoDisableDownloads = "v4618.incognitoDisableDownloads"
        static let incognitoIconName = "v4618.incognitoIconName"
    }

    private init() {
        registerDefaults()
    }

    private func registerDefaults() {
        defaults.register(defaults: [
            Keys.lockEnabled: false,
            Keys.lockDelay: LockDelay.immediately.rawValue,
            Keys.directCalculatorMode: false,
            Keys.biometricsEnabled: false,
            Keys.privacyBlurInSwitcher: true,
            Keys.preferredVideoQuality: VideoQuality.auto720.rawValue,
            Keys.startVideosMuted: false,
            Keys.allowPictureInPicture: true,
            Keys.autoPlayOnOpen: true,
            Keys.accentChoice: AccentChoice.orange.rawValue,
            Keys.trimThumbnailBlackBars: true,
            Keys.prefetchThumbnails: true,
            Keys.onlyHDByDefault: false,
            Keys.hapticsEnabled: true,
            // V4.6.18 incognito
            Keys.incognitoAccentBlack: true,
            Keys.incognitoAutoDark: true,
            Keys.incognitoHideAccountTab: true,
            Keys.incognitoHideHistoryBanner: true,
            Keys.incognitoDisableFavorites: true,
            Keys.incognitoDisablePlaylists: true,
            Keys.incognitoDisableSubscriptions: true,
            Keys.incognitoDisableRecording: true,
            Keys.incognitoDisableDownloads: true,
            Keys.incognitoIconName: "eye.slash.fill"
        ])
    }

    private func notifyChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        }
    }

    // MARK: - Keychain App Passcode

    var appPasscode: String? {
        if let code = readKeychainPasscode(), !code.isEmpty {
            return code
        }
        return nil
    }

    var isAppLockEnabled: Bool {
        guard defaults.bool(forKey: Keys.lockEnabled),
              let code = appPasscode,
              code.count >= 4 else {
            return false
        }
        return true
    }

    var hasPasscode: Bool {
        isAppLockEnabled
    }

    func setPasscode(_ digits: String) {
        let cleaned = digits.filter { $0.isWholeNumber && $0.isASCII }
        guard cleaned.count >= 4 else { return }
        writeKeychainPasscode(cleaned)
        defaults.set(true, forKey: Keys.lockEnabled)
        UserPreferences.shared.userPin = nil // Never keep plain PIN in UserDefaults
        notifyChanged()
    }

    func clearPasscode() {
        deleteKeychainPasscode()
        defaults.set(false, forKey: Keys.lockEnabled)
        defaults.set(false, forKey: Keys.directCalculatorMode)
        UserPreferences.shared.userPin = nil
        notifyChanged()
    }

    func verifyPasscode(_ candidate: String) -> Bool {
        guard let stored = appPasscode, !stored.isEmpty else { return false }
        return candidate == stored
    }

    private func readKeychainPasscode() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return nil
        }
        return str
    }

    private func writeKeychainPasscode(_ value: String) {
        let data = Data(value.utf8)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(baseQuery as CFDictionary)
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func deleteKeychainPasscode() {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(baseQuery as CFDictionary)
    }

    // MARK: - Lock & Privacy Properties

    var lockDelay: LockDelay {
        get { LockDelay(rawValue: defaults.string(forKey: Keys.lockDelay) ?? "") ?? .immediately }
        set { defaults.set(newValue.rawValue, forKey: Keys.lockDelay); notifyChanged() }
    }

    var directCalculatorStealthMode: Bool {
        get { defaults.bool(forKey: Keys.directCalculatorMode) }
        set { defaults.set(newValue, forKey: Keys.directCalculatorMode); notifyChanged() }
    }

    var biometricsEnabled: Bool {
        get { defaults.bool(forKey: Keys.biometricsEnabled) }
        set { defaults.set(newValue, forKey: Keys.biometricsEnabled); notifyChanged() }
    }

    var privacyBlurInSwitcher: Bool {
        get { defaults.bool(forKey: Keys.privacyBlurInSwitcher) }
        set { defaults.set(newValue, forKey: Keys.privacyBlurInSwitcher); notifyChanged() }
    }

    // MARK: - Playback Properties

    var preferredVideoQuality: VideoQuality {
        get { VideoQuality(rawValue: defaults.string(forKey: Keys.preferredVideoQuality) ?? "") ?? .auto720 }
        set { defaults.set(newValue.rawValue, forKey: Keys.preferredVideoQuality); notifyChanged() }
    }

    /// V4.5.2 : qualité de lecture choisie par appui long sur « Lire » (0 = Auto / ordre d'origine,
    /// sinon 1080 / 720 / 480 : les flux les plus proches de la cible sont essayés en premier).
    var playbackQuality: Int {
        get { defaults.integer(forKey: Keys.playbackQuality) }
        set { defaults.set(newValue, forKey: Keys.playbackQuality); notifyChanged() }
    }

    var startVideosMuted: Bool {
        get { defaults.bool(forKey: Keys.startVideosMuted) }
        set { defaults.set(newValue, forKey: Keys.startVideosMuted); notifyChanged() }
    }

    var allowPictureInPicture: Bool {
        get { defaults.bool(forKey: Keys.allowPictureInPicture) }
        set { defaults.set(newValue, forKey: Keys.allowPictureInPicture); notifyChanged() }
    }

    var autoPlayOnOpen: Bool {
        get { defaults.bool(forKey: Keys.autoPlayOnOpen) }
        set { defaults.set(newValue, forKey: Keys.autoPlayOnOpen); notifyChanged() }
    }

    // MARK: - Appearance, Thumbnails & Content Properties

    var accentChoice: AccentChoice {
        get { AccentChoice(rawValue: defaults.string(forKey: Keys.accentChoice) ?? "") ?? .orange }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.accentChoice)
            ThemeManager.shared.apply()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didChangeAccentColor, object: nil)
            }
            notifyChanged()
        }
    }

    var trimThumbnailBlackBars: Bool {
        get { defaults.bool(forKey: Keys.trimThumbnailBlackBars) }
        set { defaults.set(newValue, forKey: Keys.trimThumbnailBlackBars); notifyChanged() }
    }

    var prefetchThumbnails: Bool {
        get { defaults.bool(forKey: Keys.prefetchThumbnails) }
        set { defaults.set(newValue, forKey: Keys.prefetchThumbnails); notifyChanged() }
    }

    var onlyHDByDefault: Bool {
        get { defaults.bool(forKey: Keys.onlyHDByDefault) }
        set { defaults.set(newValue, forKey: Keys.onlyHDByDefault); notifyChanged() }
    }

    var hapticsEnabled: Bool {
        get { defaults.bool(forKey: Keys.hapticsEnabled) }
        set { defaults.set(newValue, forKey: Keys.hapticsEnabled); notifyChanged() }
    }

    // MARK: - V4.6.18 Incognito — fonctions désactivables/modifiables dans les Réglages

    /// Accent noir pendant le mode incognito.
    var incognitoAccentBlack: Bool {
        get { defaults.bool(forKey: Keys.incognitoAccentBlack) }
        set { defaults.set(newValue, forKey: Keys.incognitoAccentBlack); notifyChanged() }
    }

    /// V4.6.19 : le mode incognito force automatiquement le thème sombre.
    var incognitoAutoDark: Bool {
        get { defaults.bool(forKey: Keys.incognitoAutoDark) }
        set { defaults.set(newValue, forKey: Keys.incognitoAutoDark); notifyChanged() }
    }

    /// Masque l'onglet Compte (favoris/historique/playlists/abonnements) en incognito.
    var incognitoHideAccountTab: Bool {
        get { defaults.bool(forKey: Keys.incognitoHideAccountTab) }
        set { defaults.set(newValue, forKey: Keys.incognitoHideAccountTab); notifyChanged() }
    }

    /// Masque le bandeau historique / hors ligne en incognito.
    var incognitoHideHistoryBanner: Bool {
        get { defaults.bool(forKey: Keys.incognitoHideHistoryBanner) }
        set { defaults.set(newValue, forKey: Keys.incognitoHideHistoryBanner); notifyChanged() }
    }

    var incognitoDisableFavorites: Bool {
        get { defaults.bool(forKey: Keys.incognitoDisableFavorites) }
        set { defaults.set(newValue, forKey: Keys.incognitoDisableFavorites); notifyChanged() }
    }

    var incognitoDisablePlaylists: Bool {
        get { defaults.bool(forKey: Keys.incognitoDisablePlaylists) }
        set { defaults.set(newValue, forKey: Keys.incognitoDisablePlaylists); notifyChanged() }
    }

    var incognitoDisableSubscriptions: Bool {
        get { defaults.bool(forKey: Keys.incognitoDisableSubscriptions) }
        set { defaults.set(newValue, forKey: Keys.incognitoDisableSubscriptions); notifyChanged() }
    }

    /// Enregistrement vidéo (caméra).
    var incognitoDisableRecording: Bool {
        get { defaults.bool(forKey: Keys.incognitoDisableRecording) }
        set { defaults.set(newValue, forKey: Keys.incognitoDisableRecording); notifyChanged() }
    }

    var incognitoDisableDownloads: Bool {
        get { defaults.bool(forKey: Keys.incognitoDisableDownloads) }
        set { defaults.set(newValue, forKey: Keys.incognitoDisableDownloads); notifyChanged() }
    }

    /// Nom du symbole SF (icône) du bouton incognito — personnalisable dans les Réglages.
    var incognitoIconName: String {
        get {
            let stored = defaults.string(forKey: Keys.incognitoIconName) ?? "eye.slash.fill"
            if !stored.isEmpty, UIImage(systemName: stored) != nil { return stored }
            return "eye.slash.fill"
        }
        set { defaults.set(newValue, forKey: Keys.incognitoIconName); notifyChanged() }
    }

    // MARK: - Reset Non-Security Preferences

    func resetPreferencesKeepingPasscode() {
        defaults.set(LockDelay.immediately.rawValue, forKey: Keys.lockDelay)
        defaults.set(false, forKey: Keys.directCalculatorMode)
        defaults.set(false, forKey: Keys.biometricsEnabled)
        defaults.set(true, forKey: Keys.privacyBlurInSwitcher)
        defaults.set(VideoQuality.auto720.rawValue, forKey: Keys.preferredVideoQuality)
        defaults.set(0, forKey: Keys.playbackQuality)
        defaults.set(false, forKey: Keys.startVideosMuted)
        defaults.set(true, forKey: Keys.allowPictureInPicture)
        defaults.set(true, forKey: Keys.autoPlayOnOpen)
        defaults.set(AccentChoice.orange.rawValue, forKey: Keys.accentChoice)
        defaults.set(true, forKey: Keys.trimThumbnailBlackBars)
        defaults.set(true, forKey: Keys.prefetchThumbnails)
        defaults.set(false, forKey: Keys.onlyHDByDefault)
        defaults.set(true, forKey: Keys.hapticsEnabled)
        // V4.6.18 incognito — retour aux défauts
        defaults.set(true, forKey: Keys.incognitoAccentBlack)
        defaults.set(true, forKey: Keys.incognitoAutoDark)
        defaults.set(true, forKey: Keys.incognitoHideAccountTab)
        defaults.set(true, forKey: Keys.incognitoHideHistoryBanner)
        defaults.set(true, forKey: Keys.incognitoDisableFavorites)
        defaults.set(true, forKey: Keys.incognitoDisablePlaylists)
        defaults.set(true, forKey: Keys.incognitoDisableSubscriptions)
        defaults.set(true, forKey: Keys.incognitoDisableRecording)
        defaults.set(true, forKey: Keys.incognitoDisableDownloads)
        defaults.set("eye.slash.fill", forKey: Keys.incognitoIconName)
        ThemeManager.shared.mode = .system
        ThemeManager.shared.apply()
        // V5.6.0 : prévenir les écrans de la couleur d'accent revenue au défaut.
        NotificationCenter.default.post(name: .didChangeAccentColor, object: nil)
        notifyChanged()
    }
}
