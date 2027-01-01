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

    /// V5.4.0 : sites affichés dans l'Accueil, les Suggestions, la Recherche et les
    /// Shorties. Un site masqué reste activé pour le compte et l'historique.
    /// Sans autre site affiché, Pornhub reste affiché (jamais de flux vide).
    var feedPlatforms: [PlatformID] {
        let hidden = Set(AppSettings.shared.hiddenFeedPlatforms)
        let visible = enabledPlatforms.filter { !hidden.contains($0.rawValue) }
        return visible.isEmpty ? [.pornhub] : visible
    }

    /// V5.4.0 : vrai si les flux doivent mélanger plusieurs sites (ou un autre site
    /// que Pornhub). Sinon le flux Pornhub historique suffit.
    var usesMixedFeeds: Bool {
        let feeds = feedPlatforms
        return feeds.count > 1 || feeds.first != .pornhub
    }

    /// V5.4.0 : seul Pornhub fournit les Shorties ; nil si Pornhub est masqué des flux.
    var shortiesPlatform: PlatformID? {
        feedPlatforms.contains(.pornhub) ? .pornhub : nil
    }

    /// V5.4.0 : vrai si Pornhub peut être masqué (un autre site activé et affiché existe).
    var canHidePornhubFromFeeds: Bool {
        let hidden = Set(AppSettings.shared.hiddenFeedPlatforms)
        return enabledPlatforms.contains { $0 != .pornhub && !hidden.contains($0.rawValue) }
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
    private static let hiddenFeedPlatformsKey = "v54.hiddenFeedPlatforms"

    /// Option générale « Autres sites » (désactivée par défaut : seule Pornhub est utilisée).
    var multiSiteEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.multiSiteEnabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.multiSiteEnabledKey)
            // V5.4.0 : sans l'option « Autres sites », aucun site n'est masqué des flux.
            let enabled = newValue ? enabledPlatforms : []
            let hidden = normalizedHiddenFeedPlatforms(hiddenFeedPlatforms, enabled: enabled)
            UserDefaults.standard.set(hidden, forKey: Self.hiddenFeedPlatformsKey)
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

    /// V5.4.0 : sites masqués des flux (Accueil, Suggestions, Recherche, Shorties).
    /// Un site masqué reste activé pour le compte, l'historique et les favoris.
    var hiddenFeedPlatforms: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.hiddenFeedPlatformsKey) ?? [] }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.hiddenFeedPlatformsKey)
            notifyPlatformSettingsChanged()
        }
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
        var hidden = hiddenFeedPlatforms
        hidden.removeAll { $0 == platform.rawValue }
        hidden = normalizedHiddenFeedPlatforms(hidden, enabled: multiSiteEnabled ? list : [])
        UserDefaults.standard.set(hidden, forKey: Self.hiddenFeedPlatformsKey)
        notifyPlatformSettingsChanged()
    }

    /// V5.4.0 : affiche ou masque un site dans l'Accueil, les Suggestions, la Recherche
    /// et les Shorties (Pornhub uniquement, seul site qui en propose). Le site masqué
    /// reste activé : connexion, historique, favoris et playlists sont conservés.
    func setPlatform(_ platform: PlatformID, visibleInFeeds: Bool) {
        let enabled = enabledPlatforms
        guard platform == .pornhub || enabled.contains(platform.rawValue) else { return }
        var hidden = hiddenFeedPlatforms
        if visibleInFeeds {
            hidden.removeAll { $0 == platform.rawValue }
        } else {
            if platform == .pornhub {
                guard PlatformRegistry.shared.canHidePornhubFromFeeds else { return }
            }
            if !hidden.contains(platform.rawValue) { hidden.append(platform.rawValue) }
        }
        hidden = normalizedHiddenFeedPlatforms(hidden, enabled: multiSiteEnabled ? enabled : [])
        UserDefaults.standard.set(hidden, forKey: Self.hiddenFeedPlatformsKey)
        notifyPlatformSettingsChanged()
    }

    /// V5.4.0 : garde la liste des sites masqués cohérente : seuls des sites activés
    /// peuvent être masqués, et Pornhub ne reste masqué que si un autre site affiché existe.
    private func normalizedHiddenFeedPlatforms(_ hidden: [String], enabled: [String]) -> [String] {
        var out = hidden.filter { id in
            id == PlatformID.pornhub.rawValue || enabled.contains(id)
        }
        let hasOtherVisible = enabled.contains { !out.contains($0) }
        if !hasOtherVisible {
            out.removeAll { $0 == PlatformID.pornhub.rawValue }
        }
        return out
    }

    func isPlatformVisibleInFeeds(_ platform: PlatformID) -> Bool {
        PlatformRegistry.shared.feedPlatforms.contains(platform)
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
