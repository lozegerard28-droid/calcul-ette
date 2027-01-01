//
//  Platform.swift
//  calcul'ette
//
//  V5.0.0 : socle multi-sites. Chaque plateforme intégrée (Pornhub toujours actif,
//  les autres activables dans les Réglages) est décrite ici : identité, couleur de
//  marque, domaine, capacités. Le registre expose les plateformes activées et le
//  provider associé.
//

import UIKit

enum PlatformID: String, Codable, CaseIterable, Hashable {
    case pornhub
    case thisvid
    case xvideos
    case xhamster
    case redtube
    case spankbang
    case eporner

    /// Nom affiché de la plateforme.
    var displayName: String {
        switch self {
        case .pornhub: return "Pornhub"
        case .thisvid: return "ThisVid"
        case .xvideos: return "XVideos"
        case .xhamster: return "xHamster"
        case .redtube: return "RedTube"
        case .spankbang: return "SpankBang"
        case .eporner: return "Eporner"
        }
    }

    /// Monogramme court de secours utilisé par `PlatformBadgeView` si le vrai logo (asset local) est indisponible.
    var monogram: String {
        switch self {
        case .pornhub: return "PH"
        case .thisvid: return "TV"
        case .xvideos: return "XV"
        case .xhamster: return "xH"
        case .redtube: return "RT"
        case .spankbang: return "SB"
        case .eporner: return "EP"
        }
    }

    /// Couleur de marque (badge, accents discrets).
    var brandColor: UIColor {
        switch self {
        case .pornhub: return UIColor(red: 1.00, green: 0.56, blue: 0.00, alpha: 1)
        case .thisvid: return UIColor(red: 0.12, green: 0.49, blue: 0.88, alpha: 1)
        case .xvideos: return UIColor(red: 0.90, green: 0.10, blue: 0.16, alpha: 1)
        case .xhamster: return UIColor(red: 0.95, green: 0.55, blue: 0.13, alpha: 1)
        case .redtube: return UIColor(red: 0.88, green: 0.09, blue: 0.12, alpha: 1)
        case .spankbang: return UIColor(red: 0.11, green: 0.36, blue: 0.48, alpha: 1)
        case .eporner: return UIColor(red: 0.00, green: 0.66, blue: 0.56, alpha: 1)
        }
    }

    /// Domaine principal de la plateforme.
    var host: String {
        switch self {
        case .pornhub: return "www.pornhub.com"
        case .thisvid: return "thisvid.com"
        case .xvideos: return "www.xvideos.com"
        case .xhamster: return "xhamster.com"
        case .redtube: return "www.redtube.com"
        case .spankbang: return "spankbang.com"
        case .eporner: return "www.eporner.com"
        }
    }

    /// Origine HTTPS de la plateforme.
    var baseURL: String { "https://\(host)" }

    /// Site principal (toujours actif, connexion compte native + navigateur).
    var isPrimary: Bool { self == .pornhub }

    /// Connexion native (formulaire dans l'app) disponible pour ce site.
    /// Pornhub : Oui. Les autres sites : connexion par navigateur (WKWebView) uniquement
    /// tant qu'aucun flux natif n'est vérifié.
    var supportsNativeLogin: Bool { self == .pornhub }

    /// La connexion par navigateur est disponible pour tous les sites intégrés.
    var supportsBrowserLogin: Bool { true }

    /// Profils (comptes, chaînes, modèles) : tous les sites intégrés.
    var supportsProfiles: Bool { true }

    /// Favoris distants (compte du site). Pornhub : via le compte existant.
    var supportsRemoteFavorites: Bool { self == .pornhub }

    /// Historique distant (compte du site). Pornhub : via le compte existant.
    var supportsRemoteHistory: Bool { self == .pornhub }

    /// Abonnements distants (compte du site).
    var supportsRemoteSubscriptions: Bool { self == .pornhub }

    /// Lecture des flux vidéo (mp4 / HLS) extraits de la plateforme.
    var supportsStreaming: Bool { true }

    /// V5.5.0 : seul Pornhub propose des Shorties.
    var supportsShorties: Bool { self == .pornhub }
}

/// V5.5.0 : parties de l'app où un site peut être affiché ou masqué séparément.
enum FeedSection: String, CaseIterable {
    case home
    case suggestions
    case search
    case shorties
}

/// Registre central des plateformes : celles qui sont activées et leurs providers.
final class PlatformRegistry {

    static let shared = PlatformRegistry()
    private init() {}

    /// Toutes les plateformes intégrées dans l'ordre d'affichage.
    var allPlatforms: [PlatformID] { PlatformID.allCases }

    /// Plateformes actives : Pornhub toujours en premier, puis les sites cochés dans
    /// les Réglages (uniquement si l'option multi-sites est activée). Sans option,
    /// seule Pornhub est active : le comportement historique est inchangé.
    var enabledPlatforms: [PlatformID] {
        let settings = AppSettings.shared
        guard settings.multiSiteEnabled else { return [.pornhub] }
        let chosen = Set(settings.enabledPlatforms.compactMap { PlatformID(rawValue: $0) })
        return PlatformID.allCases.filter { $0 == .pornhub || chosen.contains($0) }
    }

    /// Sites supplémentaires (hors Pornhub) actuellement activés.
    var extraPlatforms: [PlatformID] { enabledPlatforms.filter { $0 != .pornhub } }

    /// V5.3.0 : sites activés sur lesquels l'utilisateur est connecté (compte du site).
    var connectedPlatforms: [PlatformID] {
        enabledPlatforms.filter { PlatformSessionStore.shared.isConnected($0) }
    }

    /// V5.5.0 : sites affichés dans une partie de l'app (Accueil, Suggestions,
    /// Recherche, Shorties). Chaque partie a sa propre liste de sites masqués.
    /// Seul Pornhub propose des Shorties. Pour l'Accueil, les Suggestions et la
    /// Recherche, au moins un site reste affiché ; pour les Shorties, Pornhub peut
    /// être masqué (la partie est alors vide et affiche un message).
    func platforms(for section: FeedSection) -> [PlatformID] {
        let enabled = enabledPlatforms
        let candidates = enabled.filter { section != .shorties || $0.supportsShorties }
        guard !candidates.isEmpty else { return section == .shorties ? [] : [.pornhub] }
        let hidden = Set(AppSettings.shared.hiddenPlatforms(for: section))
        let visible = candidates.filter { !hidden.contains($0.rawValue) }
        if !visible.isEmpty { return visible }
        if section == .shorties { return [] }
        return [candidates.contains(.pornhub) ? .pornhub : candidates[0]]
    }

    /// V5.5.0 : vrai si la partie doit mélanger plusieurs sites (ou un autre site
    /// que Pornhub). Sinon le flux Pornhub historique suffit.
    func usesMixedFeeds(for section: FeedSection) -> Bool {
        let feeds = platforms(for: section)
        guard let first = feeds.first else { return false }
        return feeds.count > 1 || first != .pornhub
    }

    /// V5.5.0 : seul Pornhub fournit les Shorties ; nil si Pornhub est masqué des Shorties.
    var shortiesPlatform: PlatformID? {
        platforms(for: .shorties).contains(.pornhub) ? .pornhub : nil
    }

    /// V5.5.0 : vrai si le site est affiché dans cette partie.
    func isVisible(_ platform: PlatformID, in section: FeedSection) -> Bool {
        platforms(for: section).contains(platform)
    }

    /// V5.5.0 : vrai si l'interrupteur du site pour cette partie peut être changé.
    /// Un site peut toujours être remasqué ; il ne peut pas être masqué s'il est le
    /// dernier site affiché de l'Accueil, des Suggestions ou de la Recherche.
    func canToggle(_ platform: PlatformID, in section: FeedSection) -> Bool {
        if section == .shorties { return platform.supportsShorties }
        guard isVisible(platform, in: section) else { return true }
        return platforms(for: section).count > 1
    }

    /// Vrai si au moins un site activé a une connexion active.
    var hasAnyConnection: Bool { !connectedPlatforms.isEmpty }

    func isEnabled(_ platform: PlatformID) -> Bool {
        if platform == .pornhub { return true }
        return enabledPlatforms.contains(platform)
    }

    private lazy var providers: [PlatformID: PlatformProvider] = {
        var map: [PlatformID: PlatformProvider] = [
            .pornhub: PornhubProvider(),
            .thisvid: ThisVidProvider(),
            .xvideos: XVideosProvider(),
            .xhamster: XHamsterProvider(),
            .redtube: RedTubeProvider(),
            .spankbang: SpankBangProvider(),
            .eporner: EpornerProvider()
        ]
        return map
    }()

    func provider(for platform: PlatformID) -> PlatformProvider {
        if let existing = providers[platform] { return existing }
        return PornhubProvider()
    }

    /// Providers des plateformes actives, dans l'ordre de `enabledPlatforms`.
    var enabledProviders: [PlatformProvider] {
        enabledPlatforms.map { provider(for: $0) }
    }
}

// MARK: - Réglages multi-sites (AppSettings)

extension AppSettings {

    private static let multiSiteEnabledKey = "v50.multiSiteEnabled"
    private static let enabledPlatformsKey = "v50.enabledPlatforms"
    private static let legacyHiddenFeedPlatformsKey = "v54.hiddenFeedPlatforms"
    private static let hiddenHomePlatformsKey = "v55.hiddenHomePlatforms"
    private static let hiddenSuggestionsPlatformsKey = "v55.hiddenSuggestionsPlatforms"
    private static let hiddenSearchPlatformsKey = "v55.hiddenSearchPlatforms"
    private static let hiddenShortiesPlatformsKey = "v55.hiddenShortiesPlatforms"
    private static let hiddenSectionsMigratedKey = "v55.hiddenFeedSectionsMigrated"
    private static let pornhubRestoredInFeedsKey = "v561.pornhubRestoredInFeeds"

    /// Option générale « Autres sites » (désactivée par défaut : seule Pornhub est utilisée).
    var multiSiteEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.multiSiteEnabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.multiSiteEnabledKey)
            let enabled = newValue ? enabledPlatforms : []
            normalizeAllHiddenPlatforms(enabled: enabled)
            notifyPlatformSettingsChanged()
        }
    }

    /// Identifiants bruts des sites cochés par l'utilisateur (hors Pornhub).
    var enabledPlatforms: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.enabledPlatformsKey) ?? [] }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledPlatformsKey)
            notifyPlatformSettingsChanged()
        }
    }

    /// V5.5.0 : clé des sites masqués pour une partie de l'app.
    private static func hiddenKey(for section: FeedSection) -> String {
        switch section {
        case .home: return hiddenHomePlatformsKey
        case .suggestions: return hiddenSuggestionsPlatformsKey
        case .search: return hiddenSearchPlatformsKey
        case .shorties: return hiddenShortiesPlatformsKey
        }
    }

    /// V5.5.0 : reprend une seule fois les sites masqués de la V5.4.0 (une liste
    /// unique pour toutes les parties) dans les quatre listes par partie.
    private func migrateHiddenSectionsIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.hiddenSectionsMigratedKey) else { return }
        defaults.set(true, forKey: Self.hiddenSectionsMigratedKey)
        // V5.6.1 : ne plus reprendre un masquage de Pornhub (il disparaissait partout).
        let legacy = (defaults.stringArray(forKey: Self.legacyHiddenFeedPlatformsKey) ?? [])
            .filter { $0 != PlatformID.pornhub.rawValue }
        guard !legacy.isEmpty else { return }
        for section in FeedSection.allCases {
            let key = Self.hiddenKey(for: section)
            if defaults.object(forKey: key) == nil {
                defaults.set(legacy, forKey: key)
            }
        }
    }

    /// V5.6.1 : répare les masquages hérités de la V5.4.0/V5.5.0. La migration
    /// recopiait la liste unique « v54.hiddenFeedPlatforms » dans les quatre
    /// parties ; si Pornhub y figurait, il disparaissait partout (Accueil,
    /// Suggestions, Recherche, Shorties). Une seule fois, Pornhub est retiré des
    /// quatre listes de sites masqués ; les autres sites masqués sont conservés.
    private func restorePornhubInFeedsIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.pornhubRestoredInFeedsKey) else { return }
        defaults.set(true, forKey: Self.pornhubRestoredInFeedsKey)
        let pornhub = PlatformID.pornhub.rawValue
        for section in FeedSection.allCases {
            let key = Self.hiddenKey(for: section)
            guard let hidden = defaults.stringArray(forKey: key), hidden.contains(pornhub) else { continue }
            defaults.set(hidden.filter { $0 != pornhub }, forKey: key)
        }
    }

    /// V5.5.0 : sites masqués d'une partie (Accueil, Suggestions, Recherche, Shorties).
    func hiddenPlatforms(for section: FeedSection) -> [String] {
        migrateHiddenSectionsIfNeeded()
        restorePornhubInFeedsIfNeeded()
        return UserDefaults.standard.stringArray(forKey: Self.hiddenKey(for: section)) ?? []
    }

    func setHiddenPlatforms(_ hidden: [String], for section: FeedSection) {
        UserDefaults.standard.set(hidden, forKey: Self.hiddenKey(for: section))
    }

    func isPlatformEnabled(_ platform: PlatformID) -> Bool {
        if platform == .pornhub { return true }
        return enabledPlatforms.contains(platform.rawValue)
    }

    func setPlatform(_ platform: PlatformID, enabled: Bool) {
        guard platform != .pornhub else { return }
        var list = enabledPlatforms
        if enabled {
            if !list.contains(platform.rawValue) { list.append(platform.rawValue) }
        } else {
            list.removeAll { $0 == platform.rawValue }
        }
        UserDefaults.standard.set(list, forKey: Self.enabledPlatformsKey)
        migrateHiddenSectionsIfNeeded()
        for section in FeedSection.allCases {
            var hidden = hiddenPlatforms(for: section)
            hidden.removeAll { $0 == platform.rawValue }
            hidden = normalizedHiddenPlatforms(hidden, enabled: multiSiteEnabled ? list : [], section: section)
            setHiddenPlatforms(hidden, for: section)
        }
        notifyPlatformSettingsChanged()
    }

    /// V5.5.0 : affiche ou masque un site dans une partie précise (Accueil,
    /// Suggestions, Recherche, Shorties/Pornhub uniquement). Le site masqué reste
    /// activé : connexion, historique, favoris et playlists sont conservés.
    func setPlatform(_ platform: PlatformID, visible: Bool, in section: FeedSection) {
        let enabled = multiSiteEnabled ? enabledPlatforms : []
        guard platform == .pornhub || enabled.contains(platform.rawValue) else { return }
        if section == .shorties && !platform.supportsShorties { return }
        migrateHiddenSectionsIfNeeded()
        var hidden = hiddenPlatforms(for: section)
        if visible {
            hidden.removeAll { $0 == platform.rawValue }
        } else {
            guard PlatformRegistry.shared.canToggle(platform, in: section) else { return }
            if !hidden.contains(platform.rawValue) { hidden.append(platform.rawValue) }
        }
        hidden = normalizedHiddenPlatforms(hidden, enabled: enabled, section: section)
        setHiddenPlatforms(hidden, for: section)
        notifyPlatformSettingsChanged()
    }

    /// V5.5.0 : garde la liste cohérente : seuls les sites activés (et concernés)
    /// peuvent être masqués ; pour l'Accueil, les Suggestions et la Recherche, au
    /// moins un site reste affiché. Pour les Shorties, Pornhub peut être masqué
    /// (la partie affiche alors un message).
    private func normalizedHiddenPlatforms(_ hidden: [String], enabled: [String], section: FeedSection) -> [String] {
        let candidates: [String]
        if section == .shorties {
            candidates = [PlatformID.pornhub.rawValue]
        } else {
            candidates = [PlatformID.pornhub.rawValue] + enabled.filter { $0 != PlatformID.pornhub.rawValue }
        }
        var out = hidden.filter { candidates.contains($0) }
        if section != .shorties {
            let remaining = candidates.filter { !out.contains($0) }
            if remaining.isEmpty {
                let keep = candidates.contains(PlatformID.pornhub.rawValue)
                    ? PlatformID.pornhub.rawValue
                    : (candidates.first ?? PlatformID.pornhub.rawValue)
                out.removeAll { $0 == keep }
            }
        }
        return out
    }

    private func normalizeAllHiddenPlatforms(enabled: [String]) {
        migrateHiddenSectionsIfNeeded()
        restorePornhubInFeedsIfNeeded()
        for section in FeedSection.allCases {
            let current = UserDefaults.standard.stringArray(forKey: Self.hiddenKey(for: section)) ?? []
            let normalized = normalizedHiddenPlatforms(current, enabled: enabled, section: section)
            if normalized != current {
                UserDefaults.standard.set(normalized, forKey: Self.hiddenKey(for: section))
            }
        }
    }

    private func notifyPlatformSettingsChanged() {
        Task { await MultiSourceService.shared.resetAllSessions() }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
            NotificationCenter.default.post(name: .platformSettingsDidChange, object: nil)
        }
    }
}

extension Notification.Name {
    /// Émis quand les sites activés changent (Réglages).
    static let platformSettingsDidChange = Notification.Name("purio.platform.v50.settingsDidChange")
}
