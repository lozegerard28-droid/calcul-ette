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
        let next = items.isEmpty ? nil : "\(base)/search/\(platformQueryEncode(term))?page=\(targetPage + 1)"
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
        let title = ogTitle.map { PlatformHTML.stripTags($0) } ?? "Vidéo"
        guard uploader != nil || title != "Vidéo" else { return nil }
        return Video.platformVideo(platform: .xhamster,
                                   id: id,
                                   title: title.isEmpty ? "Vidéo" : title,
                                   pageURL: pageURL,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath)
    }

    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        let basePath = profile.path.isEmpty ? "\(base)/creators/\(platformQueryEncode(profile.name))" : profile.path
        var url = basePath
        if targetPage > 1 { url += (url.contains("?") ? "&" : "?") + "page=\(targetPage)" }
        let html = try await PlatformHTTPClient.shared.html(url, platform: .xhamster, headers: ["Referer": "\(base)/"])
        var items = parseThumbProps(html: html, page: targetPage, ignorePagingQuery: true)
        if items.isEmpty, targetPage == 1, !basePath.contains("/creators/"), !basePath.contains("/channels/") {
            let slug = profile.name.lowercased().replacingOccurrences(of: " ", with: "-")
            let alt = "\(base)/creators/\(platformQueryEncode(slug))"
            if let altHTML = try? await PlatformHTTPClient.shared.html(alt, platform: .xhamster, headers: ["Referer": "\(base)/"]) {
                items = parseThumbProps(html: altHTML, page: targetPage, ignorePagingQuery: true)
            }
        }
        let next: String? = items.isEmpty ? nil : (basePath + (basePath.contains("?") ? "&" : "?") + "page=\(targetPage + 1)")
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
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
