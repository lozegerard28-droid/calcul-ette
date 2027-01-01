//
//  ThisVidProvider.swift
//  calcul'ette
//
//  V5.0.0 : provider ThisVid (site KVS). Recherche paginée par liens de page réels
//  (`/search/2/?q=...`), listes `/latest-updates/`, `/most-popular/`, `/top-rated/`,
//  extraction des flux (video_url / mp4 / m3u8) sur la page vidéo.
//  Note : thisvid.com est inaccessible depuis la sandbox de développement (403 nginx) ;
//  la structure HTML a été vérifiée via un lecteur proxy (r.jina.ai) et le parseur
//  couvre les variantes KVS classiques.
//

import Foundation

final class ThisVidProvider: PlatformProvider {

    let platform: PlatformID = .thisvid
    private let base = "https://thisvid.com"

    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video> {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: String
        if page > 1 {
            if let nextURL = nextURL, !nextURL.isEmpty {
                url = nextURL
            } else if !term.isEmpty {
                url = "\(base)/search/\(page)/?q=\(platformQueryEncode(term))"
            } else {
                url = "\(base)/search/\(page)/"
            }
        } else if term.isEmpty {
            url = "\(base)/latest-updates/"
        } else {
            url = "\(base)/search/?q=\(platformQueryEncode(term))"
        }
        let html = try await PlatformHTTPClient.shared.html(url, platform: .thisvid, headers: ["Referer": "\(base)/"])
        var items = parseList(html: html)
        if filters.minimumDurationMinutes > 0 {
            items = items.filter { item in
                let minutes = durationMinutes(item.duration)
                return minutes >= filters.minimumDurationMinutes
            }
        }
        if filters.sort == .longest {
            items.sort { durationMinutes($0.duration) > durationMinutes($1.duration) }
        }
        let next = nextPageLink(in: html, page: page, term: term,
                                hadItems: !items.isEmpty,
                                nextPathPrefix: "/search/")
        return PlatformPage(items: items, hasMore: next != nil, nextURL: next)
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        // V5.2.0 : flux distincts par catégorie (ThisVid : popularité, top noté, nouveautés).
        let path: String
        switch mode {
        case .trending: path = "most-popular"
        case .topDay, .topRated: path = "top-rated"
        case .recent: path = "latest-updates"
        case .forYou, .mostViewed: path = "most-popular"
        }
        let url = kvsURL(path: path, page: targetPage)
        let html = try await PlatformHTTPClient.shared.html(url, platform: .thisvid, headers: ["Referer": "\(base)/"])
        let items = parseList(html: html)
        let next: String? = items.isEmpty ? nil : kvsURL(path: path, page: targetPage + 1)
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
    }

    private func kvsURL(path: String, page: Int) -> String {
        "\(base)/\(path)/" + (page > 1 ? "\(page)/" : "")
    }

    func videoDetail(id: String, platformURL: String?) async throws -> Video? {
        let pageURL = platformURL ?? "\(base)/videos/\(id)/"
        let html = try await PlatformHTTPClient.shared.html(pageURL, platform: .thisvid, headers: ["Referer": "\(base)/"])
        var uploader: String? = nil
        var uploaderPath: String? = nil
        let added = PlatformHTML.matchRanges("Added\\s+by[\\s\\S]{0,400}?href=\"([^\"]*members/[^\"]+)\"[^>]*>([^<]+)</a>", in: html)
        if let first = added.first, first.groups.count > 2 {
            uploader = PlatformHTML.stripTags(first.groups[2])
            uploaderPath = PlatformHTML.absoluteURL(first.groups[1], base: base)
        }
        if uploader == nil, let m = PlatformHTML.matchRanges("href=\"([^\"]*/members/[0-9]+/?)\"[^>]*>([^<]+)</a>", in: html).first, m.groups.count > 2 {
            uploader = PlatformHTML.stripTags(m.groups[2])
            uploaderPath = PlatformHTML.absoluteURL(m.groups[1], base: base)
        }
        let rawTitle = PlatformHTML.firstCapture("<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,200}?)</h1>", in: html)
        var title = rawTitle.map { PlatformHTML.stripTags($0) } ?? "Vidéo"
        if title.hasSuffix("- ThisVid.com") { title = String(title.dropLast("- ThisVid.com".count)).trimmingCharacters(in: .whitespaces) }
        let thumb = VideoThumbFix.clean(PlatformHTML.firstCapture("<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"", in: html), platform: .thisvid)
        let duration = PlatformHTML.normalizeDuration(PlatformHTML.firstCapture("<span[^>]*class=\"duration\"[^>]*>([^<]+)</span>", in: html).map { PlatformHTML.stripTags($0) })
        guard uploader != nil || title != "Vidéo" else { return nil }
        return Video.platformVideo(platform: .thisvid,
                                   id: id,
                                   title: title.isEmpty ? "Vidéo" : title,
                                   duration: duration,
                                   thumb: thumb,
                                   pageURL: pageURL,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath)
    }

    /// V5.3.0 : vidéos publiques d'un membre (pages `/members/<id>/public_videos/<page>/`).
    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        let memberBase: String
        if profile.path.isEmpty {
            memberBase = "\(base)/members/\(platformQueryEncode(profile.name))/"
        } else {
            memberBase = profile.path.hasPrefix("http") ? profile.path : (base + (profile.path.hasPrefix("/") ? profile.path : "/" + profile.path))
        }
        var root = memberBase
        while root.hasSuffix("/") { root.removeLast() }
        // Retire un éventuel sous-onglet pour repartir de la racine du membre.
        for sub in ["/public_videos", "/private_videos", "/favourite_videos", "/friends", "/playlists", "/albums"] {
            if let r = root.range(of: sub + "/") { root = String(root[..<r.lowerBound]) }
            else if root.hasSuffix(sub) { root = String(root.dropLast(sub.count)) }
        }
        let listBase = root + "/public_videos/"
        let url = targetPage > 1 ? listBase + "\(targetPage)/" : listBase
        let html = try await PlatformHTTPClient.shared.html(url, platform: .thisvid, headers: ["Referer": "\(base)/"])
        let parsed = parseList(html: html)
        let items = parsed.map { v in
            Video.platformVideo(platform: .thisvid,
                                id: v.videoID,
                                title: v.title ?? "Vidéo",
                                duration: v.duration,
                                views: v.views,
                                thumb: v.thumb,
                                pageURL: v.url ?? "\(base)/videos/\(v.videoID)/",
                                uploader: profile.name,
                                uploaderPath: root + "/")
        }
        let next: String? = items.isEmpty ? nil : (targetPage < 100 ? listBase + "\(targetPage + 1)/" : nil)
        return PlatformPage(items: items, hasMore: next != nil, nextURL: next)
    }

    /// V5.3.0 : nom, icône et nombre de vidéos d'un membre ThisVid.
    func profileInfo(profile: ProfileResult) async throws -> PlatformProfileInfo? {
        let memberBase: String
        if profile.path.isEmpty {
            memberBase = "\(base)/members/\(platformQueryEncode(profile.name))/"
        } else {
            memberBase = profile.path.hasPrefix("http") ? profile.path : (base + (profile.path.hasPrefix("/") ? profile.path : "/" + profile.path))
        }
        let html = try await PlatformHTTPClient.shared.html(memberBase, platform: .thisvid, headers: ["Referer": "\(base)/"])
        var name = PlatformHTML.firstCapture("<title>([^<]+?)'s Profile", in: html).map { PlatformHTML.stripTags($0) }
        if name == nil {
            name = PlatformHTML.firstCapture("<div[^>]*class=\"headline\"[^>]*>[\\s\\S]{0,200}?<h2[^>]*>([\\s\\S]{0,120}?)</h2>", in: html).map { PlatformHTML.stripTags($0) }
        }
        if let n = name, n.hasSuffix("'s Profile") { name = String(n.dropLast("'s Profile".count)) }
        var avatar = PlatformHTML.firstCapture("class=\"[^\"]*avatar[^\"]*\"[\\s\\S]{0,400}?<img[^>]+src=\"([^\"]+)\"", in: html)
        if let a = avatar, a.contains("no-avatar") || a.contains("/static/images/") { avatar = nil }
        let videoCount = PlatformHTML.firstCapture("Showing[^<]{0,40}?of\\s*([0-9][0-9.,]*)\\s*videos", in: html)
        let cleanAvatar = VideoThumbFix.clean(avatar, platform: .thisvid)
        guard name != nil || cleanAvatar != nil || videoCount != nil else { return nil }
        return PlatformProfileInfo(name: name,
                                   avatarURL: cleanAvatar,
                                   coverURL: nil,
                                   bioText: nil,
                                   videoCountText: videoCount?.trimmingCharacters(in: .whitespaces),
                                   viewsText: nil,
                                   subscribersText: nil,
                                   path: memberBase,
                                   kind: nil)
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        let pageURL = video.url ?? "\(base)/videos/\(video.videoID)/"
        var html = try await PlatformHTTPClient.shared.html(pageURL, platform: .thisvid, headers: ["Referer": "\(base)/"])
        html = html.replacingOccurrences(of: "\\/", with: "/")
        var found: [(String, StreamKind, String)] = []
        let directPatterns: [(String, StreamKind, String)] = [
            ("video_url:\\s*'([^']+)'", .mp4, "auto"),
            ("video_url:\\s*\"([^\"]+)\"", .mp4, "auto"),
            ("video_alt_url:\\s*'([^']+)'", .mp4, "HD"),
            ("video_alt_url:\\s*\"([^\"]+)\"", .mp4, "HD"),
            ("video_hls_url:\\s*'([^']+)'", .hls, "HLS"),
            ("video_hls_url:\\s*\"([^\"]+)\"", .hls, "HLS")
        ]
        for (pattern, kind, quality) in directPatterns {
            for raw in PlatformHTML.allCaptures(pattern, in: html) {
                let cleaned = PlatformHTML.decodeEntities(raw)
                if let absolute = PlatformHTML.absoluteURL(cleaned, base: base) {
                    found.append((absolute, kind, quality))
                }
            }
        }
        if found.isEmpty {
            for raw in PlatformHTML.allCaptures("https?://[^\"'\\s<>]+?\\.m3u8[^\"'\\s<>]*", in: html) {
                if let absolute = PlatformHTML.absoluteURL(raw, base: base) { found.append((absolute, .hls, "HLS")) }
            }
            for raw in PlatformHTML.allCaptures("https?://[^\"'\\s<>]+?\\.mp4[^\"'\\s<>]*", in: html) {
                if let absolute = PlatformHTML.absoluteURL(raw, base: base) { found.append((absolute, .mp4, "auto")) }
            }
            for raw in PlatformHTML.allCaptures("<source[^>]*src=\"([^\"]+)\"", in: html) {
                if let absolute = PlatformHTML.absoluteURL(raw, base: base) {
                    let kind: StreamKind = absolute.lowercased().contains(".m3u8") ? .hls : .mp4
                    found.append((absolute, kind, "auto"))
                }
            }
        }
        var seen = Set<String>()
        var options: [StreamOption] = []
        for (rawURL, kind, quality) in found {
            let key = rawURL.lowercased()
            guard seen.insert(key).inserted, let url = URL(string: rawURL) else { continue }
            options.append(StreamOption(url: url, quality: quality, kind: kind,
                                        headers: ["Referer": pageURL, "Origin": base]))
            if options.count >= 5 { break }
        }
        if options.isEmpty { throw PlatformError.noData }
        return options
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        .failure("Connexion native non disponible pour ThisVid. Utilisez la connexion par navigateur.")
    }

    // MARK: - Parsing

    private func parseList(html: String) -> [Video] {
        let matches = PlatformHTML.matchRanges("href=\"(https://thisvid\\.com/videos/([^\"#?]+)/?)\"", in: html)
        guard !matches.isEmpty else { return [] }
        let ns = html as NSString
        let length = ns.length
        var seen = Set<String>()
        var out: [Video] = []
        for (idx, match) in matches.enumerated() {
            let start = match.range.location
            var end = min(length, start + 3500)
            if idx + 1 < matches.count {
                end = min(end, matches[idx + 1].range.location)
            }
            guard end > start else { continue }
            let window = ns.substring(with: NSRange(location: start, length: end - start))
            let slug = match.groups.count > 2 ? match.groups[2] : ""
            let cleanSlug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard !cleanSlug.isEmpty, seen.insert(cleanSlug).inserted else { continue }
            // Les vidéos marquées « private » ne sont pas lisibles publiquement.
            if window.contains("thumb private") { continue }
            let titleRaw = PlatformHTML.firstCapture("<span[^>]*class=\"title\"[^>]*title=\"([^\"]+)\"", in: window)
                ?? PlatformHTML.firstCapture("<a[^>]*title=\"([^\"]+)\"", in: window)
                ?? PlatformHTML.firstCapture("<img[^>]*alt=\"([^\"]+)\"", in: window)
                ?? cleanSlug
            let title = PlatformHTML.stripTags(titleRaw)
            var thumbRaw = PlatformHTML.firstCapture("background:\\s*url\\(([^)]+)\\)", in: window)
                ?? PlatformHTML.firstCapture("data-original=\"([^\"]+)\"", in: window)
            if thumbRaw == nil {
                thumbRaw = PlatformHTML.firstCapture("<img[^>]*src=\"(//[^\"]+)\"", in: window)
            }
            let thumbClean = thumbRaw?.trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
            let thumbURL = PlatformHTML.absoluteURL(thumbClean, base: base)
            let duration = PlatformHTML.firstCapture("<span[^>]*class=\"duration\"[^>]*>([^<]+)</span>", in: window)
                .map { PlatformHTML.stripTags($0) }
            let viewsRaw = PlatformHTML.firstCapture("<span[^>]*class=\"view\"[^>]*>([\\s\\S]{0,120}?)</span>", in: window)
            let views = PlatformHTML.parseViews(viewsRaw.map { PlatformHTML.stripTags($0) })
            out.append(Video.platformVideo(platform: .thisvid,
                                           id: cleanSlug,
                                           title: title.isEmpty ? "Vidéo" : title,
                                           duration: duration,
                                           views: views,
                                           thumb: thumbURL,
                                           pageURL: "\(base)/videos/\(cleanSlug)/"))
        }
        return out
    }

    private func nextPageLink(in html: String, page: Int, term: String, hadItems: Bool, nextPathPrefix: String) -> String? {
        let target = "\(nextPathPrefix)\(page + 1)/"
        if let raw = PlatformHTML.firstCapture("<a[^>]*href=\"(\(NSRegularExpression.escapedPattern(for: target))[^\"]*)\"", in: html) {
            let decoded = PlatformHTML.decodeEntities(raw)
            return PlatformHTML.absoluteURL(decoded, base: base)
        }
        // Repli : si la page contient une pagination allant au-delà de la page courante.
        if hadItems, html.contains("pagination"), PlatformHTML.firstCapture("href=\"\(NSRegularExpression.escapedPattern(for: target))", in: html) != nil {
            return "\(base)\(target)\(term.isEmpty ? "" : "?q=\(platformQueryEncode(term))")"
        }
        if hadItems, !term.isEmpty, html.contains("pagination") {
            return "\(base)\(target)?q=\(platformQueryEncode(term))"
        }
        return nil
    }

    private func durationMinutes(_ duration: String?) -> Int {
        guard let duration = duration else { return 0 }
        let parts = duration.split(separator: ":").compactMap { Int($0) }
        if parts.count >= 3 { return parts[0] * 60 + parts[1] }
        if parts.count == 2 { return parts[0] }
        if parts.count == 1 { return parts[0] }
        return 0
    }
}
