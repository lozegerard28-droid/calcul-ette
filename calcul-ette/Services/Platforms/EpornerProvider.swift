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
        case .forYou: order = "top-weekly"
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
