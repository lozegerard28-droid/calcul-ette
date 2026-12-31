//
//  MultiSourceService.swift
//  calcul'ette
//
//  V5.0.0 : agrégateur multi-sites. Interroge en parallèle toutes les plateformes
//  activées (Pornhub + sites cochés) et fusionne ÉQUITABLEMENT les résultats
//  (round-robin : un élément de chaque site à tour de rôle, pages suivantes
//  complétées au fur et à mesure). Chaque site garde son propre curseur de page et
//  son lien « page suivante ». Un site en échec ne bloque jamais les autres.
//

import Foundation

struct MultiSourcePage<Item> {
    let items: [Item]
    let hasMore: Bool
}

actor MultiSourceService {

    static let shared = MultiSourceService()

    private struct VideoSourceState {
        var page = 0
        var nextURL: String? = nil
        var buffer: [Video] = []
        var exhausted = false
        var consecutiveFailures = 0
    }

    private struct VideoSession {
        var sources: [PlatformID: VideoSourceState] = [:]
        var seen: Set<String> = []
        var signature = ""
        var produced = 0
    }

    private struct ProfileSourceState {
        var page = 0
        var buffer: [ProfileResult] = []
        var exhausted = false
        var consecutiveFailures = 0
    }

    private struct ProfileSession {
        var sources: [PlatformID: ProfileSourceState] = [:]
        var seen: Set<String> = []
        var signature = ""
        var produced = 0
    }

    private var videoSessions: [String: VideoSession] = [:]
    private var profileSessions: [String: ProfileSession] = [:]
    private let pageSize = 24

    private init() {}

    // MARK: - Purge

    /// Oublie toutes les sessions de pagination (changement de sites, bascule de mode…).
    func resetAllSessions() {
        videoSessions.removeAll()
        profileSessions.removeAll()
    }

    // MARK: - Recherche vidéos (mix de tous les sites activés)

    func searchVideos(query: String, filters: SearchFilters, page: Int) async -> MultiSourcePage<Video> {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        let key = "search|\(query)|\(filtersSignature(filters))"
        return await produceVideoPage(key: key, platforms: platforms, page: page, query: query, filters: filters, mode: nil)
    }

    // MARK: - Recommandations (Accueil / Suggestions / Tendances)

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async -> MultiSourcePage<Video> {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        let key = "rec|\(mode.rawValue)"
        return await produceVideoPage(key: key, platforms: platforms, page: page, query: "", filters: SearchFilters(), mode: mode)
    }

    // MARK: - Vidéos d'un profil (plateforme d'origine uniquement)

    func profileVideos(profile: ProfileResult, page: Int) async -> MultiSourcePage<Video> {
        let provider = PlatformRegistry.shared.provider(for: profile.platform)
        do {
            let res = try await provider.profileVideos(profile: profile, page: page)
            return MultiSourcePage(items: res.items, hasMore: res.hasMore)
        } catch {
            return MultiSourcePage(items: [], hasMore: false)
        }
    }

    // MARK: - Flux d'un compte (favoris, historique, abonnements) : tous les sites

    func favoriteVideos(page: Int) async -> MultiSourcePage<Video> {
        await aggregateVideos(page: page) { provider, p in
            try await provider.favoriteVideos(page: p)
        }
    }

    func historyVideos(page: Int) async -> MultiSourcePage<Video> {
        await aggregateVideos(page: page) { provider, p in
            try await provider.watchedHistory(page: p)
        }
    }

    func subscriptionProfiles(page: Int) async -> MultiSourcePage<ProfileResult> {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        var buckets: [[ProfileResult]] = []
        var anyMore = false
        for platform in platforms {
            let provider = PlatformRegistry.shared.provider(for: platform)
            do {
                let res = try await provider.subscriptionProfiles(page: page)
                if res.hasMore { anyMore = true }
                if !res.items.isEmpty { buckets.append(res.items) }
            } catch {
                continue
            }
        }
        return MultiSourcePage(items: interleave(buckets: buckets), hasMore: anyMore)
    }

    func playlists(page: Int) async -> [AccountPlaylist] {
        var out: [AccountPlaylist] = []
        var seen = Set<String>()
        for platform in PlatformRegistry.shared.enabledPlatforms {
            let provider = PlatformRegistry.shared.provider(for: platform)
            if let lists = try? await provider.playlists(page: page) {
                for item in lists where seen.insert("\(platform.rawValue):\(item.id)").inserted {
                    out.append(item)
                }
            }
        }
        return out
    }

    // MARK: - Profils (mix de tous les sites qui gèrent les profils)

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async -> MultiSourcePage<ProfileResult> {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        let key = "profiles|\(query)|\(kind.rawValue)"
        return await produceProfilePage(key: key, platforms: platforms, page: page, query: query, kind: kind, popular: false)
    }

    func popularProfiles(kind: ProfileKind, page: Int) async -> MultiSourcePage<ProfileResult> {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        let key = "popular|\(kind.rawValue)"
        return await produceProfilePage(key: key, platforms: platforms, page: page, query: "", kind: kind, popular: true)
    }

    // MARK: - Lecture

    func fetchStreams(video: Video) async -> [StreamOption] {
        let provider = PlatformRegistry.shared.provider(for: video.platform)
        do {
            let streams = try await provider.fetchStreams(video: video)
            return streams
        } catch {
            return []
        }
    }

    // MARK: - Implémentation vidéos

    private func filtersSignature(_ f: SearchFilters) -> String {
        "\(f.category ?? "")|\(f.categoryLabel ?? "")|\(f.sort.rawValue)|\(f.minimumRating)|\(f.minimumDurationMinutes)|\(f.onlyHD)"
    }

    private func platformSignature(_ platforms: [PlatformID]) -> String {
        platforms.map { $0.rawValue }.joined(separator: ",")
    }

    private func produceVideoPage(key: String,
                                  platforms: [PlatformID],
                                  page: Int,
                                  query: String,
                                  filters: SearchFilters,
                                  mode: ModernAPIService.RecommendationFeedMode?) async -> MultiSourcePage<Video> {
        let sig = platformSignature(platforms)
        var session: VideoSession
        if page <= 1 || videoSessions[key] == nil || videoSessions[key]?.signature != sig {
            session = VideoSession()
            session.signature = sig
            for p in platforms { session.sources[p] = VideoSourceState() }
        } else {
            session = videoSessions[key] ?? VideoSession()
            session.signature = sig
            for p in platforms where session.sources[p] == nil { session.sources[p] = VideoSourceState() }
        }

        var output: [Video] = []
        var fetchesThisCall: [PlatformID: Int] = [:]
        var guardRounds = 0
        let startIndex = session.produced % max(1, platforms.count)

        // 1) Premier remplissage : une page par site, en parallèle.
        await fetchVideoStates(platforms: platforms,
                               session: &session,
                               fetchesThisCall: &fetchesThisCall,
                               query: query, filters: filters, mode: mode,
                               onlyIfEmpty: true)

        while output.count < pageSize && guardRounds < 30 {
            guardRounds += 1
            var addedThisRound = false

            for offset in 0..<platforms.count {
                let idx = (startIndex + offset) % platforms.count
                let platform = platforms[idx]
                guard var state = session.sources[platform] else { continue }
                var chosen: Video?
                while !state.buffer.isEmpty {
                    let candidate = state.buffer.removeFirst()
                    if session.seen.insert(candidate.globalID).inserted {
                        chosen = candidate
                        break
                    }
                }
                session.sources[platform] = state
                if let video = chosen {
                    output.append(video)
                    addedThisRound = true
                    if output.count >= pageSize { break }
                }
            }
            if output.count >= pageSize { break }

            // 2) Remplit les buffers vides des sites qui ont encore des pages.
            let needy = platforms.filter { platform in
                guard let state = session.sources[platform] else { return false }
                return !state.exhausted && state.buffer.isEmpty && (fetchesThisCall[platform] ?? 0) < 2
            }
            if needy.isEmpty {
                if !addedThisRound { break }
                continue
            }
            await fetchVideoStates(platforms: needy,
                                   session: &session,
                                   fetchesThisCall: &fetchesThisCall,
                                   query: query, filters: filters, mode: mode,
                                   onlyIfEmpty: true)
        }

        session.produced += 1
        videoSessions[key] = session

        let remaining: Bool = platforms.contains { platform in
            guard let state = session.sources[platform] else { return false }
            return !state.exhausted || !state.buffer.isEmpty
        }
        return MultiSourcePage(items: output, hasMore: remaining && !output.isEmpty)
    }

    /// Interroge en parallèle les providers demandés et range les résultats dans la session.
    /// (Les états sont copiés avant l'await puis réinjectés : pas de inout à travers un await.)
    private func fetchVideoStates(platforms: [PlatformID],
                                  session: inout VideoSession,
                                  fetchesThisCall: inout [PlatformID: Int],
                                  query: String,
                                  filters: SearchFilters,
                                  mode: ModernAPIService.RecommendationFeedMode?,
                                  onlyIfEmpty: Bool) async {
        struct Request {
            let platform: PlatformID
            let provider: PlatformProvider
            let nextPage: Int
            let nextURL: String?
        }
        var requests: [Request] = []
        for platform in platforms {
            guard var state = session.sources[platform] else { continue }
            if state.exhausted { continue }
            if onlyIfEmpty && !state.buffer.isEmpty { continue }
            if (fetchesThisCall[platform] ?? 0) >= 2 { continue }
            let nextPage = state.page + 1
            if nextPage > 100 {
                state.exhausted = true
                session.sources[platform] = state
                continue
            }
            requests.append(Request(platform: platform,
                                    provider: PlatformRegistry.shared.provider(for: platform),
                                    nextPage: nextPage,
                                    nextURL: state.nextURL))
            fetchesThisCall[platform] = (fetchesThisCall[platform] ?? 0) + 1
        }
        guard !requests.isEmpty else { return }

        var outcomes: [PlatformID: Result<PlatformPage<Video>, Error>] = [:]
        await withTaskGroup(of: (PlatformID, Result<PlatformPage<Video>, Error>).self) { group in
            for request in requests {
                group.addTask {
                    do {
                        let result: PlatformPage<Video>
                        if let mode = mode {
                            result = try await request.provider.recommendations(mode: mode, page: request.nextPage)
                        } else {
                            result = try await request.provider.searchVideos(query: query,
                                                                             filters: filters,
                                                                             page: request.nextPage,
                                                                             nextURL: request.nextURL)
                        }
                        return (request.platform, .success(result))
                    } catch {
                        return (request.platform, .failure(error))
                    }
                }
            }
            for await (platform, outcome) in group {
                outcomes[platform] = outcome
            }
        }

        for (platform, outcome) in outcomes {
            guard var state = session.sources[platform] else { continue }
            switch outcome {
            case .success(let result):
                state.page += 1
                state.nextURL = result.nextURL
                state.buffer.append(contentsOf: result.items)
                state.consecutiveFailures = 0
                if !result.hasMore || result.items.isEmpty {
                    state.exhausted = true
                }
            case .failure:
                state.consecutiveFailures += 1
                // Deux échecs consécutifs : on n'insiste pas (le site ne bloque pas les autres).
                if state.consecutiveFailures >= 2 {
                    state.exhausted = true
                }
            }
            session.sources[platform] = state
        }
    }

    // MARK: - Implémentation profils

    private func produceProfilePage(key: String,
                                    platforms: [PlatformID],
                                    page: Int,
                                    query: String,
                                    kind: ProfileKind,
                                    popular: Bool) async -> MultiSourcePage<ProfileResult> {
        let sig = platformSignature(platforms)
        var session: ProfileSession
        if page <= 1 || profileSessions[key] == nil || profileSessions[key]?.signature != sig {
            session = ProfileSession()
            session.signature = sig
            for p in platforms { session.sources[p] = ProfileSourceState() }
        } else {
            session = profileSessions[key] ?? ProfileSession()
            session.signature = sig
            for p in platforms where session.sources[p] == nil { session.sources[p] = ProfileSourceState() }
        }

        var output: [ProfileResult] = []
        var fetchesThisCall: [PlatformID: Int] = [:]
        var guardRounds = 0
        let startIndex = session.produced % max(1, platforms.count)

        await fetchProfileStates(platforms: platforms, session: &session, fetchesThisCall: &fetchesThisCall,
                                 query: query, kind: kind, popular: popular, onlyIfEmpty: true)

        while output.count < pageSize && guardRounds < 30 {
            guardRounds += 1
            var added = false
            for offset in 0..<platforms.count {
                let idx = (startIndex + offset) % platforms.count
                let platform = platforms[idx]
                guard var state = session.sources[platform] else { continue }
                var chosen: ProfileResult?
                while !state.buffer.isEmpty {
                    let candidate = state.buffer.removeFirst()
                    if session.seen.insert(candidate.globalID).inserted {
                        chosen = candidate
                        break
                    }
                }
                session.sources[platform] = state
                if let profile = chosen {
                    output.append(profile)
                    added = true
                    if output.count >= pageSize { break }
                }
            }
            if output.count >= pageSize { break }
            let needy = platforms.filter { platform in
                guard let state = session.sources[platform] else { return false }
                return !state.exhausted && state.buffer.isEmpty && (fetchesThisCall[platform] ?? 0) < 2
            }
            if needy.isEmpty {
                if !added { break }
                continue
            }
            await fetchProfileStates(platforms: needy, session: &session, fetchesThisCall: &fetchesThisCall,
                                     query: query, kind: kind, popular: popular, onlyIfEmpty: true)
        }

        session.produced += 1
        profileSessions[key] = session
        let remaining = platforms.contains { platform in
            guard let state = session.sources[platform] else { return false }
            return !state.exhausted || !state.buffer.isEmpty
        }
        return MultiSourcePage(items: output, hasMore: remaining && !output.isEmpty)
    }

    private func fetchProfileStates(platforms: [PlatformID],
                                    session: inout ProfileSession,
                                    fetchesThisCall: inout [PlatformID: Int],
                                    query: String,
                                    kind: ProfileKind,
                                    popular: Bool,
                                    onlyIfEmpty: Bool) async {
        struct Request {
            let platform: PlatformID
            let provider: PlatformProvider
            let nextPage: Int
        }
        var requests: [Request] = []
        for platform in platforms {
            guard var state = session.sources[platform] else { continue }
            if state.exhausted { continue }
            if onlyIfEmpty && !state.buffer.isEmpty { continue }
            if (fetchesThisCall[platform] ?? 0) >= 2 { continue }
            let nextPage = state.page + 1
            if nextPage > 100 {
                state.exhausted = true
                session.sources[platform] = state
                continue
            }
            requests.append(Request(platform: platform,
                                    provider: PlatformRegistry.shared.provider(for: platform),
                                    nextPage: nextPage))
            fetchesThisCall[platform] = (fetchesThisCall[platform] ?? 0) + 1
        }
        guard !requests.isEmpty else { return }

        var outcomes: [PlatformID: Result<PlatformPage<ProfileResult>, Error>] = [:]
        await withTaskGroup(of: (PlatformID, Result<PlatformPage<ProfileResult>, Error>).self) { group in
            for request in requests {
                group.addTask {
                    do {
                        let result: PlatformPage<ProfileResult>
                        if popular {
                            result = try await request.provider.popularProfiles(kind: kind, page: request.nextPage)
                        } else {
                            result = try await request.provider.searchProfiles(query: query, kind: kind, page: request.nextPage)
                        }
                        return (request.platform, .success(result))
                    } catch {
                        return (request.platform, .failure(error))
                    }
                }
            }
            for await (platform, outcome) in group {
                outcomes[platform] = outcome
            }
        }

        for (platform, outcome) in outcomes {
            guard var state = session.sources[platform] else { continue }
            switch outcome {
            case .success(let result):
                state.page += 1
                state.buffer.append(contentsOf: result.items)
                state.consecutiveFailures = 0
                if !result.hasMore || result.items.isEmpty {
                    state.exhausted = true
                }
            case .failure:
                state.consecutiveFailures += 1
                if state.consecutiveFailures >= 2 {
                    state.exhausted = true
                }
            }
            session.sources[platform] = state
        }
    }

    // MARK: - Helpers compte / mélange

    private func aggregateVideos(page: Int,
                                 _ call: (PlatformProvider, Int) async throws -> PlatformPage<Video>) async -> MultiSourcePage<Video> {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        var buckets: [[Video]] = []
        var anyMore = false
        for platform in platforms {
            let provider = PlatformRegistry.shared.provider(for: platform)
            do {
                let res = try await call(provider, page)
                if res.hasMore { anyMore = true }
                if !res.items.isEmpty { buckets.append(res.items) }
            } catch {
                continue
            }
        }
        return MultiSourcePage(items: interleave(buckets: buckets), hasMore: anyMore)
    }

    private func interleave<T>(buckets: [[T]]) -> [T] {
        var out: [T] = []
        var index = 0
        var added = true
        while added {
            added = false
            for bucket in buckets {
                if index < bucket.count {
                    out.append(bucket[index])
                    added = true
                }
            }
            index += 1
        }
        return out
    }
}
