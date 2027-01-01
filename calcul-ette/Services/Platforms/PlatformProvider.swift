//
//  PlatformProvider.swift
//  calcul'ette
//
//  V5.0.0 : protocole commun à tous les sites. Chaque provider sait rechercher des
//  vidéos (avec pagination réelle par lien de page), lister les vidéos d'un profil,
//  chercher des profils, fournir des flux de recommandations et extraire les flux
//  vidéo (mp4 / HLS) d'une vidéo. Les méthodes non supportées par un site renvoient
//  une page vide ou une erreur explicite.
//

import Foundation

enum StreamKind: String {
    case hls
    case mp4
}

/// Un flux lisible par AVPlayer (mp4 ou HLS) avec les en-têtes éventuels à joindre.
struct StreamOption {
    let url: URL
    let quality: String
    let kind: StreamKind
    let headers: [String: String]

    init(url: URL, quality: String = "", kind: StreamKind, headers: [String: String] = [:]) {
        self.url = url
        self.quality = quality
        self.kind = kind
        self.headers = headers
    }
}

/// V5.3.0 : nettoyage des adresses de miniatures des sites partenaires.
enum VideoThumbFix {
    static func clean(_ raw: String?, platform: PlatformID) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        s = PlatformHTML.decodeEntities(s)
        if platform == .xvideos {
            s = s.replacingOccurrences(of: "THUMBNUM", with: "1")
        }
        if s.hasPrefix("//") { s = "https:" + s }
        return s.isEmpty ? nil : s
    }
}

/// Une page de résultats d'une plateforme.
struct PlatformPage<T> {
    let items: [T]
    let hasMore: Bool
    /// Lien de la page suivante fourni par le site (le plus fiable pour la pagination).
    let nextURL: String?

    init(items: [T], hasMore: Bool, nextURL: String? = nil) {
        self.items = items
        self.hasMore = hasMore
        self.nextURL = nextURL
    }

    static var empty: PlatformPage<T> { PlatformPage(items: [], hasMore: false, nextURL: nil) }
}

enum PlatformLoginResult {
    case success
    case failure(String)
}

enum PlatformError: LocalizedError {
    case unsupported(String)
    case badURL
    case noData
    case http(Int)
    case parsing

    var errorDescription: String? {
        switch self {
        case .unsupported(let message): return message
        case .badURL: return "Adresse de la plateforme invalide."
        case .noData: return "Réponse vide de la plateforme."
        case .http(let code): return "La plateforme a répondu HTTP \(code)."
        case .parsing: return "Impossible de lire la réponse de la plateforme."
        }
    }
}

/// V5.3.0 : informations enrichies d'un profil de site partenaire (icône, nom,
/// bannière, biographie, statistiques).
struct PlatformProfileInfo {
    var name: String?
    var avatarURL: String?
    var coverURL: String?
    var bioText: String?
    var videoCountText: String?
    var viewsText: String?
    var subscribersText: String?
    var path: String?
    var kind: ProfileKind?
}

protocol PlatformProvider: AnyObject {
    var platform: PlatformID { get }

    // MARK: Recherche / navigation

    /// Recherche de vidéos. `nextURL` est le lien de page suivante renvoyé par la page
    /// précédente (ou nil pour la première page).
    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video>

    /// Vidéos d'un profil (page 1, 2, ...).
    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video>

    /// Recherche de profils (stars, modèles, chaînes).
    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> PlatformPage<ProfileResult>

    /// Annuaire des profils populaires.
    func popularProfiles(kind: ProfileKind, page: Int) async throws -> PlatformPage<ProfileResult>

    /// V5.3.0 : détail d'un profil (icône, nom, statistiques) lu sur sa page publique.
    func profileInfo(profile: ProfileResult) async throws -> PlatformProfileInfo?

    /// Flux de recommandations (Accueil / Suggestions / Tendances).
    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video>

    // MARK: Lecture

    /// Extrait les flux vidéo (mp4 / HLS) d'une vidéo.
    func fetchStreams(video: Video) async throws -> [StreamOption]

    /// Détail / rafraîchissement d'une vidéo (titre, durée, vignette, etc.).
    func videoDetail(id: String, platformURL: String?) async throws -> Video?

    // MARK: Compte (optionnel selon la plateforme)

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult
    func logout()
    func isConnected() -> Bool

    /// Favoris du compte (si le site les expose).
    func favoriteVideos(page: Int) async throws -> PlatformPage<Video>

    /// Historique distant du compte (si le site l'expose).
    func watchedHistory(page: Int) async throws -> PlatformPage<Video>

    /// Abonnements du compte (si le site les expose).
    func subscriptionProfiles(page: Int) async throws -> PlatformPage<ProfileResult>

    /// Playlists du compte (si le site les expose).
    func playlists(page: Int) async throws -> [AccountPlaylist]
}

// MARK: - Implémentations par défaut

extension PlatformProvider {

    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        throw PlatformError.unsupported("Les vidéos de profil ne sont pas disponibles pour \(platform.displayName).")
    }

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> PlatformPage<ProfileResult> {
        PlatformPage<ProfileResult>(items: [], hasMore: false, nextURL: nil)
    }

    func popularProfiles(kind: ProfileKind, page: Int) async throws -> PlatformPage<ProfileResult> {
        PlatformPage<ProfileResult>(items: [], hasMore: false, nextURL: nil)
    }

    func profileInfo(profile: ProfileResult) async throws -> PlatformProfileInfo? {
        nil
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        PlatformPage<Video>(items: [], hasMore: false, nextURL: nil)
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        throw PlatformError.unsupported("La lecture n'est pas disponible pour \(platform.displayName).")
    }

    func videoDetail(id: String, platformURL: String?) async throws -> Video? {
        nil
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        if platform.supportsNativeLogin {
            return .failure("Connexion native indisponible pour le moment.")
        }
        return .failure("Connexion native non disponible pour \(platform.displayName). Utilisez la connexion par navigateur.")
    }

    func logout() {}

    func isConnected() -> Bool {
        PlatformSessionStore.shared.isConnected(platform)
    }

    func favoriteVideos(page: Int) async throws -> PlatformPage<Video> {
        PlatformPage<Video>(items: [], hasMore: false, nextURL: nil)
    }

    func watchedHistory(page: Int) async throws -> PlatformPage<Video> {
        PlatformPage<Video>(items: [], hasMore: false, nextURL: nil)
    }

    func subscriptionProfiles(page: Int) async throws -> PlatformPage<ProfileResult> {
        PlatformPage<ProfileResult>(items: [], hasMore: false, nextURL: nil)
    }

    func playlists(page: Int) async throws -> [AccountPlaylist] {
        []
    }
}
