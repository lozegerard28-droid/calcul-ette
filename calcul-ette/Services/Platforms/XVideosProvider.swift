//
//  XVideosProvider.swift
//  calcul-ette
//
//  V5.0.0 : provider XVideos (HTML mobile). Recherche `/?k=...&p=N` (pages 1, 2, 3
//  vérifiées distinctes : 27 vidéos/page), accueil `/?p=N`, flux mp4 360p/240p et
//  HLS extraits de `html5player` (vérifiés : mp4 206, HLS 206).
//

import Foundation

final class XVideosProvider: PlatformProvider {

    let platform: PlatformID = .xvideos
    private let base = "https://www.xvideos.com"

    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video> {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: String
        if let nextURL = nextURL, !nextURL.isEmpty {
            url = nextURL
        } else if !term.isEmpty {
            url = "\(base)/?k=\(platformQueryEncode(term))&p=\(max(1, page))"
        } else {
            url = "\(base)/?p=\(max(1, page))"
        }
        let html = try await PlatformHTTPClient.shared.html(url, platform: .xvideos, headers: ["Referer": "\(base)/"])
        var items = parseList(html: html, term: term)
        if filters.minimumDurationMinutes > 0 {
            items = items.filter { durationMinutes($0.duration) >= filters.minimumDurationMinutes }
        }
        if filters.sort == .longest {
            items.sort { durationMinutes($0.duration) > durationMinutes($1.duration) }
        }
        let next = nextPageLink(in: html, page: page, term: term)
        return PlatformPage(items: items, hasMore: next != nil, nextURL: next)
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        // V5.2.0 : un flux distinct par catégorie (Tendances ≠ Top du jour).
        switch mode {
        case .trending, .topRated:
            // « Best of » du mois : pas de pagination côté XVideos.
            if targetPage > 1 { return PlatformPage(items: [], hasMore: false, nextURL: nil) }
            let html = try await PlatformHTTPClient.shared.html("\(base)/best", platform: .xvideos, headers: ["Referer": "\(base)/"])
            let items = parseList(html: html, term: "")
            return PlatformPage(items: items, hasMore: false, nextURL: nil)
        case .recent:
            let url = "\(base)/new/\(targetPage)"
            let html = try await PlatformHTTPClient.shared.html(url, platform: .xvideos, headers: ["Referer": "\(base)/"])
            let items = parseList(html: html, term: "")
            let next: String? = items.isEmpty ? nil : "\(base)/new/\(targetPage + 1)"
            return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
        default:
            // Accueil (Pour toi / Top du jour / Populaires), paginé.
            let url = "\(base)/?p=\(targetPage)"
            let html = try await PlatformHTTPClient.shared.html(url, platform: .xvideos, headers: ["Referer": "\(base)/"])
            let items = parseList(html: html, term: "")
            let next: String? = items.count >= 20 && targetPage < 100 ? "\(base)/?p=\(targetPage + 1)" : nil
            return PlatformPage(items: items, hasMore: next != nil, nextURL: next)
        }
    }

    func videoDetail(id: String, platformURL: String?) async throws -> Video? {
        let pageURL = platformURL ?? "\(base)/video.\(id)/"
        let html = try await PlatformHTTPClient.shared.html(pageURL, platform: .xvideos, headers: ["Referer": "\(base)/"])
        let uploaderRaw = PlatformHTML.firstCapture("\"uploader\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: html)
        let uploader = uploaderRaw.map { PlatformHTML.decodeJSONString($0) }
        let titleRaw = PlatformHTML.firstCapture("\"video_title\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: html)
        let title = titleRaw.map { PlatformHTML.decodeJSONString($0) }
        let uploaderURLRaw = PlatformHTML.firstCapture("\"uploader_url\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: html)
            .map { PlatformHTML.decodeJSONString($0) }
        let uploaderPath = uploaderURLRaw.map { raw -> String in
            if raw.hasPrefix("http") { return raw }
            return base + (raw.hasPrefix("/") ? raw : "/" + raw)
        }
        guard uploader != nil || title != nil else { return nil }
        return Video.platformVideo(platform: .xvideos,
                                   id: id,
                                   title: title ?? "Vidéo",
                                   pageURL: pageURL,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath)
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        let pageURL = video.url ?? "\(base)/video.\(video.videoID)/"
        var html = try await PlatformHTTPClient.shared.html(pageURL, platform: .xvideos, headers: ["Referer": "\(base)/"])
        html = html.replacingOccurrences(of: "\\/", with: "/")
        var options: [StreamOption] = []
        var seen = Set<String>()
        func add(_ raw: String?, quality: String, kind: StreamKind) {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }
            let cleaned = PlatformHTML.decodeEntities(raw)
            guard seen.insert(cleaned.lowercased()).inserted, let url = URL(string: cleaned) else { return }
            options.append(StreamOption(url: url, quality: quality, kind: kind,
                                        headers: ["Referer": pageURL]))
        }
        if let hls = PlatformHTML.firstCapture("setVideoHLS\\('([^']+)'\\)", in: html) {
            add(hls, quality: "HLS", kind: .hls)
        }
        if let high = PlatformHTML.firstCapture("setVideoUrlHigh\\('([^']+)'\\)", in: html) {
            add(high, quality: "360p", kind: .mp4)
        }
        if let low = PlatformHTML.firstCapture("setVideoUrlLow\\('([^']+)'\\)", in: html) {
            add(low, quality: "240p", kind: .mp4)
        }
        if let hls = PlatformHTML.firstCapture("https?://[^\"'\\s<>]+?\\.m3u8[^\"'\\s<>]*", in: html) {
            add(hls, quality: "HLS", kind: .hls)
        }
        if options.isEmpty { throw PlatformError.noData }
        return options
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        .failure("Connexion native non disponible pour XVideos. Utilisez la connexion par navigateur.")
    }

    // MARK: - Parsing

    private func parseList(html: String, term: String) -> [Video] {
        let matches = PlatformHTML.matchRanges("href=\"(/video\\.([a-zA-Z0-9]+)/[^\"]+)\"", in: html)
        guard !matches.isEmpty else { return [] }
        let ns = html as NSString
        let length = ns.length
        var seen = Set<String>()
        var out: [Video] = []
        for (idx, match) in matches.enumerated() {
            let start = match.range.location
            var end = min(length, start + 3200)
            if idx + 1 < matches.count { end = min(end, matches[idx + 1].range.location) }
            guard end > start else { continue }
            let window = ns.substring(with: NSRange(location: start, length: end - start))
            let path = match.groups.count > 1 ? match.groups[1] : ""
            let vid = match.groups.count > 2 ? match.groups[2] : ""
            guard !vid.isEmpty, seen.insert(vid).inserted else { continue }
            let titleRaw = PlatformHTML.firstCapture("<a[^>]*href=\"\(NSRegularExpression.escapedPattern(for: path))\"[^>]*title=\"([^\"]+)\"", in: window)
                ?? PlatformHTML.firstCapture("title=\"([^\"]+)\"", in: window)
                ?? "Vidéo"
            let title = PlatformHTML.stripTags(titleRaw)
            var thumbRaw = PlatformHTML.firstCapture("data-src=\"(https?://[^\"]+)\"", in: window)
            if thumbRaw == nil {
                thumbRaw = PlatformHTML.firstCapture("<img[^>]*src=\"(https?://[^\"]+)\"", in: window)
            }
            let thumbURL = PlatformHTML.absoluteURL(thumbRaw, base: base)
            let durationRaw = PlatformHTML.firstCapture("<span[^>]*class=\"duration\"[^>]*>([^<]+)</span>", in: window)
            let duration = PlatformHTML.normalizeDuration(durationRaw.map { PlatformHTML.stripTags($0) })
            let viewsRaw = PlatformHTML.firstCapture("<span[^>]*class=\"[^\"]*green[^\"]*\"[^>]*>([^<]+)</span>", in: window)
            let views = PlatformHTML.parseViews(viewsRaw.map { PlatformHTML.stripTags($0) })
            let uploader = PlatformHTML.firstCapture("class=\"[^\"]*uploader-tag[^\"]*\"[^>]*>([\\s\\S]{0,160}?)</a>", in: window)
                .map { PlatformHTML.stripTags($0) }
            out.append(Video.platformVideo(platform: .xvideos,
                                           id: vid,
                                           title: title.isEmpty ? "Vidéo" : title,
                                           duration: duration,
                                           views: views,
                                           thumb: thumbURL,
                                           pageURL: base + path,
                                           uploader: uploader))
        }
        return out
    }

    private func nextPageLink(in html: String, page: Int, term: String) -> String? {
        let marker = "p=\(page + 1)"
        if let raw = PlatformHTML.firstCapture("<a[^>]*href=\"([^\"]*[?&]\(marker)[^\"]*)\"", in: html) {
            let decoded = PlatformHTML.decodeEntities(raw)
            return PlatformHTML.absoluteURL(decoded, base: base)
        }
        // Repli : construire la page suivante (les pages existent tant que la page
        // courante contient des vidéos).
        if !term.isEmpty {
            return "\(base)/?k=\(platformQueryEncode(term))&p=\(page + 1)"
        }
        return "\(base)/?p=\(page + 1)"
    }

    private func durationMinutes(_ duration: String?) -> Int {
        guard let duration = duration else { return 0 }
        let parts = duration.split(separator: ":").compactMap { Int($0) }
        if parts.count >= 3 { return parts[0] * 60 + parts[1] }
        if parts.count == 2 { return parts[0] }
        return parts.first ?? 0
    }
}
