//
//  UserBookmarks_V39.swift
//  calcul'ette
//
//  V39: Local video bookmarks + strict launch-only watch history (`recordWatchedVideo`)
//  triggered ONLY when a video is actually played (never when merely opening its fiche).
//

import Foundation

extension Notification.Name {
    static let didUpdateWatchHistory = Notification.Name("didUpdateWatchHistory_V39")
}

final class UserBookmarks {
    static let shared = UserBookmarks()
    private init() {}

    private let videoKey = "savedVideos"
    private let starKey = "savedStars"
    private let historyKey = "watchedVideos_V39"
    private let hiddenHistoryKey = "hiddenHistoryIDs_V4619"
    private let watchDatesKey = "watchDates_V50"
    private let maxHistoryCount = 250

    // MARK: - Bookmarks / Favorites

    func saveVideoToBookmark(video: Video) {
        // V5.0.0 : aucun favori enregistré depuis l'incognito (aucun lien avec le mode normal).
        guard !IncognitoManager.shared.isActive else { return }
        var videos = getSavedVideos()
        if !videos.contains(where: { $0.globalID == video.globalID }) {
            videos.insert(video, at: 0)
            persist(videos)
        }
    }

    func removeVideoBookmark(video: Video) {
        guard !IncognitoManager.shared.isActive else { return }
        var videos = getSavedVideos()
        videos.removeAll { $0.globalID == video.globalID }
        persist(videos)
    }

    func checkVideoBookmarksContain(_ video: Video) -> Bool {
        getSavedVideos().contains { $0.globalID == video.globalID }
    }

    func getSavedVideos() -> [Video] {
        guard let data = UserDefaults.standard.data(forKey: videoKey),
              let videos = try? JSONDecoder().decode([Video].self, from: data) else { return [] }
        return videos
    }

    private func persist(_ videos: [Video]) {
        if let data = try? JSONEncoder().encode(videos) {
            UserDefaults.standard.set(data, forKey: videoKey)
        }
    }

    // MARK: - Launch-Only Watch History

    func recordWatchedVideo(_ video: Video) {
        guard !video.videoID.isEmpty else { return }
        // V4.6.17 Incognito : aucun historique de visionnage local (rien n'est écrit).
        guard !IncognitoManager.shared.isActive else { return }
        // V4.6.19 : revoir une vidéo supprimée de l'historique la fait réapparaître.
        // V5.3.0 : identifiant global uniquement (plus de collision entre plateformes).
        // V5.4.0 : retire aussi l'ancien identifiant brut Pornhub (masquage des versions
        // précédentes), sinon une vidéo Pornhub supprimée restait masquée après relecture.
        if video.platform == .pornhub {
            removeHiddenHistoryIDs([video.globalID, video.videoID])
        } else {
            removeHiddenHistoryIDs([video.globalID])
        }
        // V5.0.0 : date de lecture réelle pour fusionner et trier l'historique multi-sites.
        var dates = watchDates()
        dates[video.globalID] = Date()
        if dates.count > 1000 {
            let sorted = dates.sorted { $0.value > $1.value }.prefix(800)
            dates = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
        persistWatchDates(dates)
        var list = getWatchedVideos()
        list.removeAll { $0.globalID == video.globalID }
        list.insert(video, at: 0)
        if list.count > maxHistoryCount {
            list = Array(list.prefix(maxHistoryCount))
        }
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
        }
    }

    func getWatchedVideos() -> [Video] {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let videos = try? JSONDecoder().decode([Video].self, from: data) else { return [] }
        return videos
    }

    /// V4.6.19 : supprime tout l'historique local et masque aussi les entrées du compte
    /// déjà supprimées (pour qu'elles ne réapparaissent pas si le serveur les renvoie).
    func clearWatchedVideos(hiding ids: [String] = []) {
        let local = getWatchedVideos()
        let localIDs = local.map { $0.globalID }
        let all = Set(localIDs + ids).filter { !$0.isEmpty }
        if !all.isEmpty { addHiddenHistoryIDs(Array(all)) }
        UserDefaults.standard.removeObject(forKey: historyKey)
        UserDefaults.standard.removeObject(forKey: watchDatesKey)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
        }
    }

    // MARK: - V4.6.19 Suppression d'une entrée d'historique

    func removeWatchedVideo(_ video: Video) {
        guard !video.videoID.isEmpty else { return }
        var list = getWatchedVideos()
        let before = list.count
        list.removeAll { $0.globalID == video.globalID }
        if list.isEmpty {
            UserDefaults.standard.removeObject(forKey: historyKey)
        } else if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
        var dates = watchDates()
        dates.removeValue(forKey: video.globalID)
        // V5.6.0 : retire aussi les anciennes clés de date Pornhub (identifiant brut).
        if video.platform == .pornhub {
            dates.removeValue(forKey: video.videoID)
            dates.removeValue(forKey: "pornhub:" + video.videoID)
        }
        persistWatchDates(dates)
        addHiddenHistoryIDs([video.globalID])
        if list.count != before {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
            }
        }
    }

    /// Supprime une vidéo de l'historique local (et la masque localement si le
    /// serveur la renvoie encore après une suppression de compte impossible).
    func removeWatchedVideo(id: String) {
        guard !id.isEmpty else { return }
        var list = getWatchedVideos()
        let before = list.count
        list.removeAll { $0.videoID == id || $0.globalID == id }
        if list.isEmpty {
            UserDefaults.standard.removeObject(forKey: historyKey)
        } else if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
        addHiddenHistoryIDs([id])
        var dates = watchDates()
        dates.removeValue(forKey: id)
        if !id.contains(":") { dates.removeValue(forKey: "pornhub:" + id) }
        persistWatchDates(dates)
        if list.count != before {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
            }
        }
    }

    /// V5.0.0 : date de lecture locale d'une vidéo (nil si inconnue, ex. historique venu du compte).
    func watchedDate(for id: String) -> Date? {
        guard !id.isEmpty else { return nil }
        return watchDates()[id]
    }

    private func watchDates() -> [String: Date] {
        guard let data = UserDefaults.standard.data(forKey: watchDatesKey),
              let map = try? JSONDecoder().decode([String: Date].self, from: data) else { return [:] }
        return map
    }

    private func persistWatchDates(_ map: [String: Date]) {
        if map.isEmpty {
            UserDefaults.standard.removeObject(forKey: watchDatesKey)
        } else if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: watchDatesKey)
        }
    }

    func isHistoryHidden(id: String) -> Bool {
        let hidden = hiddenHistoryIDs()
        if hidden.contains(id) { return true }
        // Rétrocompatibilité : les anciennes versions masquaient l'identifiant brut Pornhub.
        if id.hasPrefix("pornhub:") { return hidden.contains(String(id.dropFirst("pornhub:".count))) }
        return false
    }

    /// V5.3.0 : masquage par identifiant global (et ancien identifiant brut pour Pornhub seulement).
    func isHistoryHidden(video: Video) -> Bool {
        let hidden = hiddenHistoryIDs()
        if hidden.contains(video.globalID) { return true }
        if video.platform == .pornhub && hidden.contains(video.videoID) { return true }
        return false
    }

    func filterHiddenHistory(_ videos: [Video]) -> [Video] {
        let hidden = hiddenHistoryIDs()
        guard !hidden.isEmpty else { return videos }
        return videos.filter { v in
            if hidden.contains(v.globalID) { return false }
            if v.platform == .pornhub && hidden.contains(v.videoID) { return false }
            return true
        }
    }

    private func hiddenHistoryIDs() -> Set<String> {
        Set(hiddenHistoryIDList())
    }

    /// V5.4.0 : liste ordonnée (les plus anciens identifiants en premier).
    private func hiddenHistoryIDList() -> [String] {
        UserDefaults.standard.stringArray(forKey: hiddenHistoryKey) ?? []
    }

    private func addHiddenHistoryIDs(_ ids: [String]) {
        var list = hiddenHistoryIDList()
        var set = Set(list)
        for id in ids where !id.isEmpty && set.insert(id).inserted {
            list.append(id)
        }
        // V5.4.0 : conserve les 2000 derniers identifiants dans l'ordre (avant, un Set
        // était tronqué dans un ordre aléatoire et pouvait faire réapparaître des entrées).
        if list.count > 2000 { list = Array(list.suffix(2000)) }
        UserDefaults.standard.set(list, forKey: hiddenHistoryKey)
    }

    private func removeHiddenHistoryIDs(_ ids: [String]) {
        let current = hiddenHistoryIDList()
        guard !current.isEmpty else { return }
        let remove = Set(ids)
        let kept = current.filter { !remove.contains($0) }
        if kept.count != current.count {
            UserDefaults.standard.set(kept, forKey: hiddenHistoryKey)
        }
    }

    // MARK: - Star Bookmarks

    func saveStarToBookmark(star: ProfileResult) {
        guard !IncognitoManager.shared.isActive else { return }
        var stars = getSavedStars()
        if !stars.contains(where: { $0.globalID == star.globalID }) {
            stars.append(star)
            persistStars(stars)
        }
    }

    func removeStarBookmark(star: ProfileResult) {
        guard !IncognitoManager.shared.isActive else { return }
        var stars = getSavedStars()
        stars.removeAll { $0.globalID == star.globalID }
        persistStars(stars)
    }

    func checkStarBookmarksContain(_ star: ProfileResult) -> Bool {
        getSavedStars().contains { $0.globalID == star.globalID }
    }

    func getSavedStars() -> [ProfileResult] {
        guard let data = UserDefaults.standard.data(forKey: starKey),
              let stars = try? JSONDecoder().decode([ProfileResult].self, from: data) else { return [] }
        return stars
    }

    private func persistStars(_ stars: [ProfileResult]) {
        if let data = try? JSONEncoder().encode(stars) {
            UserDefaults.standard.set(data, forKey: starKey)
        }
    }
}
