//
//  EpornerProvider.swift
//  calcul-ette
//
//  V5.0.0 : provider Eporner via son API v2 publique (recherche paginée vérifiée :
//  20 vidéos/page, pages 1/2 distinctes ; recommandations `top-weekly`, `top-daily`,
//  `top-rated`, `latest`). Flux : `contentUrl` / `data-vid` de la page vidéo
//  (`gvideo.eporner.com/...mp4`) et liens `/dload/...`. Note : le CDN vidéo d'Eporner
//  refuse les IP datacenter (403 depuis la sandbox de développement) ; l'extraction
//  des URLs a été vérifiée sur le HTML réel, la lecture est à confirmer sur iPhone.
//

import Foundation

final class EpornerProvider: PlatformProvider {

    let platform: PlatformID = .eporner
    private let base = "https://www.eporner.com"
    private let apiBase = "https://www.eporner.com/api/v2/video/search/"

    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video> {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPage = max(1, page)
        if let nextURL = nextURL, !nextURL.isEmpty {
            return try await fetchPage(urlString: nextURL, filters: filters)
        }
        var comps = URLComponents(string: apiBase)
        comps?.queryItems = [
            URLQueryItem(name: "query", value: term),
            URLQueryItem(name: "per_page", value: "20"),
            URLQueryItem(name: "page", value: "\(targetPage)"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "thumbsize", value: "all")
        ]
        guard let url = comps?.url?.absoluteString else { throw PlatformError.badURL }
        return try await fetchPage(urlString: url, filters: filters)
    }

    private func fetchPage(urlString: String, filters: SearchFilters) async throws -> PlatformPage<Video> {
        let data = try await PlatformHTTPClient.shared.json(urlString, platform: .eporner)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PlatformError.parsing
        }
        let rawVideos = (root["videos"] as? [[String: Any]]) ?? []
        var items = parseVideos(rawVideos)
        if filters.minimumDurationMinutes > 0 {
            items = items.filter { durationMinutes($0.duration) >= filters.minimumDurationMinutes }
        }
        if filters.sort == .longest {
            items.sort { durationMinutes($0.duration) > durationMinutes($1.duration) }
        }
        let currentPage = (root["page"] as? NSNumber)?.intValue ?? ((root["page"] as? String).flatMap { Int($0) } ?? 1)
        let totalPages = (root["total_pages"] as? NSNumber)?.intValue ?? ((root["total_pages"] as? String).flatMap { Int($0) } ?? 1)
        var next: String? = nil
        if !items.isEmpty, currentPage < totalPages {
            if var comps = URLComponents(string: urlString) {
                var q = comps.queryItems ?? []
                if let idx = q.firstIndex(where: { $0.name == "page" }) {
                    q[idx] = URLQueryItem(name: "page", value: "\(currentPage + 1)")
                } else {
                    q.append(URLQueryItem(name: "page", value: "\(currentPage + 1)"))
                }
                comps.queryItems = q
                next = comps.url?.absoluteString
            }
        }
        return PlatformPage(items: items, hasMore: next != nil, nextURL: next)
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        let order: String
        switch mode {
        case .trending: order = "top-weekly"
        case .topDay: order = "top-daily"
        case .mostViewed: order = "top-monthly"
        case .topRated: order = "top-rated"
        case .recent: order = "latest"
        case .forYou: order = "most-popular"
        }
        var comps = URLComponents(string: apiBase)
        comps?.queryItems = [
            URLQueryItem(name: "query", value: ""),
            URLQueryItem(name: "per_page", value: "20"),
            URLQueryItem(name: "page", value: "\(max(1, page))"),
            URLQueryItem(name: "order", value: order),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "thumbsize", value: "all")
        ]
        guard let url = comps?.url?.absoluteString else { throw PlatformError.badURL }
        return try await fetchPage(urlString: url, filters: SearchFilters())
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        guard let pageURL = video.url ?? URL(string: "\(base)/video-\(video.videoID)/")?.absoluteString else {
            throw PlatformError.badURL
        }
        var html = try await PlatformHTTPClient.shared.html(pageURL, platform: .eporner, headers: ["Referer": "\(base)/"])
        html = html.replacingOccurrences(of: "\\/", with: "/")
        var candidates: [(String, String, StreamKind)] = []
        if let content = PlatformHTML.firstCapture("contentUrl\"\\s*:\\s*\"([^\"]+)\"", in: html),
           content.contains(".mp4") {
            candidates.append((PlatformHTML.decodeEntities(content), "auto", .mp4))
        }
        if let vidPath = PlatformHTML.firstCapture("data-vid=\"([^\"]+\\.mp4)\"", in: html),
           !vidPath.hasPrefix("http") {
            candidates.append(("https://gvideo.eporner.com/" + vidPath, "auto", .mp4))
        }
        if let direct = PlatformHTML.firstCapture("https?://gvideo\\.eporner\\.com/[^\"'\\s<>]+\\.mp4[^\"'\\s<>]*", in: html) {
            candidates.append((PlatformHTML.decodeEntities(direct), "auto", .mp4))
        }
        for dload in PlatformHTML.allCaptures("href=\"(/dload/[^\"]+\\.mp4)\"", in: html).prefix(2) {
            let label = PlatformHTML.firstCapture("/([0-9]+p)/[^/]*\\.mp4", in: dload) ?? "download"
            candidates.append((base + PlatformHTML.decodeEntities(dload), label, .mp4))
        }
        var seen = Set<String>()
        var options: [StreamOption] = []
        for (raw, quality, kind) in candidates {
            let cleaned = PlatformHTML.decodeEntities(raw)
            guard seen.insert(cleaned.lowercased()).inserted, let url = URL(string: cleaned) else { continue }
            options.append(StreamOption(url: url, quality: quality, kind: kind,
                                        headers: ["Referer": pageURL, "Origin": base]))
            if options.count >= 5 { break }
        }
        if options.isEmpty { throw PlatformError.noData }
        return options
    }

    func videoDetail(id: String, platformURL: String?) async throws -> Video? {
        let pageURL = platformURL ?? "\(base)/video-\(id)/"
        let html = try await PlatformHTTPClient.shared.html(pageURL, platform: .eporner, headers: ["Referer": "\(base)/"])
        var uploader: String? = nil
        var uploaderPath: String? = nil
        var matches = PlatformHTML.matchRanges("class=\"mb-uploader[^\"]*\"[\\s\\S]{0,240}?href=\"([^\"]+)\"[^>]*>([^<]+)</a>", in: html)
        if matches.isEmpty {
            matches = PlatformHTML.matchRanges("href=\"(/channel/[^\"]+)\"[^>]*title=\"Uploader\"[^>]*>([^<]+)</a>", in: html)
        }
        if let m = matches.first, m.groups.count > 2 {
            uploader = PlatformHTML.stripTags(m.groups[2])
            uploaderPath = PlatformHTML.absoluteURL(m.groups[1], base: base)
        }
        let rawTitle = PlatformHTML.firstCapture("<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,240}?)</h1>", in: html)
        var title = rawTitle.map { PlatformHTML.stripTags($0) } ?? "Vidéo"
        if let r = title.range(of: " - Eporner") { title = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces) }
        let thumb = VideoThumbFix.clean(PlatformHTML.firstCapture("<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"", in: html), platform: .eporner)
        let duration = PlatformHTML.normalizeDuration(PlatformHTML.firstCapture("class=\"[^\"]*vid-length[^\"]*\"[^>]*>([^<]+)", in: html).map { PlatformHTML.stripTags($0) })
        guard uploader != nil || title != "Vidéo" else { return nil }
        return Video.platformVideo(platform: .eporner,
                                   id: id,
                                   title: title.isEmpty ? "Vidéo" : title,
                                   duration: duration,
                                   thumb: thumb,
                                   pageURL: pageURL,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath)
    }

    /// V5.3.0 : vidéos d'un profil ou d'une chaîne Eporner.
    /// Les profils exposent leurs vidéos sur `/profile/<nom>/uploaded-videos/<page>/`.
    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        let rawPath = profile.path.isEmpty ? "\(base)/profile/\(platformQueryEncode(profile.name))/" : profile.path
        var profileBase = rawPath.hasPrefix("http") ? rawPath : (rawPath.hasPrefix("/") ? base + rawPath : base + "/" + rawPath)
        while profileBase.hasSuffix("/") { profileBase.removeLast() }
        let listBase: String
        if profileBase.contains("/profile/") {
            if profileBase.contains("/uploaded-videos") { listBase = profileBase }
            else { listBase = profileBase + "/uploaded-videos" }
        } else {
            listBase = profileBase
        }
        let url = targetPage > 1 && profileBase.contains("/profile/") ? listBase + "/\(targetPage)/" : (listBase + "/" + (targetPage > 1 ? "\(targetPage)/" : ""))
        let html = try await PlatformHTTPClient.shared.html(url, platform: .eporner, headers: ["Referer": "\(base)/"])
        let items = parseChannelHTML(html: html, uploader: profile.name, uploaderPath: profileBase + "/")
        // V5.6.0 : la page suivante est réellement page+1 (et non la page courante).
        let next: String? = items.isEmpty ? nil : (targetPage < 100 ? listBase + "/\(targetPage + 1)/" : nil)
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
    }

    /// V5.3.0 : icône, nom et statistiques d'un profil / d'une chaîne Eporner.
    func profileInfo(profile: ProfileResult) async throws -> PlatformProfileInfo? {
        let rawPath = profile.path.isEmpty ? "\(base)/profile/\(platformQueryEncode(profile.name))/" : profile.path
        let pageURL = rawPath.hasPrefix("http") ? rawPath : (rawPath.hasPrefix("/") ? base + rawPath : base + "/" + rawPath)
        let html = try await PlatformHTTPClient.shared.html(pageURL, platform: .eporner, headers: ["Referer": "\(base)/"])
        let nameRaw = PlatformHTML.firstCapture("class=\"[^\"]*pf-name[^\"]*\"[^>]*>\\s*<a[^>]*>([^<]+)</a>", in: html)
            ?? PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,140}?)</h1>", in: html)
        let name = nameRaw.map { PlatformHTML.stripTags($0) }
        let avatarBlock = PlatformHTML.firstCapture("class=\"[^\"]*pf-avatar[^\"]*\"[^>]*>([\\s\\S]{0,600}?)</div>", in: html) ?? ""
        let avatarRaw = PlatformHTML.firstCapture("<img[^>]+src=\"([^\"]+)\"", in: avatarBlock)
            ?? PlatformHTML.firstCapture("url\\(([^)]+)\\)", in: avatarBlock)
            ?? PlatformHTML.firstCapture("class=\"[^\"]*pf-cover[^\"]*\"[^>]*style=\"[^\"]*url\\(([^)]+)\\)", in: html)
        let avatar = VideoThumbFix.clean(avatarRaw, platform: .eporner)
        let statsBlock = PlatformHTML.firstCapture("class=\"[^\"]*pf-stats[^\"]*\"[^>]*>([\\s\\S]{0,1600}?)</ul>", in: html) ?? ""
        var subscribers: String? = nil
        var videosCount: String? = nil
        var views: String? = nil
        for item in PlatformHTML.matchRanges("<li[^>]*>([\\s\\S]{0,260}?)</li>", in: statsBlock) {
            let text = PlatformHTML.stripTags(item.groups.count > 1 ? item.groups[1] : "")
            let lower = text.lowercased()
            let digits = text.replacingOccurrences(of: ",", with: "")
            let token = PlatformHTML.firstCapture("([0-9][0-9.,]*)", in: digits) ?? ""
            guard !token.isEmpty else { continue }
            if lower.contains("subscriber") { subscribers = token }
            else if lower.contains("video") { videosCount = token }
            else if lower.contains("view") { views = token }
        }
        let bio = PlatformHTML.firstCapture("class=\"[^\"]*pf-bio[^\"]*\"[^>]*>([\\s\\S]{0,600}?)</", in: html).map { PlatformHTML.stripTags($0) }
        guard name != nil || avatar != nil || videosCount != nil else { return nil }
        return PlatformProfileInfo(name: name,
                                   avatarURL: avatar,
                                   coverURL: nil,
                                   bioText: (bio?.isEmpty == false) ? bio : nil,
                                   videoCountText: videosCount,
                                   viewsText: views,
                                   subscribersText: subscribers,
                                   path: pageURL,
                                   kind: pageURL.contains("/channel/") ? .channels : nil)
    }

    /// V5.2.0 : cartes HTML des pages chaîne Eporner (`/channel/<nom>/`).
    private func parseChannelHTML(html: String, uploader: String, uploaderPath: String?) -> [Video] {
        let matches = PlatformHTML.matchRanges("href=\"(/video-([A-Za-z0-9]+)/[^\"]*)\"", in: html)
        guard !matches.isEmpty else { return [] }
        let ns = html as NSString
        let length = ns.length
        var seen = Set<String>()
        var out: [Video] = []
        for (idx, match) in matches.enumerated() {
            let start = match.range.location
            let nextStart = idx + 1 < matches.count ? matches[idx + 1].range.location : length
            let end = min(min(length, start + 3500), nextStart)
            guard end > start else { continue }
            let window = ns.substring(with: NSRange(location: start, length: end - start))
            let id = match.groups.count > 2 ? match.groups[2] : ""
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            let titleRaw = PlatformHTML.firstCapture("<img[^>]+alt=\"([^\"]+)\"", in: window)
                ?? PlatformHTML.firstCapture("<p class=\"mbtit\">[\\s\\S]{0,300}?<a[^>]*>([\\s\\S]{0,200}?)</a>", in: window)
                ?? "Vidéo"
            let title = PlatformHTML.stripTags(titleRaw)
            let thumb = PlatformHTML.firstCapture("<img[^>]+(?:data-src|src)=\"(https?://[^\"]+)\"", in: window)
                .flatMap { PlatformHTML.absoluteURL($0, base: base) }
            let durationRaw = PlatformHTML.firstCapture("class=\"[^\"]*(?:mbtime|mbtim)[^\"]*\"[^>]*>([^<]+)", in: window)
            let duration = PlatformHTML.normalizeDuration(durationRaw.map { PlatformHTML.stripTags($0) })
            let viewsRaw = PlatformHTML.firstCapture("class=\"[^\"]*mbvie[^\"]*\"[^>]*>([^<]+)", in: window)
            let views = PlatformHTML.parseViews(viewsRaw.map { PlatformHTML.stripTags($0) })
            var rating: Double? = nil
            if let r = PlatformHTML.firstCapture("class=\"[^\"]*mbrate[^\"]*\"[^>]*>([0-9.]+)", in: window) {
                rating = Double(r)
            }
            let pageURL = (PlatformHTML.absoluteURL(match.groups.count > 1 ? match.groups[1] : nil, base: base)) ?? "\(base)/video-\(id)/"
            out.append(Video.platformVideo(platform: .eporner,
                                           id: id,
                                           title: title.isEmpty ? "Vidéo" : title,
                                           duration: duration,
                                           views: views,
                                           rating: rating,
                                           thumb: thumb,
                                           pageURL: pageURL,
                                           uploader: uploader,
                                           uploaderPath: uploaderPath))
        }
        return out
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        .failure("Connexion native non disponible pour Eporner. Utilisez la connexion par navigateur.")
    }

    // MARK: - Parsing

    private func parseVideos(_ rawVideos: [[String: Any]]) -> [Video] {
        var seen = Set<String>()
        var out: [Video] = []
        for entry in rawVideos {
            let id: String
            if let number = entry["id"] as? NSNumber { id = number.stringValue }
            else if let text = entry["id"] as? String { id = text }
            else { continue }
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            let title = PlatformHTML.stripTags((entry["title"] as? String) ?? "Vidéo")
            let duration = entry["length_min"] as? String
            let views = (entry["views"] as? NSNumber)?.intValue ?? Int((entry["views"] as? String) ?? "")
            var rating: Double? = nil
            if let r = entry["rate"] as? NSNumber { rating = r.doubleValue }
            else if let r = entry["rate"] as? String { rating = Double(r) }
            var thumb: String? = nil
            if let def = entry["default_thumb"] as? [String: Any] {
                thumb = def["src"] as? String
            }
            if thumb == nil, let thumbs = entry["thumbs"] as? [[String: Any]], let first = thumbs.first {
                thumb = first["src"] as? String
            }
            let pageURL = (entry["url"] as? String) ?? "\(base)/video-\(id)/"
            out.append(Video.platformVideo(platform: .eporner,
                                           id: id,
                                           title: title.isEmpty ? "Vidéo" : title,
                                           duration: duration,
                                           views: views,
                                           rating: rating,
                                           thumb: thumb,
                                           pageURL: pageURL,
                                           uploader: nil))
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
