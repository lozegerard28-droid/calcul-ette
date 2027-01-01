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
        // V5.4.0 : uniquement les sites affichés dans les flux (Réglages → Sites partenaires).
        let enabled = PlatformRegistry.shared.feedPlatforms
        // V5.1.0 : filtre par plateforme — uniquement un site activé (sinon tous).
        let platforms: [PlatformID]
        if let chosen = filters.platform, enabled.contains(chosen) {
            platforms = [chosen]
        } else {
            platforms = enabled
        }
        let key = "search|\(query)|\(filtersSignature(filters))"
        return await produceVideoPage(key: key, platforms: platforms, page: page, query: query, filters: filters, mode: nil)
    }

    // MARK: - Recommandations (Accueil / Suggestions / Tendances)

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async -> MultiSourcePage<Video> {
        // V5.4.0 : uniquement les sites affichés dans les flux.
        let platforms = PlatformRegistry.shared.feedPlatforms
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
        // V5.4.0 : uniquement les sites affichés dans les flux.
        let platforms = PlatformRegistry.shared.feedPlatforms
        let key = "profiles|\(query)|\(kind.rawValue)"
        return await produceProfilePage(key: key, platforms: platforms, page: page, query: query, kind: kind, popular: false)
    }

    func popularProfiles(kind: ProfileKind, page: Int) async -> MultiSourcePage<ProfileResult> {
        // V5.4.0 : uniquement les sites affichés dans les flux.
        let platforms = PlatformRegistry.shared.feedPlatforms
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

    private func aggregateVideos(platforms: [PlatformID]? = nil,
                                 page: Int,
                                 _ call: (PlatformProvider, Int) async throws -> PlatformPage<Video>) async -> MultiSourcePage<Video> {
        let platforms = platforms ?? PlatformRegistry.shared.enabledPlatforms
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
