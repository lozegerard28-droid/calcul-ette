//
//  RedTubeProvider.swift
//  calcul-ette
//
//  V5.0.0 : provider RedTube via l'API publique `api.redtube.com` (recherche paginée
//  vérifiée : 20 vidéos/page, pages 1/2 distinctes ; recherche vide = liste pour les
//  recommandations). Flux : `mediaDefinition` de la page vidéo → endpoint `/media/hls`
//  ou `/media/mp4` → URLs réelles (HLS vérifié HTTP 206).
//

import Foundation

final class RedTubeProvider: PlatformProvider {

    let platform: PlatformID = .redtube
    private let base = "https://www.redtube.com"
    private let apiBase = "https://api.redtube.com/"

    func searchVideos(query: String, filters: SearchFilters, page: Int, nextURL: String?) async throws -> PlatformPage<Video> {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPage = max(1, page)
        if let nextURL = nextURL, !nextURL.isEmpty {
            return try await fetchSearchPage(urlString: nextURL, page: targetPage, filters: filters)
        }
        var comps = URLComponents(string: apiBase)
        var items: [URLQueryItem] = [
            URLQueryItem(name: "data", value: "redtube.Videos.searchVideos"),
            URLQueryItem(name: "output", value: "json"),
            URLQueryItem(name: "search", value: term),
            URLQueryItem(name: "page", value: "\(targetPage)"),
            URLQueryItem(name: "thumbsize", value: "all")
        ]
        switch filters.sort {
        case .newest: items.append(URLQueryItem(name: "ordering", value: "newest"))
        case .views: items.append(URLQueryItem(name: "ordering", value: "mostviewed"))
        case .rating: items.append(URLQueryItem(name: "ordering", value: "rating"))
        default: break
        }
        comps?.queryItems = items
        guard let url = comps?.url?.absoluteString else { throw PlatformError.badURL }
        return try await fetchSearchPage(urlString: url, page: targetPage, filters: filters)
    }

    private func fetchSearchPage(urlString: String, page: Int, filters: SearchFilters) async throws -> PlatformPage<Video> {
        let data = try await PlatformHTTPClient.shared.json(urlString, platform: .redtube)
        let items = parseVideos(data: data)
        var filtered = items
        if filters.minimumDurationMinutes > 0 {
            filtered = filtered.filter { durationMinutes($0.duration) >= filters.minimumDurationMinutes }
        }
        var next: String? = nil
        if !filtered.isEmpty, page < 100 {
            // Reconstruit l'URL de la page suivante avec les mêmes paramètres.
            if var comps = URLComponents(string: urlString) {
                var q = comps.queryItems ?? []
                if let idx = q.firstIndex(where: { $0.name == "page" }) {
                    q[idx] = URLQueryItem(name: "page", value: "\(page + 1)")
                } else {
                    q.append(URLQueryItem(name: "page", value: "\(page + 1)"))
                }
                comps.queryItems = q
                next = comps.url?.absoluteString
            }
        }
        return PlatformPage(items: filtered, hasMore: next != nil, nextURL: next)
    }

    func recommendations(mode: ModernAPIService.RecommendationFeedMode, page: Int) async throws -> PlatformPage<Video> {
        let targetPage = max(1, page)
        var items: [URLQueryItem] = [
            URLQueryItem(name: "data", value: "redtube.Videos.searchVideos"),
            URLQueryItem(name: "output", value: "json"),
            URLQueryItem(name: "search", value: ""),
            URLQueryItem(name: "page", value: "\(targetPage)"),
            URLQueryItem(name: "thumbsize", value: "all")
        ]
        if mode == .recent || mode == .forYou {
            items.append(URLQueryItem(name: "ordering", value: "newest"))
        }
        var comps = URLComponents(string: apiBase)
        comps?.queryItems = items
        guard let url = comps?.url?.absoluteString else { throw PlatformError.badURL }
        return try await fetchSearchPage(urlString: url, page: targetPage, filters: SearchFilters())
    }

    func fetchStreams(video: Video) async throws -> [StreamOption] {
        let pageURL = video.url ?? "\(base)/\(video.videoID)"
        var html = try await PlatformHTTPClient.shared.html(pageURL, platform: .redtube, headers: ["Referer": "\(base)/"])
        html = html.replacingOccurrences(of: "\\/", with: "/")
        var endpoints: [String] = []
        if let json = PlatformHTML.jsonArray(after: "mediaDefinition:", in: html) {
            if let data = json.data(using: .utf8),
               let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                for entry in array {
                    if let raw = entry["videoUrl"] as? String, !raw.isEmpty {
                        if raw.hasPrefix("http") {
                            endpoints.append(raw)
                        } else if raw.hasPrefix("/") {
                            endpoints.append(base + raw)
                        } else {
                            endpoints.append(base + "/" + raw)
                        }
                    }
                }
            }
        }
        // Repli : URLs directes présentes dans le HTML.
        if endpoints.isEmpty {
            endpoints = PlatformHTML.allCaptures("https?://[^\"'\\s<>]+?\\.mp4[^\"'\\s<>]*", in: html)
        }
        var options: [StreamOption] = []
        var seen = Set<String>()
        for endpoint in endpoints.prefix(4) {
            guard let endpointURL = URL(string: endpoint) else { continue }
            // Certains endpoints `/media/hls` ou `/media/mp4` renvoient un JSON de qualités.
            if endpoint.contains("/media/") {
                if let data = try? await PlatformHTTPClient.shared.json(endpoint, platform: .redtube,
                                                                        headers: ["Referer": pageURL]),
                   let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                    for media in array {
                        guard let raw = media["videoUrl"] as? String, !raw.isEmpty,
                              let url = URL(string: PlatformHTML.decodeEntities(raw)) else { continue }
                        let format = (media["format"] as? String)?.lowercased() ?? ""
                        let kind: StreamKind = format == "hls" || raw.lowercased().contains(".m3u8") ? .hls : .mp4
                        let quality = (media["quality"] as? String) ?? (kind == .hls ? "HLS" : "MP4")
                        guard seen.insert(raw.lowercased()).inserted else { continue }
                        options.append(StreamOption(url: url, quality: quality, kind: kind,
                                                    headers: ["Referer": pageURL]))
                    }
                }
            } else {
                let isHLS = endpoint.lowercased().contains(".m3u8")
                guard seen.insert(endpoint.lowercased()).inserted else { continue }
                options.append(StreamOption(url: endpointURL, quality: isHLS ? "HLS" : "MP4",
                                            kind: isHLS ? .hls : .mp4, headers: ["Referer": pageURL]))
            }
        }
        // Priorité au HLS (plus fiable), puis mp4.
        options.sort { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .hls }
            return lhs.quality < rhs.quality
        }
        if options.isEmpty { throw PlatformError.noData }
        return Array(options.prefix(6))
    }

    func loginNative(identifier: String, password: String) async -> PlatformLoginResult {
        .failure("Connexion native non disponible pour RedTube. Utilisez la connexion par navigateur.")
    }

    // MARK: - Parsing

    private func parseVideos(data: Data) -> [Video] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = root["videos"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var out: [Video] = []
        for entry in entries {
            guard let v = entry["video"] as? [String: Any] else { continue }
            let id: String
            if let number = v["video_id"] as? NSNumber { id = number.stringValue }
            else if let text = v["video_id"] as? String { id = text }
            else { continue }
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            let title = PlatformHTML.stripTags((v["title"] as? String) ?? "Vidéo")
            let duration = PlatformHTML.normalizeDuration(v["duration"] as? String)
            let views = (v["views"] as? NSNumber)?.intValue ?? Int((v["views"] as? String) ?? "")
            var rating: Double? = nil
            if let r = v["rating"] as? NSNumber { rating = r.doubleValue }
            else if let r = v["rating"] as? String { rating = Double(r) }
            let thumb = (v["default_thumb"] as? String) ?? (v["thumb"] as? String)
            let pageURL = (v["url"] as? String) ?? "\(base)/\(id)"
            out.append(Video.platformVideo(platform: .redtube,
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
