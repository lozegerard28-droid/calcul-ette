//
//  SpankBangProvider.swift
//  calcul-ette
//
//  V5.0.0 : provider SpankBang. Recherche `/s/<terme>/` puis `/s/<terme>/<page>/`
//  (vérifié : pages 1 et 2 distinctes, 64 vidéos/page). Accueil `/new/` et
//  `/trending_videos/` (+ `/<page>/`). Flux HLS extrait de la page vidéo (master
//  m3u8 vérifié HTTP 200).
//

import Foundation

final class SpankBangProvider: PlatformProvider {

    let platform: PlatformID = .spankbang
    private let base = "https://spankbang.com"

    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video> {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPage = max(1, page)
        let url: String
        if let nextURL = nextURL, !nextURL.isEmpty {
            url = nextURL
        } else if term.isEmpty {
            url = "\(base)/new/\(targetPage == 1 ? "" : "\(targetPage)/")"
        } else {
            url = "\(base)/s/\(platformQueryEncode(term))/\(targetPage == 1 ? "" : "\(targetPage)/")"
        }
        let html = try await PlatformHTTPClient.shared.html(url, platform: .spankbang, headers: ["Referer": "\(base)/"])
        var items = parseList(html: html)
        if filters.minimumDurationMinutes > 0 {
            items = items.filter { durationMinutes($0.duration) >= filters.minimumDurationMinutes }
        }
        if filters.sort == .longest {
            items.sort { durationMinutes($0.duration) > durationMinutes($1.duration) }
        }
        let next: String? = items.isEmpty ? nil : (term.isEmpty
            ? "\(base)/new/\(targetPage + 1)/"
            : "\(base)/s/\(platformQueryEncode(term))/\(targetPage + 1)/")
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        // V5.2.0 : sections distinctes (Tendances ≠ Top du jour) : /trending_videos/,
        // /popular/, /new_videos/ (toutes vérifiées avec 64 cartes par page).
        let section: String
        switch mode {
        case .trending, .forYou: section = "trending_videos"
        case .topDay, .topRated, .mostViewed: section = "popular"
        case .recent: section = "new_videos"
        }
        let url = "\(base)/\(section)/\(targetPage == 1 ? "" : "\(targetPage)/")"
        let html = try await PlatformHTTPClient.shared.html(url, platform: .spankbang, headers: ["Referer": "\(base)/"])
        let items = parseList(html: html)
        let next: String? = items.isEmpty ? nil : "\(base)/\(section)/\(targetPage + 1)/"
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
    }

    func videoDetail(id: String, platformURL: String?) async throws -> Video? {
        let defURL = "\(base)/\(id)/video/"
        let pageURL = platformURL ?? defURL
        let html = try await PlatformHTTPClient.shared.html(pageURL, platform: .spankbang, headers: ["Referer": "\(base)/"])
        var uploader: String? = nil
        var uploaderPath: String? = nil
        if let path = PlatformHTML.firstCapture("href=\"(/profile/[^\"?#]+)\"", in: html) {
            uploaderPath = PlatformHTML.absoluteURL(path, base: base)
            let slug = (path as NSString).lastPathComponent
            let display = PlatformHTML.firstCapture("href=\"\(NSRegularExpression.escapedPattern(for: path))\"[^>]*>\\s*([^<>\\s][^<]{0,40}?)\\s*</a>", in: html)
                .map { PlatformHTML.stripTags($0) }
            uploader = (display?.isEmpty == false) ? display : slug
        }
        let rawTitle = PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,240}?)</h1>", in: html)
            ?? PlatformHTML.firstCapture("<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"", in: html)
        var title = rawTitle.map { PlatformHTML.stripTags($0) } ?? "Vidéo"
        if let r = title.range(of: " @ SpankBang") { title = String(title[..<r.lowerBound]) }
        let thumb = VideoThumbFix.clean(PlatformHTML.firstCapture("<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"", in: html), platform: .spankbang)
        let duration = PlatformHTML.normalizeDuration(PlatformHTML.firstCapture("<meta[^>]+property=\"video:duration\"[^>]+content=\"([^\"]+)\"", in: html).map { PlatformHTML.stripTags($0) })
        guard uploader != nil || title != "Vidéo" else { return nil }
        return Video.platformVideo(platform: .spankbang,
                                   id: id,
                                   title: title.isEmpty ? "Vidéo" : title,
                                   duration: duration,
                                   thumb: thumb,
                                   pageURL: pageURL,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath)
    }

    /// V5.3.0 : nom, icône et statistiques d'un profil SpankBang.
    func profileInfo(profile: ProfileResult) async throws -> PlatformProfileInfo? {
        let rawPath = profile.path.isEmpty ? "\(base)/profile/\(platformQueryEncode(profile.name))/" : profile.path
        let pageURL = rawPath.hasPrefix("http") ? rawPath : base + (rawPath.hasPrefix("/") ? rawPath : "/" + rawPath)
        let html = try await PlatformHTTPClient.shared.html(pageURL, platform: .spankbang, headers: ["Referer": "\(base)/"])
        let avatar = VideoThumbFix.clean(PlatformHTML.firstCapture("class=\"[^\"]*(?:avatar|profile-pic|profile_pic)[^\"]*\"[\\s\\S]{0,600}?<img[^>]+src=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"", in: html), platform: .spankbang)
        let rawName = PlatformHTML.firstCapture("<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"", in: html)
            ?? PlatformHTML.firstCapture("<h1[^>]*>([\\s\\S]{0,160}?)</h1>", in: html)
        var name = rawName.map { PlatformHTML.stripTags($0) }
        if let r = name?.range(of: " @ SpankBang") { name = String(name![..<r.lowerBound]) }
        let videos = PlatformHTML.firstCapture("([0-9][0-9.,]*)\\s*(?:videos|Videos)", in: html).map { $0.trimmingCharacters(in: .whitespaces) }
        guard avatar != nil || name != nil || videos != nil else { return nil }
        return PlatformProfileInfo(name: name,
                                   avatarURL: avatar,
                                   coverURL: nil,
                                   bioText: nil,
                                   videoCountText: videos,
                                   viewsText: nil,
                                   subscribersText: nil,
                                   path: pageURL,
                                   kind: nil)
    }

    func profileVideos(profile: ProfileResult, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        let basePath = profile.path.isEmpty ? "\(base)/profile/\(platformQueryEncode(profile.name))" : profile.path
        let pageURL = basePath.hasPrefix("http") ? basePath : base + (basePath.hasPrefix("/") ? basePath : "/" + basePath)
        let url = pageURL + (pageURL.contains("?") ? "&" : "?") + "page=\(targetPage)"
        let html = try await PlatformHTTPClient.shared.html(url, platform: .spankbang, headers: ["Referer": "\(base)/"])
        let items = parseList(html: html)
        let next: String? = items.isEmpty ? nil : pageURL + (pageURL.contains("?") ? "&" : "?") + "page=\(targetPage + 1)"
        return PlatformPage(items: items, hasMore: next != nil && targetPage < 100, nextURL: next)
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        let path = video.url ?? "\(base)/\(video.videoID)/video/"
        let pageURL = path.hasPrefix("http") ? path : base + (path.hasPrefix("/") ? path : "/" + path)
        var html = try await PlatformHTTPClient.shared.html(pageURL, platform: .spankbang, headers: ["Referer": "\(base)/"])
        html = html.replacingOccurrences(of: "\\/", with: "/")
        let rawURLs = PlatformHTML.allCaptures("https?://[^\"'\\s<>]+?\\.m3u8[^\"'\\s<>]*", in: html)
        let decoded = rawURLs.map { PlatformHTML.decodeEntities($0) }
        // Le master (toutes qualités) contient « master.m3u8 ».
        let ordered = decoded.filter { $0.contains("master.m3u8") } + decoded.filter { !$0.contains("master.m3u8") }
        var options: [StreamOption] = []
        var seen = Set<String>()
        for raw in ordered {
            guard seen.insert(raw.lowercased()).inserted, let url = URL(string: raw) else { continue }
            let quality = raw.contains("master") ? "HLS" : "HLS"
            options.append(StreamOption(url: url, quality: quality, kind: .hls,
                                        headers: ["Referer": pageURL]))
            if options.count >= 3 { break }
        }
        if options.isEmpty { throw PlatformError.noData }
        return options
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        .failure("Connexion native non disponible pour SpankBang. Utilisez la connexion par navigateur.")
    }

    // MARK: - Parsing

    private func parseList(html: String) -> [Video] {
        let matches = PlatformHTML.matchRanges("data-testid=\"video-item\"", in: html)
        guard !matches.isEmpty else { return [] }
        let ns = html as NSString
        let length = ns.length
        var seen = Set<String>()
        var out: [Video] = []
        for (idx, match) in matches.enumerated() {
            let start = match.range.location
            var end = min(length, start + 7000)
            if idx + 1 < matches.count { end = min(end, matches[idx + 1].range.location) }
            guard end > start else { continue }
            let window = ns.substring(with: NSRange(location: start, length: end - start))
            let idValue = PlatformHTML.firstCapture("data-id=\"([0-9]+)\"", in: window)
                ?? PlatformHTML.firstCapture("handleMenuClick\\(([0-9]+)", in: window)
                ?? ""
            let href = PlatformHTML.firstCapture("href=\"(/[^\"]+/video/[^\"]+)\"", in: window) ?? ""
            let id = !idValue.isEmpty ? idValue : href
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            let titleRaw = PlatformHTML.firstCapture("<a[^>]*href=\"[^\"]*video/[^\"]*\"[^>]*title=\"([^\"]+)\"", in: window)
                ?? PlatformHTML.firstCapture("<img[^>]*alt=\"([^\"]+)\"", in: window)
                ?? "Vidéo"
            let title = PlatformHTML.stripTags(titleRaw)
            let thumb = PlatformHTML.firstCapture("<img[^>]*src=\"(https://[^\"]+)\"", in: window)
                .flatMap { PlatformHTML.absoluteURL($0, base: base) }
            let viewsRaw = PlatformHTML.firstCapture("<span[^>]*data-testid=\"views\"[^>]*>[\\s\\S]{0,500}?<span[^>]*>([^<]+)</span>[\\s\\S]{0,40}?</span>", in: window)
                ?? PlatformHTML.firstCapture("data-testid=\"views\"[^>]*>([\\s\\S]{0,60})", in: window)
            let views = PlatformHTML.parseViews(viewsRaw.map { PlatformHTML.stripTags($0) })
            let durationRaw = PlatformHTML.firstCapture("data-duration=\"([^\"]+)\"", in: window)
                ?? PlatformHTML.firstCapture("<span[^>]*class=\"[^\"]*(?:duration|time)[^\"]*\"[^>]*>([^<]+)</span>", in: window)
            let duration = PlatformHTML.normalizeDuration(durationRaw.map { PlatformHTML.stripTags($0) })
            let pageURL = href.isEmpty ? "\(base)/\(id)/video/" : base + href
            out.append(Video.platformVideo(platform: .spankbang,
                                           id: String(id.prefix(80)),
                                           title: title.isEmpty ? "Vidéo" : title,
                                           duration: duration,
                                           views: views,
                                           thumb: thumb,
                                           pageURL: pageURL))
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
