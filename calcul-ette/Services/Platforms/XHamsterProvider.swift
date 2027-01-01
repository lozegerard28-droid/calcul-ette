//
//  XHamsterProvider.swift
//  calcul-ette
//
//  V5.0.0 : provider xHamster. Les résultats de recherche sont dans le JSON embarqué
//  `videoThumbProps` (46 vidéos/page, pages 1/2 vérifiées distinctes). Flux HLS extrait
//  de la page vidéo (vérifié : m3u8 HTTP 206). Accueil/tendances : `/best?page=N` et
//  `/?page=N`.
//

import Foundation

final class XHamsterProvider: PlatformProvider {

    let platform: PlatformID = .xhamster
    private let base = "https://xhamster.com"

    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video> {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPage = max(1, page)
        let url: String
        if let nextURL = nextURL, !nextURL.isEmpty {
            url = nextURL
        } else if term.isEmpty {
            url = "\(base)/best?page=\(targetPage)"
        } else {
            url = "\(base)/search/\(platformQueryEncode(term))?page=\(targetPage)"
        }
        let html = try await PlatformHTTPClient.shared.html(url, platform: .xhamster, headers: ["Referer": "\(base)/"])
        var items = parseThumbProps(html: html, page: targetPage)
        if filters.minimumDurationMinutes > 0 {
            items = items.filter { durationMinutes($0.duration) >= filters.minimumDurationMinutes }
        }
        if filters.sort == .longest {
            items.sort { durationMinutes($0.duration) > durationMinutes($1.duration) }
        }
        // V5.6.0 : la page suivante garde le chemin réellement interrogé (/best ou /search).
        let nextBase = term.isEmpty ? "\(base)/best" : "\(base)/search/\(platformQueryEncode(term))"
        let next: String? = items.isEmpty ? nil : "\(nextBase)?page=\(targetPage + 1)"
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        // V5.2.0 : un flux réellement distinct par catégorie (vérifiés : /best/daily,
        // /best/weekly, /best/monthly, /best, /newest et l'accueil paginé).
        let sectionPath: String
        switch mode {
        case .trending: sectionPath = "best/weekly"
        case .topDay: sectionPath = "best/daily"
        case .mostViewed: sectionPath = "best/monthly"
        case .topRated: sectionPath = "best"
        case .recent: sectionPath = "newest"
        case .forYou: sectionPath = ""
        }
        func makeURL(_ p: Int) -> String {
            sectionPath.isEmpty ? "\(base)/?page=\(p)" : "\(base)/\(sectionPath)?page=\(p)"
        }
        let url = makeURL(targetPage)
        let html = try await PlatformHTTPClient.shared.html(url, platform: .xhamster, headers: ["Referer": "\(base)/"])
        let items = parseThumbProps(html: html, page: targetPage, ignorePagingQuery: true)
        let next: String? = items.isEmpty ? nil : makeURL(targetPage + 1)
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
    }

    func videoDetail(id: String, platformURL: String?) async throws -> Video? {
        let pageURL = platformURL ?? "\(base)/videos/\(id)"
        let html = try await PlatformHTTPClient.shared.html(pageURL, platform: .xhamster, headers: ["Referer": "\(base)/"])
        var uploader: String? = nil
        var uploaderPath: String? = nil
        if let block = PlatformHTML.firstCapture("\"author\"\\s*:\\s*(\\{[^{}]*\\})", in: html) {
            uploader = PlatformHTML.firstCapture("\"name\"\\s*:\\s*\"([^\"]+)\"", in: block).map { PlatformHTML.decodeJSONString($0) }
            uploaderPath = PlatformHTML.firstCapture("\"pageURL\"\\s*:\\s*\"([^\"]+)\"", in: block).map { PlatformHTML.decodeJSONString($0) }
        }
        let ogTitle = PlatformHTML.firstCapture("<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,200}?)</h1>", in: html)
        var title = ogTitle.map { PlatformHTML.stripTags($0) } ?? "Vidéo"
        if let r = title.range(of: " | xHamster") { title = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces) }
        let thumb = VideoThumbFix.clean(PlatformHTML.firstCapture("<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"", in: html), platform: .xhamster)
        let duration = PlatformHTML.firstCapture("\"duration\":([0-9]+)", in: html)
            .flatMap { Int($0) }
            .map { PlatformHTML.secondsToDuration($0) }
        guard uploader != nil || title != "Vidéo" else { return nil }
        return Video.platformVideo(platform: .xhamster,
                                   id: id,
                                   title: title.isEmpty ? "Vidéo" : title,
                                   duration: duration,
                                   thumb: thumb,
                                   pageURL: pageURL,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath)
    }

    /// V5.3.0 : la page d'un auteur (/users/…) renvoie vers sa page créateur (/creators/…)
    /// qui porte la liste réelle des vidéos.
    private func resolveCreatorBase(from rawHTML: String, path: String, name: String) -> String? {
        if let link = PlatformHTML.firstCapture("\"link\":\"(https://xhamster\\.com/creators/[^\"]+)\"", in: rawHTML) {
            return PlatformHTML.decodeJSONString(link)
        }
        if let link = PlatformHTML.firstCapture("href=\"(https://xhamster\\.com/creators/[^\"]+)\"", in: rawHTML) {
            return PlatformHTML.decodeJSONString(link)
        }
        if path.contains("/creators/") || path.contains("/channels/") { return path }
        let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
        return "\(base)/creators/\(platformQueryEncode(slug))"
    }

    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        let slug = profile.name.lowercased().replacingOccurrences(of: " ", with: "-")
        let initial = profile.path.isEmpty ? "\(base)/creators/\(platformQueryEncode(slug))" : profile.path

        func paged(_ raw: String, _ target: Int) -> String {
            guard target > 1 else { return raw }
            return raw + (raw.contains("?") ? "&" : "?") + "page=\(target)"
        }

        var basePath = initial
        var html = try await PlatformHTTPClient.shared.html(paged(basePath, targetPage), platform: .xhamster, headers: ["Referer": "\(base)/"])
        var items = parseThumbProps(html: html, page: targetPage, ignorePagingQuery: true)
        if items.isEmpty, let creator = resolveCreatorBase(from: html, path: basePath, name: profile.name), creator != basePath {
            basePath = creator
            if let creatorHTML = try? await PlatformHTTPClient.shared.html(paged(basePath, targetPage), platform: .xhamster, headers: ["Referer": "\(base)/"]) {
                html = creatorHTML
                items = parseThumbProps(html: html, page: targetPage, ignorePagingQuery: true)
            }
        }
        guard !items.isEmpty else { return PlatformPage(items: [], hasMore: false, nextURL: nil) }
        let enriched = items.map { v in
            Video.platformVideo(platform: .xhamster,
                                id: v.videoID,
                                title: v.title ?? "Vidéo",
                                duration: v.duration,
                                views: v.views,
                                rating: v.rating,
                                thumb: v.thumb,
                                pageURL: v.url ?? "\(base)/videos/\(v.videoID)",
                                uploader: v.uploaderName ?? profile.name,
                                uploaderPath: basePath)
        }
        // V5.6.0 : la page suivante est réellement page+1 (et non la page courante).
        let next: String? = targetPage < 100 ? paged(basePath, targetPage + 1) : nil
        return PlatformPage(items: enriched, hasMore: next != nil, nextURL: next)
    }

    /// V5.3.0 : icône, nom et statistiques d'un créateur / d'une chaîne xHamster.
    func profileInfo(profile: ProfileResult) async throws -> PlatformProfileInfo? {
        let slug = profile.name.lowercased().replacingOccurrences(of: " ", with: "-")
        let initial = profile.path.isEmpty ? "\(base)/creators/\(platformQueryEncode(slug))" : profile.path
        var html = try await PlatformHTTPClient.shared.html(initial, platform: .xhamster, headers: ["Referer": "\(base)/"])
        var resolved = initial
        if !initial.contains("/creators/") && !initial.contains("/channels/") {
            if let creator = resolveCreatorBase(from: html, path: initial, name: profile.name), creator != initial,
               let creatorHTML = try? await PlatformHTTPClient.shared.html(creator, platform: .xhamster, headers: ["Referer": "\(base)/"]) {
                html = creatorHTML
                resolved = creator
            }
        }
        // V5.3.0 : bloc JSON du créateur (pornstarTop) ; vide pour une chaîne.
        let infoBlock = PlatformHTML.firstCapture("\"pornstarTop\"\\s*:\\s*(\\{[\\s\\S]{0,900}?\\})\\s*,\"subscribeButtonsProps\"", in: html) ?? ""
        let rawName = PlatformHTML.firstCapture("\"name\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: infoBlock)
            ?? PlatformHTML.firstCapture("<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,160}?)</h1>", in: html)
        var name = rawName.map { PlatformHTML.decodeJSONString(PlatformHTML.stripTags($0)) }
        if let r = name?.range(of: " | xHamster") { name = String(name![..<r.lowerBound]) }
        let avatar = PlatformHTML.firstCapture("\"thumbUrl\"\\s*:\\s*\"([^\"]+)\"", in: infoBlock).map { PlatformHTML.decodeJSONString($0) }
            ?? PlatformHTML.firstCapture("https://[^\"']*xhcdn\\.com/[^\"']*(?:avatar|logo)[^\"']*", in: html)
        let viewsCount = PlatformHTML.firstCapture("\"viewsCount\"\\s*:\\s*([0-9]+)", in: infoBlock).flatMap { Int($0) }
        let videoCount = PlatformHTML.firstCapture("\"videoCount\"\\s*:\\s*([0-9]+)", in: infoBlock).flatMap { Int($0) }
        let subscribers = PlatformHTML.firstCapture("\"subscribeButtonsProps\"[\\s\\S]{0,500}?\"subscribers\"\\s*:\\s*([0-9]+)", in: html).flatMap { Int($0) }
        guard name != nil || avatar != nil || viewsCount != nil || videoCount != nil else { return nil }
        return PlatformProfileInfo(name: name,
                                   avatarURL: avatar,
                                   coverURL: nil,
                                   bioText: nil,
                                   videoCountText: videoCount.map { "\($0)" },
                                   viewsText: viewsCount.flatMap { PlatformHTML.compactCount($0) },
                                   subscribersText: subscribers.flatMap { PlatformHTML.compactCount($0) },
                                   path: resolved,
                                   kind: resolved.contains("/channels/") ? .channels : nil)
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        guard let pageURL = video.url ?? URL(string: "\(base)/videos/\(video.videoID)")?.absoluteString else {
            throw PlatformError.badURL
        }
        var html = try await PlatformHTTPClient.shared.html(pageURL, platform: .xhamster, headers: ["Referer": "\(base)/"])
        html = html.replacingOccurrences(of: "\\/", with: "/")
        var options: [StreamOption] = []
        var seen = Set<String>()
        for raw in PlatformHTML.allCaptures("https?://[^\"'\\s<>]+?\\.m3u8[^\"'\\s<>]*", in: html) {
            let cleaned = PlatformHTML.decodeEntities(raw)
            guard seen.insert(cleaned.lowercased()).inserted, let url = URL(string: cleaned) else { continue }
            options.append(StreamOption(url: url, quality: "HLS", kind: .hls,
                                        headers: ["Referer": pageURL, "Origin": base]))
            if options.count >= 3 { break }
        }
        if options.isEmpty { throw PlatformError.noData }
        return options
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        .failure("Connexion native non disponible pour xHamster. Utilisez la connexion par navigateur.")
    }

    // MARK: - Parsing

    private func parseThumbProps(html: String, page: Int, ignorePagingQuery: Bool = false) -> [Video] {
        guard let arrayJSON = PlatformHTML.jsonArray(after: "\"videoThumbProps\":", in: html),
              let data = arrayJSON.data(using: .utf8),
              let raw = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        var out: [Video] = []
        for entry in raw {
            let idValue: String
            if let number = entry["id"] as? NSNumber {
                idValue = number.stringValue
            } else if let text = entry["id"] as? String {
                idValue = text
            } else {
                continue
            }
            guard !idValue.isEmpty, seen.insert(idValue).inserted else { continue }
            let title = (entry["title"] as? String) ?? "Vidéo"
            let durationSec = (entry["duration"] as? NSNumber)?.intValue
                ?? Int((entry["duration"] as? String) ?? "") ?? 0
            let duration = durationSec > 0 ? PlatformHTML.secondsToDuration(durationSec) : nil
            let views = (entry["views"] as? NSNumber)?.intValue
            var thumb = (entry["thumbURL"] as? String) ?? (entry["imageURL"] as? String)
            if let thumbRaw = thumb, thumbRaw.contains("(w:") {
                // Certaines vignettes contiennent une taille dynamique entre parenthèses :
                // on garde l'URL telle quelle, URLSession la charge très bien.
                thumb = thumbRaw
            }
            var pageURL = (entry["pageURL"] as? String) ?? "\(base)/videos/\(idValue)"
            if pageURL.hasPrefix("/") { pageURL = base + pageURL }
            let thumbURL = PlatformHTML.absoluteURL(thumb, base: base)
            out.append(Video.platformVideo(platform: .xhamster,
                                           id: idValue,
                                           title: PlatformHTML.stripTags(title),
                                           duration: duration,
                                           views: views,
                                           rating: nil,
                                           thumb: thumbURL,
                                           pageURL: pageURL,
                                           uploader: entry["author"] as? String))
        }
        return out
    }

    private func durationMinutes(_ duration: String?) -> Int {
        guard let duration = duration else { return 0 }
        let parts = duration.split(separator: ":").compactMap { Int($0) }
        if parts.count >= 3 { return parts[0] * 60 + parts[1] }
        if parts.count == 2 { return parts[0] }
        return parts.first ?? 0
    }
}
