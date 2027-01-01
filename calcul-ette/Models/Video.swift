//
//  Video.swift
//  calcul'ette
//
//  V28: Clean models - zero external dependencies
//

import Foundation

struct Video: Codable, Identifiable {
    let video_id: String
    let title: String?
    let duration: String?
    let views: Int?
    let rating: Double?
    let ratings: Int?
    let publish_date: String?
    let thumb: String?
    let default_thumb: String?
    let thumbs: [Thumb]?
    let tags: [Tag]?
    let pornstars: [Pornstar]?
    let categories: [Category]?
    let url: String?
    let segment: String?
    /// V5.0.0 : plateforme d'origine. Pornhub par défaut (rétrocompatible avec les
    /// historiques, favoris et caches existants qui ne contiennent pas la clé).
    var platform: PlatformID
    /// V5.2.0 : page du compte qui a publié la vidéo (site partenaire), si connue.
    var uploaderPath: String?
    /// V5.3.0 : icône du compte qui a publié la vidéo (site partenaire), si connue.
    var uploaderAvatar: String?

    var id: String { video_id }
    var videoID: String { video_id }
    /// Identifiant unique global : deux sites peuvent avoir le même identifiant local.
    var globalID: String { "\(platform.rawValue):\(video_id)" }
    /// V5.2.0 : nom du compte qui a publié la vidéo (stocké dans `pornstars` pour les sites partenaires).
    var uploaderName: String? {
        guard let n = pornstars?.first?.pornstar_name, !n.isEmpty else { return nil }
        return n
    }
    /// V5.2.0 : lien public de la vidéo (utilisé par Partager et le coffre incognito).
    var shareLink: String {
        if let u = url, !u.isEmpty { return u }
        switch platform {
        case .pornhub: return "https://www.pornhub.com/view_video.php?viewkey=\(video_id)"
        case .thisvid: return "https://thisvid.com/videos/\(video_id)/"
        case .xvideos: return "https://www.xvideos.com/video.\(video_id)/"
        case .xhamster: return "https://xhamster.com/videos/\(video_id)"
        case .redtube: return "https://www.redtube.com/\(video_id)"
        case .spankbang: return "https://spankbang.com/\(video_id)/video/"
        case .eporner: return "https://www.eporner.com/video-\(video_id)/"
        }
    }

    init(video_id: String, title: String?, duration: String?, views: Int?, rating: Double?, ratings: Int?,
         publish_date: String?, thumb: String?, default_thumb: String?, thumbs: [Thumb]?, tags: [Tag]?,
         pornstars: [Pornstar]?, categories: [Category]?, url: String?, segment: String?,
         platform: PlatformID = .pornhub, uploaderPath: String? = nil, uploaderAvatar: String? = nil) {
        self.video_id = video_id
        self.title = title
        self.duration = duration
        self.views = views
        self.rating = rating
        self.ratings = ratings
        self.publish_date = publish_date
        self.thumb = thumb
        self.default_thumb = default_thumb
        self.thumbs = thumbs
        self.tags = tags
        self.pornstars = pornstars
        self.categories = categories
        self.url = url
        self.segment = segment
        self.platform = platform
        self.uploaderPath = uploaderPath
        self.uploaderAvatar = uploaderAvatar
    }

    private enum CodingKeys: String, CodingKey {
        case video_id, title, duration, views, rating, ratings, publish_date
        case thumb, default_thumb, thumbs, tags, pornstars, categories, url, segment, platform, uploaderPath, uploaderAvatar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        video_id = try c.decode(String.self, forKey: .video_id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        duration = try c.decodeIfPresent(String.self, forKey: .duration)
        views = try c.decodeIfPresent(Int.self, forKey: .views)
        rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        ratings = try c.decodeIfPresent(Int.self, forKey: .ratings)
        publish_date = try c.decodeIfPresent(String.self, forKey: .publish_date)
        thumb = try c.decodeIfPresent(String.self, forKey: .thumb)
        default_thumb = try c.decodeIfPresent(String.self, forKey: .default_thumb)
        thumbs = try c.decodeIfPresent([Thumb].self, forKey: .thumbs)
        tags = try c.decodeIfPresent([Tag].self, forKey: .tags)
        pornstars = try c.decodeIfPresent([Pornstar].self, forKey: .pornstars)
        categories = try c.decodeIfPresent([Category].self, forKey: .categories)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        segment = try c.decodeIfPresent(String.self, forKey: .segment)
        do {
            platform = (try c.decodeIfPresent(PlatformID.self, forKey: .platform)) ?? .pornhub
        } catch {
            platform = .pornhub
        }
        uploaderPath = try? c.decodeIfPresent(String.self, forKey: .uploaderPath)
        uploaderAvatar = try? c.decodeIfPresent(String.self, forKey: .uploaderAvatar)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(video_id, forKey: .video_id)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(duration, forKey: .duration)
        try c.encodeIfPresent(views, forKey: .views)
        try c.encodeIfPresent(rating, forKey: .rating)
        try c.encodeIfPresent(ratings, forKey: .ratings)
        try c.encodeIfPresent(publish_date, forKey: .publish_date)
        try c.encodeIfPresent(thumb, forKey: .thumb)
        try c.encodeIfPresent(default_thumb, forKey: .default_thumb)
        try c.encodeIfPresent(thumbs, forKey: .thumbs)
        try c.encodeIfPresent(tags, forKey: .tags)
        try c.encodeIfPresent(pornstars, forKey: .pornstars)
        try c.encodeIfPresent(categories, forKey: .categories)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(segment, forKey: .segment)
        try c.encode(platform, forKey: .platform)
        try c.encodeIfPresent(uploaderPath, forKey: .uploaderPath)
        try c.encodeIfPresent(uploaderAvatar, forKey: .uploaderAvatar)
    }
}

struct VideosResponseModel: Codable {
    let videos: [Video]
}

struct VideoResult: Codable {
    let video: Video
}

struct Thumb: Codable {
    let size: String?
    let width: String?
    let height: String?
    let src: String?
}

struct Tag: Codable {
    let tag_name: String
}

struct Pornstar: Codable {
    let pornstar_name: String
}

struct Category: Codable {
    let category: String
}

struct ProfileResult: Identifiable, Codable {
    let id: String
    let name: String
    let kind: ProfileKind
    let avatarURL: String?
    let videoCountText: String?
    let viewsText: String?
    let path: String
    /// V5.0.0 : plateforme d'origine (Pornhub par défaut, rétrocompatible).
    var platform: PlatformID

    var globalID: String { "\(platform.rawValue):\(id)" }

    init(id: String, name: String, kind: ProfileKind, avatarURL: String?, videoCountText: String?,
         viewsText: String?, path: String, platform: PlatformID = .pornhub) {
        self.id = id
        self.name = name
        self.kind = kind
        self.avatarURL = avatarURL
        self.videoCountText = videoCountText
        self.viewsText = viewsText
        self.path = path
        self.platform = platform
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, avatarURL, videoCountText, viewsText, path, platform
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = (try? c.decodeIfPresent(ProfileKind.self, forKey: .kind)) ?? .pornstars
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        videoCountText = try c.decodeIfPresent(String.self, forKey: .videoCountText)
        viewsText = try c.decodeIfPresent(String.self, forKey: .viewsText)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        do {
            platform = (try c.decodeIfPresent(PlatformID.self, forKey: .platform)) ?? .pornhub
        } catch {
            platform = .pornhub
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(avatarURL, forKey: .avatarURL)
        try c.encodeIfPresent(videoCountText, forKey: .videoCountText)
        try c.encodeIfPresent(viewsText, forKey: .viewsText)
        try c.encode(path, forKey: .path)
        try c.encode(platform, forKey: .platform)
    }
}

enum ProfileKind: String, Codable, CaseIterable {
    case pornstars = "Stars"
    case models = "Modèles"
    case channels = "Chaînes"

    var label: String { rawValue }
    var systemImage: String {
        switch self {
        case .pornstars: return "person.fill"
        case .models: return "person.2.fill"
        case .channels: return "tv.fill"
        }
    }
}

struct AccountPlaylist: Identifiable {
    let id: String
    let title: String
    let thumbURL: String?
    let videoCount: Int
    let url: String
}

enum AccountSection {
    case favorites
    case history
    case playlists
    case subscriptions

    func path(username: String, page: Int) -> String {
        switch self {
        case .favorites: return "users/\(username)/videos/favorites?page=\(page)"
        case .history: return "users/\(username)/videos/recent?page=\(page)"
        case .playlists: return "users/\(username)/playlists?page=\(page)"
        case .subscriptions: return "users/\(username)/subscriptions?page=\(page)"
        }
    }
}

struct SearchFilters {
    var category: String?
    var categoryLabel: String?
    var sort: VideoSort = .relevant
    var minimumRating: Int = 0
    var minimumDurationMinutes: Int = 0
    var onlyHD: Bool = false
    /// V5.1.0 : filtre par plateforme (uniquement un site activé, nil = toutes).
    var platform: PlatformID? = nil
}

enum VideoSort: String, CaseIterable {
    case relevant = "Pertinence"
    case views = "Vues"
    case rating = "Note"
    case newest = "Plus récent"
    case longest = "Plus long"

    var label: String { rawValue }
}

struct TrendingSection {
    enum Kind { case hot, mostViewed, topAmateurs, topChannels, recentlyFeatured }
    let title: String
    let videos: [Video]
    let kind: Kind
}

struct SearchSuggestions: Codable {
    var queries: [String] = []
    var albums: [String] = []
    var pornstars: [SearchSuggestionProfile] = []
    var models: [SearchSuggestionProfile] = []
    var channels: [SearchSuggestionChannel] = []
    var gifs: [String] = []
    var categorySuggestion: [String] = []
    var popularSearches: [String] = []
    var isDdBannedWord: String? = nil
    var experimentId: String? = nil

    private enum CodingKeys: String, CodingKey {
        case queries, albums, pornstars, models, channels, gifs
        case categorySuggestion, popularSearches, isDdBannedWord, experimentId
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queries = (try? c.decodeIfPresent([String].self, forKey: .queries)) ?? []
        albums = (try? c.decodeIfPresent([String].self, forKey: .albums)) ?? []
        pornstars = (try? c.decodeIfPresent([SearchSuggestionProfile].self, forKey: .pornstars)) ?? []
        models = (try? c.decodeIfPresent([SearchSuggestionProfile].self, forKey: .models)) ?? []
        channels = (try? c.decodeIfPresent([SearchSuggestionChannel].self, forKey: .channels)) ?? []
        gifs = (try? c.decodeIfPresent([String].self, forKey: .gifs)) ?? []
        categorySuggestion = (try? c.decodeIfPresent([String].self, forKey: .categorySuggestion)) ?? []
        popularSearches = (try? c.decodeIfPresent([String].self, forKey: .popularSearches)) ?? []
        isDdBannedWord = try? c.decodeIfPresent(String.self, forKey: .isDdBannedWord)
        experimentId = try? c.decodeIfPresent(String.self, forKey: .experimentId)
    }
}

struct SearchSuggestionProfile: Codable {
    let slug: String
    let name: String
    let rank: Int?
    let id: Int?
}

struct SearchSuggestionChannel: Codable {
    let slug: String
    let name: String
    let rank: Int?
    let id: Int?
}

extension Video {
    /// V5.0.0 : fabrique une vidéo pour une plateforme autre que Pornhub (ou Pornhub).
    static func platformVideo(platform: PlatformID,
                              id: String,
                              title: String,
                              duration: String? = nil,
                              views: Int? = nil,
                              rating: Double? = nil,
                              thumb: String? = nil,
                              pageURL: String?,
                              uploader: String? = nil,
                              uploaderPath: String? = nil,
                              uploaderAvatar: String? = nil) -> Video {
        let stars: [Pornstar]? = {
            guard let u = uploader, !u.isEmpty else { return nil }
            return [Pornstar(pornstar_name: u)]
        }()
        let thumbItems: [Thumb]? = thumb.map { [Thumb(size: "480x270", width: "480", height: "270", src: $0)] }
        return Video(video_id: id, title: title, duration: duration, views: views, rating: rating, ratings: nil,
                     publish_date: nil, thumb: thumb, default_thumb: thumb, thumbs: thumbItems, tags: nil,
                     pornstars: stars, categories: nil, url: pageURL, segment: "straight", platform: platform,
                     uploaderPath: uploaderPath, uploaderAvatar: uploaderAvatar)
    }
}
