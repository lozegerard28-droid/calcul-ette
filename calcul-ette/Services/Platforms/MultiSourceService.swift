//
//  MultiSourceService.swift
//  calcul'ette
//
//  V5.0.0 : agrégateur multi-sites. Interroge en parallèle toutes les plateformes
//  affichées (Pornhub + sites actifs, selon les interrupteurs de chaque partie).
//  V5.5.0 : les résultats de tous les sites sont fusionnés et triés par pertinence
//  (correspondance du titre pour une recherche, rang dans le site, note et vues),
//  sans alternance ni égalité entre sites. Un seul site affiché : son ordre est
//  conservé. Un site en échec ne bloque jamais les autres.
//

import Foundation

struct MultiSourcePage<Item> {
    let items: [Item]
    let hasMore: Bool
}

actor MultiSourceService {

    static let shared = MultiSourceService()

    /// V5.5.0 : élément avec son rang dans les résultats de son site (0 = premier).
    private struct RankedVideo {
        let video: Video
        let rank: Int
    }

    private struct VideoSourceState {
        var page = 0
        var nextURL: String? = nil
        var buffer: [RankedVideo] = []
        var exhausted = false
        var consecutiveFailures = 0
    }

    private struct VideoSession {
        var sources: [PlatformID: VideoSourceState] = [:]
        var seen: Set<String> = []
        var signature = ""
    }

    private struct RankedProfile {
        let profile: ProfileResult
        let rank: Int
    }

    private struct ProfileSourceState {
        var page = 0
        var buffer: [RankedProfile] = []
        var exhausted = false
        var consecutiveFailures = 0
    }

    private struct ProfileSession {
        var sources: [PlatformID: ProfileSourceState] = [:]
        var seen: Set<String> = []
        var signature = ""
    }

    private var videoSessions: [String: VideoSession] = [:]
    private var profileSessions: [String: ProfileSession] = [:]
    private let pageSize = 24
    /// V5.6.0 : plafond des sessions conservées (recherches, pages de profils…).
    private let maxSessionsPerKind = 10
    private var videoSessionOrder: [String] = []
    private var profileSessionOrder: [String] = []

    private init() {}

    // MARK: - Purge

    /// Oublie toutes les sessions de pagination (changement de sites, bascule de mode…).
    func resetAllSessions() {
        videoSessions.removeAll()
        profileSessions.removeAll()
        videoSessionOrder.removeAll()
        profileSessionOrder.removeAll()
    }

    /// V5.6.0 : garde au plus `maxSessionsPerKind` sessions vidéo (la plus ancienne est oubliée).
    private func rememberVideoSession(_ key: String) {
        videoSessionOrder.removeAll { $0 == key }
        videoSessionOrder.append(key)
        while videoSessionOrder.count > maxSessionsPerKind {
            let oldest = videoSessionOrder.removeFirst()
            videoSessions.removeValue(forKey: oldest)
        }
    }

    /// V5.6.0 : idem pour les sessions de profils.
    private func rememberProfileSession(_ key: String) {
        profileSessionOrder.removeAll { $0 == key }
        profileSessionOrder.append(key)
        while profileSessionOrder.count > maxSessionsPerKind {
            let oldest = profileSessionOrder.removeFirst()
            profileSessions.removeValue(forKey: oldest)
        }
    }

    // MARK: - Recherche vidéos (tous les sites affichés dans la Recherche)

    func searchVideos(query: String, filters: SearchFilters, page: Int) async -> MultiSourcePage<Video> {
        // V5.5.0 : sites affichés dans la Recherche (Réglages → Sites partenaires).
        let enabled = PlatformRegistry.shared.platforms(for: .search)
        // V5.1.0 : filtre par plateforme — uniquement un site affiché dans la Recherche.
        let platforms: [PlatformID]
        if let chosen = filters.platform, enabled.contains(chosen) {
            platforms = [chosen]
        } else {
            platforms = enabled
        }
        let key = "search|\(query)|\(filtersSignature(filters))"
        return await produceVideoPage(key: key, platforms: platforms, page: page, query: query, filters: filters, mode: nil)
    }

    // MARK: - Recommandations (Accueil / Suggestions)

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, section: FeedSection, page: Int) async -> MultiSourcePage<Video> {
        // V5.5.0 : sites affichés dans cette partie (Accueil ou Suggestions).
        let platforms = PlatformRegistry.shared.platforms(for: section)
        let key = "rec|\(section.rawValue)|\(mode.rawValue)"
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

    /// V5.3.0 : l'historique ne contient QUE les vidéos des sites sur lesquels
    /// l'utilisateur est connecté (sites activés + compte connecté).
    func historyVideos(page: Int) async -> MultiSourcePage<Video> {
        let connected = PlatformRegistry.shared.connectedPlatforms
        guard !connected.isEmpty else { return MultiSourcePage(items: [], hasMore: false) }
        return await aggregateVideos(platforms: connected, page: page) { provider, p in
            try await provider.watchedHistory(page: p)
        }
    }

    func subscriptionProfiles(page: Int) async -> MultiSourcePage<ProfileResult> {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        var results: [PlatformID: PlatformPage<ProfileResult>] = [:]
        // V5.6.0 : tous les sites sont interrogés en parallèle (même si un site échoue).
        await withTaskGroup(of: (PlatformID, PlatformPage<ProfileResult>?).self) { group in
            for platform in platforms {
                let provider = PlatformRegistry.shared.provider(for: platform)
                group.addTask {
                    let res = try? await provider.subscriptionProfiles(page: page)
                    return (platform, res)
                }
            }
            for await (platform, res) in group {
                if let res = res { results[platform] = res }
            }
        }
        var buckets: [[ProfileResult]] = []
        var anyMore = false
        for platform in platforms {
            guard let res = results[platform] else { continue }
            if res.hasMore { anyMore = true }
            if !res.items.isEmpty { buckets.append(res.items) }
        }
        return MultiSourcePage(items: interleave(buckets: buckets), hasMore: anyMore)
    }

    func playlists(page: Int) async -> [AccountPlaylist] {
        let platforms = PlatformRegistry.shared.enabledPlatforms
        var results: [PlatformID: [AccountPlaylist]] = [:]
        // V5.6.0 : tous les sites sont interrogés en parallèle.
        await withTaskGroup(of: (PlatformID, [AccountPlaylist]?).self) { group in
            for platform in platforms {
                let provider = PlatformRegistry.shared.provider(for: platform)
                group.addTask {
                    let res = try? await provider.playlists(page: page)
                    return (platform, res)
                }
            }
            for await (platform, res) in group {
                if let res = res { results[platform] = res }
            }
        }
        var out: [AccountPlaylist] = []
        var seen = Set<String>()
        for platform in platforms {
            guard let lists = results[platform] else { continue }
            for item in lists where seen.insert("\(platform.rawValue):\(item.id)").inserted {
                out.append(item)
            }
        }
        return out
    }

    // MARK: - Profils (mix de tous les sites qui gèrent les profils)

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async -> MultiSourcePage<ProfileResult> {
        // V5.5.0 : sites affichés dans la Recherche.
        let platforms = PlatformRegistry.shared.platforms(for: .search)
        let key = "profiles|\(query)|\(kind.rawValue)"
        return await produceProfilePage(key: key, platforms: platforms, page: page, query: query, kind: kind, popular: false)
    }

    func popularProfiles(kind: ProfileKind, page: Int) async -> MultiSourcePage<ProfileResult> {
        // V5.5.0 : sites affichés dans la Recherche.
        let platforms = PlatformRegistry.shared.platforms(for: .search)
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
        "\(f.category ?? "")|\(f.categoryLabel ?? "")|\(f.sort.rawValue)|\(f.minimumRating)|\(f.minimumDurationMinutes)|\(f.onlyHD)|\(f.platform?.rawValue ?? "")"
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

        // 1) Premier remplissage : une page par site, en parallèle.
        await fetchVideoStates(platforms: platforms,
                               session: &session,
                               fetchesThisCall: &fetchesThisCall,
                               query: query, filters: filters, mode: mode,
                               onlyIfEmpty: true)

        if platforms.count <= 1 {
            // Un seul site affiché : l'ordre exact fourni par le site est conservé.
            while output.count < pageSize && guardRounds < 30 {
                guardRounds += 1
                var added = false
                if let platform = platforms.first, var state = session.sources[platform] {
                    while !state.buffer.isEmpty && output.count < pageSize {
                        let candidate = state.buffer.removeFirst()
                        if session.seen.insert(candidate.video.globalID).inserted {
                            output.append(candidate.video)
                            added = true
                        }
                    }
                    session.sources[platform] = state
                }
                if output.count >= pageSize { break }
                let canFetch = platforms.contains { platform in
                    guard let state = session.sources[platform] else { return false }
                    return !state.exhausted && (fetchesThisCall[platform] ?? 0) < 3
                }
                if !canFetch { break }
                if session.sources.values.allSatisfy({ $0.exhausted || $0.buffer.isEmpty }) {
                    await fetchVideoStates(platforms: platforms,
                                           session: &session, fetchesThisCall: &fetchesThisCall,
                                           query: query, filters: filters, mode: mode, onlyIfEmpty: false)
                } else if !added {
                    break
                }
            }
        } else {
            // V5.5.0 : plusieurs sites → tous les résultats sont fusionnés et triés
            // par pertinence, sans alternance ni égalité entre sites.
            let context = Self.rankingContext(for: mode == nil ? query : "")
            let isRecommendation = mode != nil
            while output.count < pageSize && guardRounds < 40 {
                guardRounds += 1
                pruneSeenVideoBuffers(&session, platforms: platforms)
                let need = pageSize - output.count
                let pooled = platforms.reduce(0) { $0 + (session.sources[$1]?.buffer.count ?? 0) }
                if pooled < need {
                    let needy = platforms.filter { platform in
                        guard let state = session.sources[platform] else { return false }
                        return !state.exhausted && state.buffer.count < need && (fetchesThisCall[platform] ?? 0) < 2
                    }
                    if !needy.isEmpty {
                        await fetchVideoStates(platforms: needy,
                                               session: &session, fetchesThisCall: &fetchesThisCall,
                                               query: query, filters: filters, mode: mode,
                                               onlyIfEmpty: false)
                        continue
                    }
                }
                var candidates: [(platformIndex: Int, item: RankedVideo, score: Double)] = []
                for (pIndex, platform) in platforms.enumerated() {
                    guard let state = session.sources[platform] else { continue }
                    for item in state.buffer {
                        let score = Self.videoScore(item.video, rank: item.rank,
                                                    context: context, isRecommendation: isRecommendation)
                        candidates.append((pIndex, item, score))
                    }
                }
                if candidates.isEmpty { break }
                candidates.sort { a, b in
                    if a.score != b.score { return a.score > b.score }
                    if a.platformIndex != b.platformIndex { return a.platformIndex < b.platformIndex }
                    if a.item.rank != b.item.rank { return a.item.rank < b.item.rank }
                    return a.item.video.videoID < b.item.video.videoID
                }
                let selected = Array(candidates.prefix(need))
                var pickedIDs = Set<String>()
                var pickedByPlatform: [PlatformID: Set<String>] = [:]
                for cand in selected {
                    let video = cand.item.video
                    guard session.seen.insert(video.globalID).inserted else { continue }
                    output.append(video)
                    pickedIDs.insert(video.globalID)
                    pickedByPlatform[platforms[cand.platformIndex], default: []].insert(video.globalID)
                }
                if pickedIDs.isEmpty { break }
                for (platform, ids) in pickedByPlatform {
                    guard var state = session.sources[platform] else { continue }
                    state.buffer.removeAll { ids.contains($0.video.globalID) }
                    session.sources[platform] = state
                }
            }
        }

        videoSessions[key] = session
        rememberVideoSession(key)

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
            if (fetchesThisCall[platform] ?? 0) >= 3 { continue }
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
                let baseRank = max(0, state.page - 1) * pageSize
                let ranked = result.items.enumerated().map { pair in
                    RankedVideo(video: pair.element, rank: baseRank + pair.offset)
                }
                state.buffer.append(contentsOf: ranked)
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

        await fetchProfileStates(platforms: platforms, session: &session, fetchesThisCall: &fetchesThisCall,
                                 query: query, kind: kind, popular: popular, onlyIfEmpty: true)

        if platforms.count <= 1 {
            // Un seul site affiché : l'ordre exact fourni par le site est conservé.
            while output.count < pageSize && guardRounds < 30 {
                guardRounds += 1
                var added = false
                if let platform = platforms.first, var state = session.sources[platform] {
                    while !state.buffer.isEmpty && output.count < pageSize {
                        let candidate = state.buffer.removeFirst()
                        if session.seen.insert(candidate.profile.globalID).inserted {
                            output.append(candidate.profile)
                            added = true
                        }
                    }
                    session.sources[platform] = state
                }
                if output.count >= pageSize { break }
                let canFetch = platforms.contains { platform in
                    guard let state = session.sources[platform] else { return false }
                    return !state.exhausted && (fetchesThisCall[platform] ?? 0) < 3
                }
                if !canFetch { break }
                if session.sources.values.allSatisfy({ $0.exhausted || $0.buffer.isEmpty }) {
                    await fetchProfileStates(platforms: platforms, session: &session, fetchesThisCall: &fetchesThisCall,
                                             query: query, kind: kind, popular: popular, onlyIfEmpty: false)
                } else if !added {
                    break
                }
            }
        } else {
            // V5.5.0 : fusion par pertinence (nom pour une recherche, rang du site sinon).
            let context = Self.rankingContext(for: popular ? "" : query)
            let isSearch = !popular && !context.tokens.isEmpty
            while output.count < pageSize && guardRounds < 40 {
                guardRounds += 1
                for platform in platforms {
                    guard var state = session.sources[platform], !state.buffer.isEmpty else { continue }
                    state.buffer.removeAll { session.seen.contains($0.profile.globalID) }
                    session.sources[platform] = state
                }
                let need = pageSize - output.count
                let pooled = platforms.reduce(0) { $0 + (session.sources[$1]?.buffer.count ?? 0) }
                if pooled < need {
                    let needy = platforms.filter { platform in
                        guard let state = session.sources[platform] else { return false }
                        return !state.exhausted && state.buffer.count < need && (fetchesThisCall[platform] ?? 0) < 2
                    }
                    if !needy.isEmpty {
                        await fetchProfileStates(platforms: needy, session: &session, fetchesThisCall: &fetchesThisCall,
                                                 query: query, kind: kind, popular: popular, onlyIfEmpty: false)
                        continue
                    }
                }
                var candidates: [(platformIndex: Int, item: RankedProfile, score: Double)] = []
                for (pIndex, platform) in platforms.enumerated() {
                    guard let state = session.sources[platform] else { continue }
                    for item in state.buffer {
                        let score = Self.profileScore(item.profile, rank: item.rank,
                                                      context: context, isSearch: isSearch)
                        candidates.append((pIndex, item, score))
                    }
                }
                if candidates.isEmpty { break }
                candidates.sort { a, b in
                    if a.score != b.score { return a.score > b.score }
                    if a.platformIndex != b.platformIndex { return a.platformIndex < b.platformIndex }
                    if a.item.rank != b.item.rank { return a.item.rank < b.item.rank }
                    return a.item.profile.name.localizedCaseInsensitiveCompare(b.item.profile.name) == .orderedAscending
                }
                let selected = Array(candidates.prefix(need))
                var pickedIDs = Set<String>()
                var pickedByPlatform: [PlatformID: Set<String>] = [:]
                for cand in selected {
                    let profile = cand.item.profile
                    guard session.seen.insert(profile.globalID).inserted else { continue }
                    output.append(profile)
                    pickedIDs.insert(profile.globalID)
                    pickedByPlatform[platforms[cand.platformIndex], default: []].insert(profile.globalID)
                }
                if pickedIDs.isEmpty { break }
                for (platform, ids) in pickedByPlatform {
                    guard var state = session.sources[platform] else { continue }
                    state.buffer.removeAll { ids.contains($0.profile.globalID) }
                    session.sources[platform] = state
                }
            }
        }

        profileSessions[key] = session
        rememberProfileSession(key)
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
            if (fetchesThisCall[platform] ?? 0) >= 3 { continue }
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
                let baseRank = max(0, state.page - 1) * pageSize
                let ranked = result.items.enumerated().map { pair in
                    RankedProfile(profile: pair.element, rank: baseRank + pair.offset)
                }
                state.buffer.append(contentsOf: ranked)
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

    // MARK: - Pertinence (V5.5.0 : fusion par pertinence, sans égalité entre sites)

    private struct VideoRankingContext {
        let query: String
        let tokens: [String]
    }

    /// Normalise un texte pour comparer une recherche : minuscules, sans accents,
    /// séparateurs remplacés par une espace.
    private static func normalizedSearchText(_ raw: String) -> String {
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                 locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var out = ""
        out.reserveCapacity(folded.count)
        var lastWasSpace = true
        for ch in folded {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func rankingContext(for rawQuery: String) -> VideoRankingContext {
        let query = normalizedSearchText(rawQuery)
        let tokens = query.split(separator: " ").map(String.init)
        return VideoRankingContext(query: query, tokens: tokens)
    }

    /// Pertinence d'un texte (titre, nom) pour une recherche : expression exacte,
    /// mots de la requête retrouvés (mot entier, début de mot ou début de texte),
    /// mot placé au début.
    private static func textRelevance(_ text: String, context: VideoRankingContext) -> Double {
        guard !context.tokens.isEmpty else { return 0 }
        let normalized = normalizedSearchText(text)
        guard !normalized.isEmpty else { return 0 }
        var score = 0.0
        if !context.query.isEmpty && normalized.contains(context.query) {
            score += 0.70
        }
        let words = normalized.split(separator: " ").map(String.init)
        let wordSet = Set(words)
        var matched = 0
        for token in context.tokens {
            if wordSet.contains(token) {
                matched += 1
            } else if words.contains(where: { $0.hasPrefix(token) || (token.count >= 4 && $0.contains(token)) }) {
                matched += 1
            }
        }
        let coverage = Double(matched) / Double(context.tokens.count)
        score += 0.55 * coverage
        if matched == context.tokens.count {
            score += 0.15
            if let first = words.first, let token = context.tokens.first, first.hasPrefix(token) {
                score += 0.10
            }
        }
        return min(1.0, score)
    }

    /// Note de pertinence d'une vidéo : correspondance du titre pour une recherche,
    /// rang dans le site, note et vues. Indépendante du site d'origine.
    private static func videoScore(_ video: Video, rank: Int, context: VideoRankingContext, isRecommendation: Bool) -> Double {
        let rankScore = 1.0 / (1.0 + 0.06 * Double(max(0, rank)))
        let ratingScore: Double
        if let r = video.rating, r > 0 {
            ratingScore = min(1.0, r > 10 ? r / 100.0 : r / 5.0)
        } else {
            ratingScore = 0
        }
        let viewsScore: Double
        if let v = video.views, v > 0 {
            viewsScore = min(1.0, log10(Double(v) + 1.0) / 7.0)
        } else {
            viewsScore = 0
        }
        if !isRecommendation && !context.tokens.isEmpty {
            let title = textRelevance(video.title ?? "", context: context)
            let uploader = textRelevance(video.uploaderName ?? "", context: context) * 0.8
            let text = max(title, uploader)
            return 0.55 * text + 0.30 * rankScore + 0.08 * ratingScore + 0.07 * viewsScore
        }
        return 0.55 * rankScore + 0.25 * ratingScore + 0.20 * viewsScore
    }

    /// Note de pertinence d'un profil : nom pour une recherche, rang du site sinon.
    private static func profileScore(_ profile: ProfileResult, rank: Int, context: VideoRankingContext, isSearch: Bool) -> Double {
        let rankScore = 1.0 / (1.0 + 0.06 * Double(max(0, rank)))
        guard isSearch else { return rankScore }
        let name = textRelevance(profile.name, context: context)
        return 0.65 * name + 0.35 * rankScore
    }

    private func pruneSeenVideoBuffers(_ session: inout VideoSession, platforms: [PlatformID]) {
        for platform in platforms {
            guard var state = session.sources[platform], !state.buffer.isEmpty else { continue }
            state.buffer.removeAll { session.seen.contains($0.video.globalID) }
            session.sources[platform] = state
        }
    }

    // MARK: - Helpers compte / mélange

    private func aggregateVideos(platforms: [PlatformID]? = nil,
                                 page: Int,
                                 _ call: @escaping (PlatformProvider, Int) async throws -> PlatformPage<Video>) async -> MultiSourcePage<Video> {
        let platforms = platforms ?? PlatformRegistry.shared.enabledPlatforms
        var results: [PlatformID: PlatformPage<Video>] = [:]
        // V5.6.0 : favoris / historique interrogent tous les sites en parallèle (un échec
        // n'empêche pas les autres) ; l'ordre des sites reste celui du registre.
        await withTaskGroup(of: (PlatformID, PlatformPage<Video>?).self) { group in
            for platform in platforms {
                let provider = PlatformRegistry.shared.provider(for: platform)
                group.addTask {
                    let res = try? await call(provider, page)
                    return (platform, res)
                }
            }
            for await (platform, res) in group {
                if let res = res { results[platform] = res }
            }
        }
        var buckets: [[Video]] = []
        var anyMore = false
        for platform in platforms {
            guard let res = results[platform] else { continue }
            if res.hasMore { anyMore = true }
            if !res.items.isEmpty { buckets.append(res.items) }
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

// MARK: - V5.1.0 : ouverture d'une vidéo à partir de son lien

/// Transforme un lien de vidéo collé par l'utilisateur (Pornhub, ThisVid, xVideos,
/// xHamster, RedTube, SpankBang, Eporner) en `Video` lisible dans la fiche vidéo.
enum VideoLinkResolver {

    struct ParsedLink {
        let platform: PlatformID
        let id: String
        let url: String
        let title: String?
    }

    enum ResolveError: LocalizedError {
        case invalidLink
        case disabled(PlatformID)

        var errorDescription: String? {
            switch self {
            case .invalidLink:
                return "Lien non reconnu. Collez le lien d'une vidéo Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang ou Eporner."
            case .disabled(let platform):
                return "\(platform.displayName) n'est pas activé. Activez-le dans Réglages → Sites partenaires."
            }
        }
    }

    /// Analyse un lien collé et reconnaît le site + l'identifiant de la vidéo.
    static func parse(_ raw: String) -> ParsedLink? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            text = "https://" + text
        }
        guard let comps = URLComponents(string: text),
              let rawHost = comps.host?.lowercased() else { return nil }
        var fixed = comps
        fixed.scheme = "https"
        let absolute = fixed.url?.absoluteString ?? text
        let path = comps.path
        let parts = path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        let queryItems = comps.queryItems ?? []

        func matches(_ domain: String) -> Bool {
            rawHost == domain || rawHost.hasSuffix("." + domain)
        }

        func stripTrailingID(_ slug: String) -> String {
            let words = slug.split(separator: "-").map(String.init)
            guard words.count >= 2, let last = words.last,
                  last.rangeOfCharacter(from: .decimalDigits) != nil else { return slug }
            return words.dropLast().joined(separator: "-")
        }

        func pretty(_ slug: String) -> String? {
            let decoded = slug.removingPercentEncoding ?? slug
            let words = decoded.replacingOccurrences(of: "_", with: "-")
                .split(separator: "-")
                .map(String.init)
                .filter { !$0.isEmpty && Int($0) == nil }
            guard !words.isEmpty else { return nil }
            let joined = words.joined(separator: " ")
            guard joined.count >= 2 else { return nil }
            let trimmed = joined.count > 90 ? String(joined.prefix(90)) : joined
            return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
        }

        if matches("pornhub.com") || matches("pornhub.org") || matches("pornhub.net") {
            var key: String?
            for item in queryItems where item.name.lowercased() == "viewkey" {
                key = item.value
                break
            }
            if key == nil,
               let idx = parts.firstIndex(where: { $0.lowercased() == "embed" }),
               idx + 1 < parts.count {
                key = parts[idx + 1]
            }
            guard var value = key?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            value = value.removingPercentEncoding ?? value
            if let cut = value.firstIndex(where: { $0 == "&" || $0 == "#" || $0 == "?" || $0 == "/" }) {
                value = String(value[..<cut])
            }
            guard !value.isEmpty else { return nil }
            return ParsedLink(platform: .pornhub,
                              id: value,
                              url: "https://www.pornhub.com/view_video.php?viewkey=\(value)",
                              title: nil)
        }

        if matches("thisvid.com") {
            guard let idx = parts.firstIndex(where: { $0.lowercased() == "videos" }),
                  idx + 1 < parts.count else { return nil }
            let slug = parts[idx + 1]
            guard !slug.isEmpty else { return nil }
            return ParsedLink(platform: .thisvid,
                              id: slug,
                              url: "https://thisvid.com/videos/\(slug)/",
                              title: pretty(slug))
        }

        if matches("xvideos.com") || matches("xvideos.es") {
            guard let first = parts.first else { return nil }
            let l = first.lowercased()
            var vid = ""
            if l.hasPrefix("video") {
                vid = String(first.dropFirst(5))
                while let f = vid.first, f == "." || f == "-" || f == "_" {
                    vid.removeFirst()
                }
            }
            guard !vid.isEmpty else { return nil }
            let slug = parts.count > 1 ? parts[1] : ""
            return ParsedLink(platform: .xvideos,
                              id: vid,
                              url: absolute,
                              title: pretty(slug))
        }

        if matches("xhamster.com") || matches("xhamster.desi") {
            guard let idx = parts.firstIndex(where: { $0.lowercased() == "videos" }),
                  idx + 1 < parts.count else { return nil }
            let slug = parts[idx + 1]
            guard !slug.isEmpty else { return nil }
            let id = slug.split(separator: "-").last.map(String.init) ?? slug
            return ParsedLink(platform: .xhamster,
                              id: id.isEmpty ? slug : id,
                              url: absolute,
                              title: pretty(stripTrailingID(slug)))
        }

        if matches("redtube.com") {
            guard let value = parts.first(where: { Int($0) != nil }) ?? parts.last,
                  !value.isEmpty else { return nil }
            return ParsedLink(platform: .redtube,
                              id: value,
                              url: absolute,
                              title: nil)
        }

        if matches("spankbang.com") {
            guard !parts.isEmpty else { return nil }
            var id = parts[0]
            if id.lowercased() == "v", parts.count > 1 { id = parts[1] }
            guard !id.isEmpty, id.lowercased() != "video" else { return nil }
            var slug = ""
            if let idx = parts.firstIndex(where: { $0.lowercased() == "video" }),
               idx + 1 < parts.count {
                slug = parts[idx + 1]
            }
            return ParsedLink(platform: .spankbang,
                              id: String(id.prefix(80)),
                              url: absolute,
                              title: pretty(slug))
        }

        if matches("eporner.com") {
            guard let folder = parts.first(where: { $0.lowercased().hasPrefix("video-") }),
                  folder.count > 6 else { return nil }
            let id = String(folder.dropFirst(6))
            var slug = ""
            if let idx = parts.firstIndex(of: folder), idx + 1 < parts.count {
                let next = parts[idx + 1]
                if next.lowercased() != "dload" { slug = next }
            }
            return ParsedLink(platform: .eporner,
                              id: id,
                              url: absolute,
                              title: pretty(slug))
        }

        return nil
    }

    /// Résout un lien collé en vidéo prête à ouvrir (détail Pornhub si disponible).
    static func resolve(_ raw: String) async throws -> Video {
        guard let link = parse(raw) else { throw ResolveError.invalidLink }
        guard PlatformRegistry.shared.isEnabled(link.platform) else {
            throw ResolveError.disabled(link.platform)
        }
        // V5.3.0 : détail réel pour tous les sites (titre, miniature, durée, compte).
        let provider = PlatformRegistry.shared.provider(for: link.platform)
        if let detail = try? await provider.videoDetail(id: link.id, platformURL: link.url) {
            let title = (detail.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty || title == "Vidéo" {
                if let fallback = link.title, !fallback.isEmpty {
                    return Video.platformVideo(platform: link.platform,
                                               id: link.id,
                                               title: fallback,
                                               duration: detail.duration,
                                               views: detail.views,
                                               rating: detail.rating,
                                               thumb: detail.thumb,
                                               pageURL: detail.url ?? link.url,
                                               uploader: detail.uploaderName,
                                               uploaderPath: detail.uploaderPath,
                                               uploaderAvatar: detail.uploaderAvatar)
                }
            }
            return detail
        }
        return Video.platformVideo(platform: link.platform,
                                   id: link.id,
                                   title: link.title ?? "Vidéo",
                                   pageURL: link.url)
    }
}
