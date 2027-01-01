//
//  PlatformHTTP.swift
//  calcul'ette
//
//  V5.0.0 : outils de parsing HTML/JSON et client HTTP commun à toutes les plateformes.
//  - Mode normal : URLSession.shared (cookies du compte du site concerné).
//  - Incognito : session éphémère dédiée à l'ouverture en cours (aucun cookie de
//    compte, aucun cache disque, aucun stockage), recréée à chaque ouverture et
//    détruite à la fermeture. Aucun journal.
//  - Limitation douce : une requête à la fois par plateforme avec un délai minimal.
//

import Foundation

// MARK: - Parsing helpers

enum PlatformHTML {

    static func decodeEntities(_ raw: String) -> String {
        guard raw.contains("&") else { return raw }
        var s = raw
        let named: [(String, String)] = [
            ("&quot;", "\""), ("&#039;", "'"), ("&#39;", "'"),
            ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "),
            ("&rsquo;", "'"), ("&lsquo;", "'"), ("&hellip;", "…"), ("&mdash;", "—"),
            ("&#x27;", "'"), ("&#x2F;", "/"), ("&#47;", "/"),
            // V5.6.0 : &amp; décodé en dernier pour ne pas décoder deux fois (« &amp;quot; »).
            ("&amp;", "&")
        ]
        for (entity, value) in named {
            s = s.replacingOccurrences(of: entity, with: value)
        }
        // Entités numériques restantes (&#123;).
        if let regex = try? NSRegularExpression(pattern: "&#([0-9]{1,5});") {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                guard match.numberOfRanges > 1 else { continue }
                let num = ns.substring(with: match.range(at: 1))
                if let code = UInt32(num), let scalar = Unicode.Scalar(code) {
                    s = (s as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return s
    }

    /// Décode une chaîne JSON échappée (guillemets exclus) : `\/`, `\uXXXX`, guillemets…
    static func decodeJSONString(_ raw: String) -> String {
        if let data = ("\"" + raw + "\"").data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return decoded
        }
        return raw.replacingOccurrences(of: "\\/", with: "/")
    }

    static func stripTags(_ raw: String) -> String {
        decodeEntities(raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    static func allCaptures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = text as NSString
        var out: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { continue }
            out.append(ns.substring(with: match.range(at: 1)))
        }
        return out
    }

    /// Normalise une URL relative / protocol-relative en URL absolue https.
    static func absoluteURL(_ raw: String?, base: String) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        s = decodeEntities(s)
        if s.hasPrefix("//") { return "https:" + s }
        if s.hasPrefix("http://") { return "https://" + String(s.dropFirst(7)) }
        if s.hasPrefix("https://") { return s }
        if s.hasPrefix("/") { return base + s }
        return base + "/" + s
    }

    static func secondsToDuration(_ seconds: Int) -> String {
        guard seconds > 0 else { return "" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// Convertit une durée texte (« 14 min », « 1 h 20 min », « 1:02:03 », « 818 ») en « mm:ss » / « h:mm:ss ».
    static func normalizeDuration(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.contains(":") { return raw }
        let lower = raw.lowercased()
        // V5.6.0 : heures / minutes / secondes (« 1 h 20 min », « 1h20min », « 14 min 30 s »…).
        for m in matchRanges("([0-9]+)\\s*h\\s*([0-9]{1,2})\\s*(?:m(?:in)?)?(?![0-9a-z])", in: lower) {
            if m.groups.count > 2, let h = Int(m.groups[1]), let mn = Int(m.groups[2]), mn < 60 {
                let total = h * 3600 + mn * 60
                if total > 0 { return secondsToDuration(total) }
            }
        }
        let hours = firstCapture("([0-9]+)\\s*(?:heures?|hours?|hrs?|h)", in: lower).flatMap { Int($0) }
        let minutes = firstCapture("([0-9]+)\\s*(?:minutes?|mins?|m)", in: lower).flatMap { Int($0) }
        let seconds = firstCapture("([0-9]+)\\s*(?:secondes?|seconds?|secs?|s)", in: lower).flatMap { Int($0) }
        if hours != nil || minutes != nil || seconds != nil {
            let total = (hours ?? 0) * 3600 + (minutes ?? 0) * 60 + (seconds ?? 0)
            return secondsToDuration(total)
        }
        if let value = Int(lower.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }.first ?? "") {
            return secondsToDuration(value)
        }
        return raw
    }

    /// V5.3.0 : nombre compact lisible (« 1,6 M », « 12 k ») pour les statistiques des sites partenaires.
    static func compactCount(_ value: Int) -> String? {
        guard value > 0 else { return nil }
        let n = Double(value)
        if value >= 1_000_000_000 { return String(format: "%.1f Md", n / 1_000_000_000).replacingOccurrences(of: ".0", with: "") }
        if value >= 1_000_000 { return String(format: "%.1f M", n / 1_000_000).replacingOccurrences(of: ".0", with: "") }
        if value >= 1_000 { return String(format: "%.0f k", n / 1_000) }
        return "\(value)"
    }

    static func parseViews(_ raw: String?) -> Int? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: " ", with: "")
        s = s.replacingOccurrences(of: ",", with: ".")
        s = s.replacingOccurrences(of: "\u{00a0}", with: "")
        var multiplier = 1.0
        if s.hasSuffix("k") { multiplier = 1_000; s.removeLast() }
        else if s.hasSuffix("m") { multiplier = 1_000_000; s.removeLast() }
        else if s.hasSuffix("b") { multiplier = 1_000_000_000; s.removeLast() }
        // Garde le premier nombre.
        if let regex = try? NSRegularExpression(pattern: "([0-9]+(?:\\.[0-9]+)?)") {
            let ns = s as NSString
            if let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                let numStr = ns.substring(with: m.range(at: 1))
                if let value = Double(numStr) {
                    return Int(value * multiplier)
                }
            }
        }
        return nil
    }

    /// Extrait le premier tableau JSON équilibré qui suit `marker` dans un texte HTML.
    static func jsonArray(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        let tail = text[range.upperBound...]
        guard let start = tail.firstIndex(of: "[") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < tail.endIndex {
            let ch = tail[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "[" { depth += 1 }
                else if ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        return String(tail[start...idx])
                    }
                }
            }
            idx = tail.index(after: idx)
        }
        return nil
    }

    /// Extrait le premier objet JSON équilibré qui suit `marker`.
    static func jsonObject(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        let tail = text[range.upperBound...]
        guard let start = tail.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < tail.endIndex {
            let ch = tail[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 { return String(tail[start...idx]) }
                }
            }
            idx = tail.index(after: idx)
        }
        return nil
    }

    /// Toutes les correspondances d'une expression régulière, avec leurs groupes
    /// (groups[0] = texte complet, groups[1...] = groupes capturés) et leur plage.
    static func matchRanges(_ pattern: String, in text: String) -> [(range: NSRange, groups: [String])] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = text as NSString
        let length = ns.length
        var out: [(range: NSRange, groups: [String])] = []
        for m in regex.matches(in: text, range: NSRange(location: 0, length: length)) {
            var groups: [String] = []
            for i in 0..<m.numberOfRanges {
                let r = m.range(at: i)
                if r.location == NSNotFound || r.location + r.length > length {
                    groups.append("")
                } else {
                    groups.append(ns.substring(with: r))
                }
            }
            out.append((m.range, groups))
        }
        return out
    }
}

// MARK: - Limitation douce par plateforme

private actor PlatformThrottle {
    private var lastFinished: [String: Date] = [:]
    private var busy: Set<String> = []

    func acquire(_ key: String, minInterval: TimeInterval) async throws {
        while busy.contains(key) {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        try Task.checkCancellation()
        busy.insert(key)
        if let last = lastFinished[key] {
            let remaining = minInterval - Date().timeIntervalSince(last)
            if remaining > 0 {
                do {
                    try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                } catch {
                    busy.remove(key)
                    throw error
                }
            }
        }
    }

    func release(_ key: String) {
        lastFinished[key] = Date()
        busy.remove(key)
    }
}

// MARK: - Client HTTP

final class PlatformHTTPClient {

    static let shared = PlatformHTTPClient()

    private let anonymousSession: URLSession
    private var incognitoSession: URLSession?
    private var incognitoToken = ""
    private let stateLock = NSLock()
    private let throttle = PlatformThrottle()

    private init() {
        anonymousSession = Self.makeEphemeralSession()
    }

    private static func makeEphemeralSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpCookieStorage = nil
        cfg.urlCache = URLCache(memoryCapacity: 2 * 1024 * 1024, diskCapacity: 0)
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 40
        return URLSession(configuration: cfg)
    }

    private func currentIncognitoSession() -> URLSession {
        let token = IncognitoManager.shared.sessionToken
        stateLock.lock()
        defer { stateLock.unlock() }
        if let session = incognitoSession, incognitoToken == token, !token.isEmpty {
            return session
        }
        incognitoSession?.invalidateAndCancel()
        let session = Self.makeEphemeralSession()
        incognitoSession = session
        incognitoToken = token
        return session
    }

    /// Ferme la session privée (appelé à la sortie de l'incognito et à chaque bascule).
    func purgeIncognito() {
        stateLock.lock()
        incognitoSession?.invalidateAndCancel()
        incognitoSession = nil
        incognitoToken = ""
        stateLock.unlock()
    }

    /// Requête HTTP commune. En incognito : session éphémère, aucun cookie de compte,
    /// aucun cache disque. En normal : URLSession.shared (cookies du site concerné).
    func data(for baseRequest: URLRequest, platform: PlatformID, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse?) {
        guard let url = baseRequest.url else { throw PlatformError.badURL }
        var req = baseRequest
        req.timeoutInterval = req.timeoutInterval > 0 ? req.timeoutInterval : 20

        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        }
        if req.value(forHTTPHeaderField: "Accept-Language") == nil {
            req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        }
        if req.value(forHTTPHeaderField: "Accept") == nil {
            req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        }
        for (key, value) in headers {
            req.setValue(value, forHTTPHeaderField: key)
        }

        let incognito = IncognitoManager.shared.isActive
        let session: URLSession
        if incognito {
            req.httpShouldHandleCookies = false
            req.cachePolicy = .reloadIgnoringLocalCacheData
            var cookie: String
            if platform == .pornhub {
                cookie = IncognitoManager.shared.requestCookieHeader
            } else {
                cookie = "age_verified=1; accessAgeDisclaimer=1; cookieConsent=3"
            }
            if let extra = PlatformSessionStore.shared.incognitoCookieHeader(for: platform), !extra.isEmpty {
                cookie += "; " + extra
            }
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
            session = currentIncognitoSession()
        } else {
            if platform != .pornhub {
                PlatformSessionStore.shared.restoreCookiesIfNeeded(platform)
            }
            session = URLSession.shared
        }

        let key = platform.rawValue
        do {
            try await throttle.acquire(key, minInterval: platform == .pornhub ? 0.35 : 0.2)
            let result: (Data, HTTPURLResponse?) = try await withCheckedThrowingContinuation { cont in
                session.dataTask(with: req) { data, response, error in
                    if let error = error {
                        cont.resume(throwing: error)
                        return
                    }
                    guard let data = data else {
                        cont.resume(throwing: PlatformError.noData)
                        return
                    }
                    let http = response as? HTTPURLResponse
                    if let host = http?.url?.host, platform == .pornhub, host.hasSuffix("pornhub.com") {
                        AccountSession.shared.activeHost = host
                    }
                    if let http = http, http.statusCode >= 400 {
                        if platform == .pornhub, http.statusCode == 403 || http.statusCode == 429 {
                            AccountSession.shared.notePossibleRestriction(status: http.statusCode)
                        }
                        cont.resume(throwing: PlatformError.http(http.statusCode))
                        return
                    }
                    cont.resume(returning: (data, http))
                }.resume()
            }
            await throttle.release(key)
            return result
        } catch {
            await throttle.release(key)
            throw error
        }
    }

    /// Télécharge une page et la renvoie en texte (UTF-8 avec repli latin-1).
    func html(_ rawURL: String, platform: PlatformID, headers: [String: String] = [:]) async throws -> String {
        guard let url = URL(string: rawURL) else { throw PlatformError.badURL }
        let req = URLRequest(url: url)
        let (data, _) = try await data(for: req, platform: platform, headers: headers)
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    func json(_ rawURL: String, platform: PlatformID, headers: [String: String] = [:]) async throws -> Data {
        guard let url = URL(string: rawURL) else { throw PlatformError.badURL }
        let req = URLRequest(url: url)
        let (data, _) = try await data(for: req, platform: platform, headers: headers)
        return data
    }
}

/// Encode une chaîne pour un paramètre de requête.
func platformQueryEncode(_ value: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-_.~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
}
