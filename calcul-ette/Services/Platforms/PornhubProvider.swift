//
//  PornhubProvider.swift
//  calcul'ette
//
//  V5.0.0 : provider Pornhub — enveloppe les services historiques (ModernAPIService,
//  AccountSession) sans régression. La pagination de recherche repose désormais sur
//  le lien « page suivante » réel du site (`<link rel="next">`).
//

import Foundation

final class PornhubProvider: PlatformProvider {

    let platform: PlatformID = .pornhub

    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video> {
        let res = try await ModernAPIService.shared.searchVideosPage(query: query,
                                                                     filters: filters,
                                                                     page: page,
                                                                     explicitURL: nextURL)
        return PlatformPage(items: res.videos, hasMore: res.hasMore, nextURL: res.nextURL)
    }

    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        let res = try await ModernAPIService.shared.fetchFullProfilePage(for: profile,
                                                                          kind: profile.kind,
                                                                          page: page,
                                                                          sort: .recent)
        return PlatformPage(items: res.videos, hasMore: !res.videos.isEmpty, nextURL: nil)
    }

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> PlatformPage<ProfileResult> {
        let found = try await ModernAPIService.shared.searchProfiles(query: query, kind: kind, page: page)
        return PlatformPage(items: found, hasMore: found.count >= 10, nextURL: nil)
    }

    func popularProfiles(kind: ProfileKind, page: Int) async throws -> PlatformPage<ProfileResult> {
        let index: Int
        switch kind {
        case .pornstars: index = 1
        case .models: index = 2
        case .channels: index = 3
        }
        let found = try await ModernAPIService.shared.popularProfiles(kindIndex: index, page: page)
        return PlatformPage(items: found, hasMore: found.count >= 10, nextURL: nil)
    }

    /// Recherche de profils tous types confondus (comportement historique de l'onglet Comptes).
    func searchAllProfiles(query: String, page: Int) async -> [ProfileResult] {
        await ModernAPIService.shared.searchAllProfiles(query: query, page: page)
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        let items = try await ModernAPIService.shared.fetchRecommendationsPage(mode: mode, page: page)
        return PlatformPage(items: items, hasMore: !items.isEmpty && page < 100, nextURL: nil)
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        let resolution = await ModernAPIService.shared.resolveStream(id: video.videoID)
        return resolution.candidates.compactMap { candidate in
            let absolute = candidate.url.absoluteString
            let kind: StreamKind = absolute.lowercased().contains(".m3u8") ? .hls : .mp4
            var headers: [String: String] = [:]
            if !candidate.referer.isEmpty { headers["Referer"] = candidate.referer }
            let quality = candidate.detail.isEmpty ? candidate.source : candidate.detail
            return StreamOption(url: candidate.url, quality: quality, kind: kind, headers: headers)
        }
    }

    func videoDetail(id: String, platformURL: String?) async throws -> Video? {
        try? await ModernAPIService.shared.videoDetail(id: id)
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        await withCheckedContinuation { continuation in
            AccountSession.shared.login(identifier: identifier, password: password) { ok, message in
                if ok {
                    continuation.resume(returning: .success)
                } else {
                    continuation.resume(returning: .failure(message.isEmpty ? "Connexion impossible." : message))
                }
            }
        }
    }

    func logout() {
        AccountSession.shared.logout()
    }

    func isConnected() -> Bool {
        AccountSession.shared.isLoggedIn
    }

    // MARK: - Compte Pornhub (délégation aux API historiques)

    func favoriteVideos(page: Int) async throws -> PlatformPage<Video> {
        guard AccountSession.shared.isLoggedIn else {
            return PlatformPage(items: [], hasMore: false, nextURL: nil)
        }
        let username = await ModernAPIService.shared.ensureUsername()
        guard !username.isEmpty else { return PlatformPage(items: [], hasMore: false, nextURL: nil) }
        let found = try await ModernAPIService.shared.accountVideos(section: .favorites, username: username, page: page)
        return PlatformPage(items: found, hasMore: found.count >= 10, nextURL: nil)
    }

    func watchedHistory(page: Int) async throws -> PlatformPage<Video> {
        guard AccountSession.shared.isLoggedIn else {
            return PlatformPage(items: [], hasMore: false, nextURL: nil)
        }
        let username = await ModernAPIService.shared.ensureUsername()
        guard !username.isEmpty else { return PlatformPage(items: [], hasMore: false, nextURL: nil) }
        let found = try await ModernAPIService.shared.accountVideos(section: .history, username: username, page: page)
        return PlatformPage(items: found, hasMore: found.count >= 10, nextURL: nil)
    }

    func subscriptionProfiles(page: Int) async throws -> PlatformPage<ProfileResult> {
        guard AccountSession.shared.isLoggedIn else {
            return PlatformPage(items: [], hasMore: false, nextURL: nil)
        }
        let username = await ModernAPIService.shared.ensureUsername()
        guard !username.isEmpty else { return PlatformPage(items: [], hasMore: false, nextURL: nil) }
        let found = try await ModernAPIService.shared.accountSubscriptions(username: username, page: page)
        return PlatformPage(items: found, hasMore: found.count >= 10, nextURL: nil)
    }

    func playlists(page: Int) async throws -> [AccountPlaylist] {
        guard AccountSession.shared.isLoggedIn else { return [] }
        let username = await ModernAPIService.shared.ensureUsername()
        guard !username.isEmpty else { return [] }
        return try await ModernAPIService.shared.accountPlaylists(username: username, page: page)
    }
}
