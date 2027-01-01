//
//  PlatformSessionStore.swift
//  calcul'ette
//
//  V5.0.0 : sessions et connexions par plateforme.
//  - Mode normal : état de connexion + identifiants + cookies du navigateur persistés
//    (Keychain), cookies réinjectés dans HTTPCookieStorage pour les requêtes du site.
//  - Incognito : tout est en MÉMOIRE uniquement, jamais persisté, sans aucun lien avec
//    le mode normal ; purgé à la sortie de l'incognito.
//  Pornhub reste géré par `AccountSession` (comportement historique inchangé).
//

import Foundation
import Security

final class PlatformSessionStore {

    static let shared = PlatformSessionStore()

    private let lock = NSLock()
    /// Cookies du navigateur en incognito : plateforme -> [nom: valeur]. Jamais sur disque.
    private var incognitoCookies: [String: [String: String]] = [:]
    private var restoredPlatforms: Set<String> = []

    private let connectedPrefix = "v50.platform.connected."
    private let usernamePrefix = "v50.platform.username."
    private let methodPrefix = "v50.platform.loginMethod."
    private let cookieServicePrefix = "com.anonymousdev-1.calcul-ette.platform.cookies."
    private let credentialServicePrefix = "com.anonymousdev-1.calcul-ette.platform.credentials."
    private let keychainAccount = "primary"

    private init() {}

    // MARK: - État de connexion

    func isConnected(_ platform: PlatformID) -> Bool {
        if platform == .pornhub { return AccountSession.shared.isLoggedIn }
        return UserDefaults.standard.bool(forKey: connectedPrefix + platform.rawValue)
    }

    func username(for platform: PlatformID) -> String? {
        if platform == .pornhub {
            let name = AccountSession.shared.accountUsername
            return name.isEmpty ? nil : name
        }
        let name = UserDefaults.standard.string(forKey: usernamePrefix + platform.rawValue) ?? ""
        return name.isEmpty ? nil : name
    }

    func loginMethod(for platform: PlatformID) -> String? {
        if platform == .pornhub {
            return AccountSession.shared.isLoggedIn ? "native" : nil
        }
        return UserDefaults.standard.string(forKey: methodPrefix + platform.rawValue)
    }

    /// Marque un site (hors Pornhub) comme connecté. Sans effet en incognito :
    /// la connexion incognito ne laisse aucune trace.
    func markConnected(platform: PlatformID, username: String?, method: String) {
        guard !IncognitoManager.shared.isActive, platform != .pornhub else { return }
        let d = UserDefaults.standard
        d.set(true, forKey: connectedPrefix + platform.rawValue)
        d.set(username ?? "", forKey: usernamePrefix + platform.rawValue)
        d.set(method, forKey: methodPrefix + platform.rawValue)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
        }
    }

    func logout(platform: PlatformID) {
        if platform == .pornhub {
            AccountSession.shared.logout()
            return
        }
        let d = UserDefaults.standard
        d.set(false, forKey: connectedPrefix + platform.rawValue)
        d.removeObject(forKey: usernamePrefix + platform.rawValue)
        d.removeObject(forKey: methodPrefix + platform.rawValue)
        deleteKeychain(service: cookieServicePrefix + platform.rawValue)
        deleteKeychain(service: credentialServicePrefix + platform.rawValue)
        // Retire les cookies du site de HTTPCookieStorage.
        let host = platform.host
        for cookie in HTTPCookieStorage.shared.cookies ?? [] {
            if cookie.domain.lowercased().contains(host) || host.contains(cookie.domain.lowercased().replacingOccurrences(of: ".", with: "")) {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
        }
    }

    // MARK: - Identifiants (connexion native, mode normal uniquement)

    func saveCredentials(platform: PlatformID, identifier: String, password: String) {
        guard !IncognitoManager.shared.isActive else { return }
        let dict: [String: String] = ["id": identifier, "pw": password]
        guard let data = try? JSONEncoder().encode(dict) else { return }
        saveKeychain(data: data, service: credentialServicePrefix + platform.rawValue)
    }

    func credentials(for platform: PlatformID) -> (identifier: String, password: String)? {
        guard !IncognitoManager.shared.isActive else { return nil }
        guard let data = loadKeychain(service: credentialServicePrefix + platform.rawValue),
              let dict = try? JSONDecoder().decode([String: String].self, from: data),
              let id = dict["id"], let pw = dict["pw"], !id.isEmpty, !pw.isEmpty else { return nil }
        return (id, pw)
    }

    // MARK: - Cookies

    /// Enregistre les cookies issus de la connexion par navigateur (WKWebView).
    /// Normal : persistés (Keychain) et injectés dans HTTPCookieStorage.
    /// Incognito : mémoire seulement, détruits à la sortie.
    func storeBrowserCookies(platform: PlatformID, cookies: [HTTPCookie]) {
        guard !cookies.isEmpty else { return }
        if IncognitoManager.shared.isActive {
            lock.lock()
            var jar = incognitoCookies[platform.rawValue] ?? [:]
            for c in cookies where !c.name.isEmpty {
                jar[c.name] = c.value
            }
            incognitoCookies[platform.rawValue] = jar
            lock.unlock()
            return
        }
        guard platform != .pornhub else {
            // Pornhub : les cookies du navigateur sont déjà dans HTTPCookieStorage.shared
            // et adoptés par `AccountSession.adoptWebLoginSession`.
            return
        }
        var serialized: [[String: Any]] = []
        for c in cookies where !c.name.isEmpty {
            var dict: [String: Any] = [
                "name": c.name,
                "value": c.value,
                "domain": c.domain,
                "path": c.path.isEmpty ? "/" : c.path,
                "secure": c.isSecure,
                "expires": c.expiresDate?.timeIntervalSince1970 ?? 0
            ]
            if c.isHTTPOnly { dict["httpOnly"] = true }
            serialized.append(dict)
            HTTPCookieStorage.shared.setCookie(c)
        }
        if let data = try? JSONSerialization.data(withJSONObject: serialized),
           let json = String(data: data, encoding: .utf8) {
            saveKeychain(data: Data(json.utf8), service: cookieServicePrefix + platform.rawValue)
        }
    }

    /// Injecte les cookies persistés d'un site dans HTTPCookieStorage (une fois par lancement).
    func restoreCookiesIfNeeded(_ platform: PlatformID) {
        guard !IncognitoManager.shared.isActive, platform != .pornhub else { return }
        lock.lock()
        if restoredPlatforms.contains(platform.rawValue) {
            lock.unlock()
            return
        }
        lock.unlock()
        // V5.6.0 : ne marquer le site restauré qu'après une lecture réussie du trousseau
        // (un échec passager — appareil verrouillé — pourra être retenté).
        guard let data = loadKeychain(service: cookieServicePrefix + platform.rawValue),
              let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return }
        lock.lock()
        restoredPlatforms.insert(platform.rawValue)
        lock.unlock()
        for dict in array {
            guard let name = dict["name"] as? String, let value = dict["value"] as? String else { continue }
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: value,
                .domain: (dict["domain"] as? String) ?? platform.host,
                .path: (dict["path"] as? String) ?? "/",
                .secure: "TRUE"
            ]
            if let expires = dict["expires"] as? TimeInterval, expires > 0 {
                props[.expires] = Date(timeIntervalSince1970: expires)
            }
            if let cookie = HTTPCookie(properties: props) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    /// En-tête Cookie des cookies incognito (mémoire seulement).
    func incognitoCookieHeader(for platform: PlatformID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let jar = incognitoCookies[platform.rawValue], !jar.isEmpty else { return nil }
        return jar.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    /// À la sortie de l'incognito : oublie tout, sans toucher au mode normal.
    func clearIncognitoSessions() {
        lock.lock()
        incognitoCookies.removeAll()
        lock.unlock()
        PlatformHTTPClient.shared.purgeIncognito()
    }

    // MARK: - Keychain

    private func saveKeychain(data: Data, service: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: keychainAccount
        ]
        let exists = SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
        if exists {
            let update: [String: Any] = [kSecValueData as String: data]
            SecItemUpdate(query as CFDictionary, update as CFDictionary)
        } else {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private func loadKeychain(service: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func deleteKeychain(service: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}
