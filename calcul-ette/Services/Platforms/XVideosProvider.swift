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
        let next = items.isEmpty ? nil : nextPageLink(in: html, page: page, term: term, currentURL: url)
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
        let titleJSON = titleRaw.map { PlatformHTML.decodeJSONString($0) }
        let titleFallback = PlatformHTML.firstCapture("<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,240}?)</h1>", in: html)
        let title = titleJSON ?? titleFallback.map { PlatformHTML.stripTags($0) }
        let uploaderURLRaw = PlatformHTML.firstCapture("\"uploader_url\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: html)
            .map { PlatformHTML.decodeJSONString($0) }
        // V5.3.0 : la vraie page du compte est le lien /models/... (ou /channels/..., /profiles/...).
        let accountLink = PlatformHTML.firstCapture("<li[^>]*class=\"[^\"]*\\bmodel\\b[^\"]*\"[^>]*>\\s*<a[^>]+href=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<a[^>]+href=\"(/(?:models|channels|profiles|amateurs|pornstars)/[^\"]+)\"[^>]*class=\"[^\"]*(?:uploader-tag|profile)[^\"]*\"", in: html)
        let uploaderPath: String? = {
            if let link = accountLink, !link.isEmpty {
                return PlatformHTML.absoluteURL(link, base: base)
            }
            if let raw = uploaderURLRaw {
                if raw.hasPrefix("http") { return raw }
                return base + (raw.hasPrefix("/") ? raw : "/" + raw)
            }
            return nil
        }()
        let rawThumb = PlatformHTML.firstCapture("<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("\"thumbnail\"\\s*:\\s*\"([^\"]+)\"", in: html).map { PlatformHTML.decodeJSONString($0) }
        let thumb = VideoThumbFix.clean(rawThumb, platform: .xvideos)
        let duration = PlatformHTML.normalizeDuration(PlatformHTML.firstCapture("<span[^>]*class=\"duration\"[^>]*>([^<]+)</span>", in: html).map { PlatformHTML.stripTags($0) })
        guard uploader != nil || title != nil else { return nil }
        return Video.platformVideo(platform: .xvideos,
                                   id: id,
                                   title: (title?.isEmpty == false) ? title! : "Vidéo",
                                   duration: duration,
                                   thumb: thumb,
                                   pageURL: pageURL,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath)
    }

    /// V5.3.0 : vidéos d'un compte XVideos. La liste complète est servie par
    /// `/models/<nom>/videos/new/<page 0-based>` (JSON de 36 vidéos par page).
    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        let slug = profile.name.lowercased().replacingOccurrences(of: " ", with: "-")
        let modelURL = "\(base)/models/\(platformQueryEncode(slug))"
        var basePath: String
        if profile.path.hasPrefix("http") { basePath = profile.path }
        else if !profile.path.isEmpty { basePath = base + (profile.path.hasPrefix("/") ? profile.path : "/" + profile.path) }
        else { basePath = modelURL }
        if let q = basePath.firstIndex(of: "?") { basePath = String(basePath[..<q]) }
        while basePath.hasSuffix("/") { basePath.removeLast() }
        for sub in ["/videos/new", "/videos/top", "/videos/best", "/videos"] {
            if let r = basePath.range(of: sub) { basePath = String(basePath[..<r.lowerBound]) }
        }

        let idx = targetPage - 1
        let ajaxURL = "\(basePath)/videos/new/\(idx)"
        if let html = try? await PlatformHTTPClient.shared.html(ajaxURL, platform: .xvideos, headers: ["Referer": "\(base)/", "X-Requested-With": "XMLHttpRequest"]),
           let parsed = parseProfileVideosJSON(html, profile: profile) {
            let next: String? = (parsed.hasMore && targetPage < 100) ? "\(basePath)/videos/new/\(idx + 1)" : nil
            return PlatformPage(items: parsed.items, hasMore: next != nil, nextURL: next)
        }

        // Repli : page publique du compte (aperçu de quelques vidéos).
        let html = try await PlatformHTTPClient.shared.html(basePath, platform: .xvideos, headers: ["Referer": "\(base)/"])
        let items = parseList(html: html, term: "").map { v in
            Video.platformVideo(platform: .xvideos,
                                id: v.videoID,
                                title: v.title ?? "Vidéo",
                                duration: v.duration,
                                views: v.views,
                                rating: v.rating,
                                thumb: v.thumb,
                                pageURL: v.url ?? "\(base)/video.\(v.videoID)/",
                                uploader: profile.name,
                                uploaderPath: basePath)
        }
        return PlatformPage(items: items, hasMore: false, nextURL: nil)
    }

    /// V5.3.0 : extrait les vidéos du JSON `{"videos":[{...}]}` de l'onglet vidéos.
    private func parseProfileVideosJSON(_ html: String, profile: ProfileResult) -> (items: [Video], hasMore: Bool)? {
        guard let startRange = html.range(of: "\"videos\":[") else { return nil }
        let payload = String(html[startRange.upperBound...])
        let matches = PlatformHTML.matchRanges("\\\"id\\\"\\s*:\\s*[0-9]+", in: payload)
        guard !matches.isEmpty else { return nil }
        let ns = payload as NSString
        let length = ns.length
        var seen = Set<String>()
        var out: [Video] = []
        for (idx, m) in matches.enumerated() {
            let start = m.range.location
            var end = min(length, start + 5200)
            if idx + 1 < matches.count { end = min(end, matches[idx + 1].range.location) }
            guard end > start else { continue }
            let w = ns.substring(with: NSRange(location: start, length: end - start))
            let eid = PlatformHTML.firstCapture("\"eid\"\\s*:\\s*\"([a-zA-Z0-9]+)\"", in: w) ?? ""
            guard !eid.isEmpty, seen.insert(eid).inserted else { continue }
            let uRaw = PlatformHTML.firstCapture("\"u\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: w)
            let path = uRaw.map { PlatformHTML.decodeJSONString($0) } ?? "/video.\(eid)/"
            let pageURL = PlatformHTML.absoluteURL(path, base: base) ?? "\(base)/video.\(eid)/"
            let titleRaw = PlatformHTML.firstCapture("\"tf\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: w)
                ?? PlatformHTML.firstCapture("\"t\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: w)
            let title = titleRaw.map { PlatformHTML.decodeEntities(PlatformHTML.decodeJSONString($0)) } ?? "Vidéo"
            let thumbRaw = PlatformHTML.firstCapture("\"i\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: w)
                ?? PlatformHTML.firstCapture("\"il\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: w)
            let thumb = VideoThumbFix.clean(thumbRaw.map { PlatformHTML.decodeJSONString($0) }, platform: .xvideos)
            let duration = Self.durationFromMinutesText(PlatformHTML.firstCapture("\"d\"\\s*:\\s*\"([^\"]+)\"", in: w))
            let views = PlatformHTML.parseViews(PlatformHTML.firstCapture("\"n\"\\s*:\\s*\"([^\"]+)\"", in: w))
            let rating = PlatformHTML.firstCapture("\"r\"\\s*:\\s*\"([0-9.]+)%\"", in: w).flatMap { Double($0) }
            let pnRaw = PlatformHTML.firstCapture("\"pn\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: w)
            let pn = pnRaw.map { PlatformHTML.decodeEntities(PlatformHTML.decodeJSONString($0)) }
            out.append(Video.platformVideo(platform: .xvideos,
                                           id: eid,
                                           title: title.isEmpty ? "Vidéo" : title,
                                           duration: duration,
                                           views: views,
                                           rating: rating,
                                           thumb: thumb,
                                           pageURL: pageURL,
                                           uploader: (pn?.isEmpty == false) ? pn : profile.name,
                                           uploaderPath: (profile.path.isEmpty == false) ? profile.path : nil))
        }
        guard !out.isEmpty else { return nil }
        let current = PlatformHTML.firstCapture("\"current_page\"\\s*:\\s*([0-9]+)", in: html).flatMap { Int($0) } ?? 0
        let perPage = PlatformHTML.firstCapture("\"nb_per_page\"\\s*:\\s*([0-9]+)", in: html).flatMap { Int($0) } ?? 36
        let total = PlatformHTML.firstCapture("\"nb_videos\"\\s*:\\s*([0-9]+)", in: html).flatMap { Int($0) } ?? 0
        let hasMore = out.count >= perPage || (total > 0 && (current + 1) * perPage < total)
        return (out, hasMore)
    }

    /// Convertit « 6 min », « 1 h 2 min » ou « 12:34 » en durée lisible.
    private static func durationFromMinutesText(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.contains(":") { return PlatformHTML.normalizeDuration(raw) }
        let lower = raw.lowercased()
        var total = 0
        if let h = PlatformHTML.firstCapture("([0-9]+)\\s*h", in: lower).flatMap({ Int($0) }) { total += h * 3600 }
        if let m = PlatformHTML.firstCapture("([0-9]+)\\s*min", in: lower).flatMap({ Int($0) }) { total += m * 60 }
        if let s = PlatformHTML.firstCapture("([0-9]+)\\s*s", in: lower).flatMap({ Int($0) }) { total += s }
        guard total > 0 else { return nil }
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// V5.3.0 : icône, nom et statistiques du compte XVideos.
    func profileInfo(profile: ProfileResult) async throws -> PlatformProfileInfo? {
        let slug = profile.name.lowercased().replacingOccurrences(of: " ", with: "-")
        let fallback = "\(base)/models/\(platformQueryEncode(slug))"
        let rawURL: String
        if profile.path.hasPrefix("http") { rawURL = profile.path }
        else if !profile.path.isEmpty { rawURL = base + (profile.path.hasPrefix("/") ? profile.path : "/" + profile.path) }
        else { rawURL = fallback }
        var html = try await PlatformHTTPClient.shared.html(rawURL, platform: .xvideos, headers: ["Referer": "\(base)/"])
        if !html.contains("\"profile_picture\""), rawURL != fallback {
            if let alt = try? await PlatformHTTPClient.shared.html(fallback, platform: .xvideos, headers: ["Referer": "\(base)/"]) {
                html = alt
            }
        }
        let rawPic = PlatformHTML.firstCapture("\"profile_picture\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: html)
            ?? PlatformHTML.firstCapture("class=\"profile-pic\"[\\s\\S]{0,900}?<img[^>]+src=\"([^\"]+)\"", in: html)
        let avatar = rawPic.map { PlatformHTML.decodeJSONString($0) }
        let rawName = PlatformHTML.firstCapture("\"display\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", in: html)
            ?? PlatformHTML.firstCapture("<title>([^<]+?)\\s*-\\s*(?:Model|Channel|Pornstar|Amateur|Profile) page", in: html)
        let name = rawName.map { PlatformHTML.decodeJSONString($0) }
        let subs = PlatformHTML.firstCapture("pinfo-subscribers[\\s\\S]{0,240}?<span>([^<]+)</span>", in: html).map { PlatformHTML.stripTags($0) }
        let views = PlatformHTML.firstCapture("pinfo-videos-views[\\s\\S]{0,240}?<span>([^<]+)</span>", in: html).map { PlatformHTML.stripTags($0) }
            ?? PlatformHTML.firstCapture("class=\"mobile-show-inline\">([^<]+)</span>", in: html).map { PlatformHTML.stripTags($0) }
        let videos = PlatformHTML.firstCapture("view all\\s*<strong>([^<]+)</strong>", in: html)
            ?? PlatformHTML.firstCapture("<strong>([0-9.,]+)</strong>\\s*videos", in: html)
        guard avatar != nil || name != nil || views != nil || videos != nil else { return nil }
        return PlatformProfileInfo(name: name,
                                   avatarURL: avatar,
                                   coverURL: nil,
                                   bioText: nil,
                                   videoCountText: videos,
                                   viewsText: views,
                                   subscribersText: subs,
                                   path: rawURL,
                                   kind: nil)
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
            // V5.3.0 : « THUMBNUM » est un gabarit remplacé par le site ; on utilise la 1re image.
            let thumbURL = VideoThumbFix.clean(PlatformHTML.absoluteURL(thumbRaw, base: base), platform: .xvideos)
            let durationRaw = PlatformHTML.firstCapture("<span[^>]*class=\"duration\"[^>]*>([^<]+)</span>", in: window)
            let duration = PlatformHTML.normalizeDuration(durationRaw.map { PlatformHTML.stripTags($0) })
            let viewsRaw = PlatformHTML.firstCapture("<span[^>]*class=\"[^\"]*green[^\"]*\"[^>]*>([^<]+)</span>", in: window)
            let views = PlatformHTML.parseViews(viewsRaw.map { PlatformHTML.stripTags($0) })
            let uploader = PlatformHTML.firstCapture("class=\"[^\"]*uploader-tag[^\"]*\"[^>]*>([\\s\\S]{0,160}?)</a>", in: window)
                .map { PlatformHTML.stripTags($0) }
            let uploaderHref = PlatformHTML.firstCapture("<a[^>]+href=\"([^\"]+)\"[^>]*class=\"[^\"]*uploader-tag[^\"]*\"", in: window)
            let uploaderPath = uploaderHref.flatMap { PlatformHTML.absoluteURL($0, base: base) }
            out.append(Video.platformVideo(platform: .xvideos,
                                           id: vid,
                                           title: title.isEmpty ? "Vidéo" : title,
                                           duration: duration,
                                           views: views,
                                           thumb: thumbURL,
                                           pageURL: base + path,
                                           uploader: uploader,
                                           uploaderPath: uploaderPath))
        }
        return out
    }

    private func nextPageLink(in html: String, page: Int, term: String, currentURL: String) -> String? {
        // V5.6.0 : lire le lien « page suivante » réel en comparant la valeur exacte de p.
        for raw in PlatformHTML.allCaptures("<a[^>]*href=\"([^\"]+)\"", in: html) {
            let decoded = PlatformHTML.decodeEntities(raw)
            let absolute = PlatformHTML.absoluteURL(decoded, base: base)
            if let abs = absolute, let comps = URLComponents(string: abs),
               let pItem = comps.queryItems?.first(where: { $0.name == "p" }),
               let value = pItem.value, Int(value) == page + 1 {
                return abs
            }
        }
        // Repli : construire la page suivante à partir de l'URL courante (mêmes
        // paramètres de tri / filtre), seulement si des vidéos ont été trouvées.
        if var comps = URLComponents(string: currentURL) {
            var items = comps.queryItems ?? []
            if let idx = items.firstIndex(where: { $0.name == "p" }) {
                items[idx] = URLQueryItem(name: "p", value: "\(page + 1)")
            } else {
                items.append(URLQueryItem(name: "p", value: "\(page + 1)"))
            }
            comps.queryItems = items
            if let next = comps.url?.absoluteString { return next }
        }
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
