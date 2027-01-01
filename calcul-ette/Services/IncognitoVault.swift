//
//  IncognitoVault.swift
//  calcul'ette
//
//  V5.2.0 : coffre incognito chiffré par mot de passe.
//
//  Principe :
//    • Le coffre n'existe qu'en mode incognito et ne contient QUE des liens de vidéos.
//    • Le mot de passe (6 caractères minimum, n'importe lesquels) n'est JAMAIS stocké.
//      Une clé AES-256 est dérivée du mot de passe par PBKDF2-HMAC-SHA256
//      (310 000 tours + sel aléatoire de 32 octets), puis les liens sont chiffrés
//      en AES-256-GCM (CryptoKit, chiffrement authentifié).
//    • Sur disque : uniquement un fichier opaque (sel + texte chiffré), exclu des
//      sauvegardes iCloud, sans aucun titre, miniature ni métadonnée.
//    • La clé dérivée et la liste en clair ne vivent qu'en mémoire, uniquement
//      quand le coffre est déverrouillé, et sont effacées au verrouillage
//      (sortie de l'incognito, mise en arrière-plan, verrouillage de l'app,
//      nouvelle ouverture de l'app).
//    • Aucun mélange avec le mode normal : ni UserDefaults, ni favoris, ni
//      historique, ni compte.
//

import Foundation
import UIKit
import CryptoKit
import CommonCrypto
import Security

extension Notification.Name {
    /// Émis quand le coffre change d'état (configuré, déverrouillé, lien ajouté…).
    static let incognitoVaultDidChange = Notification.Name("incognitoVaultDidChange_V52")
}

/// V5.3.0 : une vidéo du coffre. Les métadonnées (titre, miniature, durée, compte)
/// sont chiffrées avec le lien dans le même blob AES-256-GCM.
struct IncognitoVaultEntry: Codable {
    var link: String
    var platformRaw: String
    var videoID: String
    var title: String?
    var duration: String?
    var thumb: String?
    var uploader: String?
    var uploaderPath: String?
    var uploaderAvatar: String?
    var views: Int?
    var rating: Double?
    var pageURL: String?
    var addedAt: Date?

    var platform: PlatformID { PlatformID(rawValue: platformRaw) ?? .pornhub }

    var video: Video? {
        guard !videoID.isEmpty else { return nil }
        return Video.platformVideo(platform: platform,
                                   id: videoID,
                                   title: (title?.isEmpty == false) ? title! : "Vidéo",
                                   duration: duration,
                                   views: views,
                                   rating: rating,
                                   thumb: thumb,
                                   pageURL: (pageURL?.isEmpty == false) ? pageURL : link,
                                   uploader: uploader,
                                   uploaderPath: uploaderPath,
                                   uploaderAvatar: uploaderAvatar)
    }

    /// Vrai s'il manque le titre, l'identifiant ou la miniature (ancien coffre « lien seul »).
    var needsEnrichment: Bool {
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if videoID.isEmpty || t.isEmpty || t == "Vidéo" { return true }
        return (thumb ?? "").isEmpty
    }
}

final class IncognitoVaultManager: NSObject {

    static let shared = IncognitoVaultManager()

    /// Longueur minimale du mot de passe (aucune autre contrainte : chiffres, lettres,
    /// majuscules, minuscules, caractères spéciaux… peu importe).
    static let minimumPasswordLength = 6

    private static let defaultIterations = 310_000
    private static let algorithmLabel = "PBKDF2-HMAC-SHA256+AES-256-GCM"

    // V5.6.0 : anti-brute-force du mot de passe du coffre.
    private static let failedUnlockKey = "incognitoVaultFailedUnlocks_V56"
    private static let unlockLockoutUntilKey = "incognitoVaultLockoutUntil_V56"
    private static let minimumSecondsBetweenAttempts: TimeInterval = 1.0

    /// Dernier essai effectué (en mémoire) pour le délai minimum d'une seconde.
    private var lastUnlockAttemptAt: Date?

    enum VaultError: LocalizedError {
        case passwordTooShort
        case alreadyConfigured
        case notConfigured
        case locked
        case wrongPassword
        case cryptoFailure
        case storageFailure
        /// V5.6.0 : trop d'essais ou essai trop rapproché (secondes avant le prochain essai).
        case tooManyAttempts(seconds: Int)

        var errorDescription: String? {
            switch self {
            case .passwordTooShort: return "Le mot de passe doit contenir au moins 6 caractères."
            case .alreadyConfigured: return "Le coffre existe déjà."
            case .notConfigured: return "Aucun coffre n'est encore configuré."
            case .locked: return "Le coffre est verrouillé."
            case .wrongPassword: return "Mot de passe incorrect."
            case .cryptoFailure: return "Chiffrement impossible."
            case .storageFailure: return "Enregistrement chiffré impossible."
            case .tooManyAttempts(let seconds):
                return seconds > 1
                    ? "Trop d'essais. Réessayez dans \(seconds) s."
                    : "Patientez 1 s avant de réessayer."
            }
        }
    }

    private struct StoredBlob: Codable {
        let version: Int
        let algorithm: String
        let iterations: Int
        let salt: String
        let sealed: String
    }

    private struct Payload: Codable {
        var links: [String]
        var entries: [IncognitoVaultEntry]?
    }

    /// Vrai uniquement quand le coffre a été déverrouillé avec le bon mot de passe
    /// pendant la session incognito en cours. Jamais persisté.
    private(set) var isUnlocked = false

    /// Vidéos en clair : uniquement en mémoire, uniquement coffre déverrouillé.
    private(set) var entries: [IncognitoVaultEntry] = []
    /// Liens seuls (compatibilité).
    var links: [String] { entries.map { $0.link } }

    private var key: SymmetricKey?
    private var salt = Data()
    private var iterations = 0

    private override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self,
                       selector: #selector(onShouldLock),
                       name: UIApplication.didEnterBackgroundNotification,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(onShouldLock),
                       name: .didEngageAppLock,
                       object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - État

    /// Un coffre existe sur le disque (quel que soit son état verrouillé/déverrouillé).
    var isConfigured: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    // MARK: - Anti-brute-force (V5.6.0)

    /// Nombre d'échecs consécutifs de déverrouillage (persistant).
    var failedUnlockAttempts: Int {
        UserDefaults.standard.integer(forKey: Self.failedUnlockKey)
    }

    /// Temps restant avant le prochain essai autorisé (0 si aucun blocage).
    var unlockLockoutRemaining: TimeInterval {
        let until = UserDefaults.standard.double(forKey: Self.unlockLockoutUntilKey)
        guard until > 0 else { return 0 }
        return max(0, Date(timeIntervalSince1970: until).timeIntervalSinceNow)
    }

    var isUnlockLockedOut: Bool {
        unlockLockoutRemaining > 0
    }

    /// Secondes restantes (arrondi supérieur), pour l'affichage.
    func unlockLockoutSecondsRemaining() -> Int {
        Int(ceil(unlockLockoutRemaining))
    }

    /// Enregistre un mot de passe faux. À partir du 3e échec :
    /// 3e → 2 s, 4e → 5 s, 5e → 15 s, 6e et plus → 30 s.
    @discardableResult
    private func registerFailedUnlockAttempt() -> TimeInterval {
        let defaults = UserDefaults.standard
        let attempts = defaults.integer(forKey: Self.failedUnlockKey) + 1
        defaults.set(attempts, forKey: Self.failedUnlockKey)
        guard attempts >= 3 else { return 0 }
        let steps: [TimeInterval] = [2, 5, 15, 30]
        let delay = steps[min(attempts - 3, steps.count - 1)]
        defaults.set(Date().addingTimeInterval(delay).timeIntervalSince1970, forKey: Self.unlockLockoutUntilKey)
        return delay
    }

    /// Remet le compteur d'échecs et le blocage à zéro (déverrouillage réussi).
    private func resetUnlockAttempts() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.failedUnlockKey)
        defaults.removeObject(forKey: Self.unlockLockoutUntilKey)
    }

    // MARK: - Configuration / déverrouillage / verrouillage

    /// Crée le coffre (premier usage) avec le mot de passe choisi et le déverrouille.
    func configure(password: String) throws {
        guard !isConfigured else { throw VaultError.alreadyConfigured }
        guard password.count >= Self.minimumPasswordLength else { throw VaultError.passwordTooShort }
        let newSalt = Self.randomBytes(32)
        let rounds = Self.defaultIterations
        guard let derived = Self.deriveKey(password: password, salt: newSalt, iterations: rounds) else {
            throw VaultError.cryptoFailure
        }
        let sealed = try Self.seal(Payload(links: [], entries: []), key: derived)
        let blob = StoredBlob(version: 1,
                              algorithm: Self.algorithmLabel,
                              iterations: rounds,
                              salt: newSalt.base64EncodedString(),
                              sealed: sealed.base64EncodedString())
        try save(blob)
        key = derived
        salt = newSalt
        iterations = rounds
        entries = []
        isUnlocked = true
        resetUnlockAttempts()
        lastUnlockAttemptAt = nil
        notifyChange()
    }

    /// Vérifie le mot de passe en déchiffrant le coffre (AES-GCM authentifie le texte).
    func unlock(password: String) throws {
        guard isConfigured else { throw VaultError.notConfigured }
        // Blocage progressif en cours : aucun essai n'est effectué.
        if isUnlockLockedOut {
            throw VaultError.tooManyAttempts(seconds: max(1, unlockLockoutSecondsRemaining()))
        }
        // Minimum 1 seconde entre deux essais (anti-brute-force).
        let now = Date()
        if let last = lastUnlockAttemptAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed < Self.minimumSecondsBetweenAttempts {
                let wait = max(1, Int(ceil(Self.minimumSecondsBetweenAttempts - elapsed)))
                throw VaultError.tooManyAttempts(seconds: wait)
            }
        }
        lastUnlockAttemptAt = now
        let blob = try loadBlob()
        guard let saltData = Data(base64Encoded: blob.salt),
              let sealedData = Data(base64Encoded: blob.sealed) else {
            throw VaultError.storageFailure
        }
        guard let derived = Self.deriveKey(password: password, salt: saltData, iterations: blob.iterations) else {
            throw VaultError.cryptoFailure
        }
        guard let box = try? AES.GCM.SealedBox(combined: sealedData),
              let plain = try? AES.GCM.open(box, using: derived),
              let payload = try? JSONDecoder().decode(Payload.self, from: plain) else {
            // Mauvais mot de passe (ou fichier altéré) : un échec de plus.
            let delay = registerFailedUnlockAttempt()
            if delay > 0 {
                throw VaultError.tooManyAttempts(seconds: max(1, unlockLockoutSecondsRemaining()))
            }
            throw VaultError.wrongPassword
        }
        key = derived
        salt = saltData
        iterations = blob.iterations
        if let stored = payload.entries, !stored.isEmpty {
            entries = stored
        } else {
            // Ancien coffre (liens seuls) : on reconstruit des fiches de départ.
            entries = payload.links.map { Self.makeEntry(link: $0) }
        }
        isUnlocked = true
        resetUnlockAttempts()
        lastUnlockAttemptAt = nil
        notifyChange()
    }

    /// Efface clé et liens de la mémoire. Appelé à chaque bascule incognito, à la mise
    /// en arrière-plan, au verrouillage de l'app et à chaque lancement.
    func lock() {
        let wasUnlocked = isUnlocked
        key = nil
        salt = Data()
        iterations = 0
        entries = []
        isUnlocked = false
        lastUnlockAttemptAt = nil
        if wasUnlocked { notifyChange() }
    }

    @objc private func onShouldLock() {
        if Thread.isMainThread {
            lock()
        } else {
            DispatchQueue.main.async { [weak self] in self?.lock() }
        }
    }

    // MARK: - Liens (coffre déverrouillé uniquement)

    /// Ajoute un lien (sans doublon). Refuse si le coffre est verrouillé.
    func add(link raw: String) throws {
        try add(video: nil, link: raw)
    }

    /// V5.3.0 : ajoute une vidéo avec son titre, sa miniature et sa durée (chiffrés).
    func add(video: Video?, link raw: String) throws {
        guard isUnlocked, let k = key else { throw VaultError.locked }
        let link = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        if let existing = entries.firstIndex(where: { $0.link == link || (video != nil && $0.videoID == video!.videoID && $0.platformRaw == video!.platform.rawValue) }) {
            if let v = video { try updateEntry(at: existing, video: v) }
            return
        }
        let parsed = VideoLinkResolver.parse(link)
        let platform = video?.platform ?? parsed?.platform ?? .pornhub
        var entry = IncognitoVaultEntry(link: link,
                                        platformRaw: platform.rawValue,
                                        videoID: video?.videoID ?? parsed?.id ?? "",
                                        title: video?.title ?? parsed?.title,
                                        duration: video?.duration,
                                        thumb: video?.thumb ?? video?.default_thumb,
                                        uploader: video?.uploaderName,
                                        uploaderPath: video?.uploaderPath,
                                        uploaderAvatar: video?.uploaderAvatar,
                                        views: video?.views,
                                        rating: video?.rating,
                                        pageURL: video?.url ?? parsed?.url ?? link,
                                        addedAt: Date())
        if let v = video {
            if let t = v.title, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, t != "Vidéo" { entry.title = t }
            if let th = v.thumb ?? v.default_thumb, !th.isEmpty { entry.thumb = th }
        }
        var updated = entries
        updated.append(entry)
        try persist(entries: updated, key: k)
        entries = updated
        notifyChange()
    }

    /// V5.3.0 : complète une fiche avec les infos réelles (miniature, titre, durée…).
    func updateEntry(at index: Int, video: Video) throws {
        guard isUnlocked, let k = key else { throw VaultError.locked }
        guard index >= 0, index < entries.count else { return }
        var list = entries
        var e = list[index]
        let cleanTitle = video.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanTitle.isEmpty, cleanTitle != "Vidéo" { e.title = cleanTitle }
        if let d = video.duration, !d.isEmpty { e.duration = d }
        if let t = video.thumb ?? video.default_thumb, !t.isEmpty { e.thumb = t }
        if let u = video.uploaderName, !u.isEmpty { e.uploader = u }
        if let p = video.uploaderPath, !p.isEmpty { e.uploaderPath = p }
        if let a = video.uploaderAvatar, !a.isEmpty { e.uploaderAvatar = a }
        if let v = video.views { e.views = v }
        if let r = video.rating { e.rating = r }
        if !video.videoID.isEmpty { e.videoID = video.videoID }
        e.platformRaw = video.platform.rawValue
        if let u = video.url, !u.isEmpty { e.pageURL = u }
        list[index] = e
        try persist(entries: list, key: k)
        entries = list
        notifyChange()
    }

    func remove(at index: Int) throws {
        guard isUnlocked, let k = key else { throw VaultError.locked }
        guard index >= 0, index < entries.count else { return }
        var updated = entries
        updated.remove(at: index)
        try persist(entries: updated, key: k)
        entries = updated
        notifyChange()
    }

    /// Supprime définitivement le coffre (fichier chiffré) et verrouille.
    func destroy() {
        try? FileManager.default.removeItem(at: fileURL)
        key = nil
        salt = Data()
        iterations = 0
        entries = []
        isUnlocked = false
        lastUnlockAttemptAt = nil
        resetUnlockAttempts()
        notifyChange()
    }

    // MARK: - Chiffrement

    private func persist(entries: [IncognitoVaultEntry], key: SymmetricKey) throws {
        let sealed = try Self.seal(Payload(links: entries.map { $0.link }, entries: entries), key: key)
        let blob = StoredBlob(version: 1,
                              algorithm: Self.algorithmLabel,
                              iterations: iterations,
                              salt: salt.base64EncodedString(),
                              sealed: sealed.base64EncodedString())
        try save(blob)
    }

    private static func makeEntry(link: String) -> IncognitoVaultEntry {
        if let parsed = VideoLinkResolver.parse(link) {
            return IncognitoVaultEntry(link: link,
                                       platformRaw: parsed.platform.rawValue,
                                       videoID: parsed.id,
                                       title: parsed.title,
                                       duration: nil,
                                       thumb: nil,
                                       uploader: nil,
                                       uploaderPath: nil,
                                       uploaderAvatar: nil,
                                       views: nil,
                                       rating: nil,
                                       pageURL: parsed.url,
                                       addedAt: nil)
        }
        return IncognitoVaultEntry(link: link,
                                   platformRaw: PlatformID.pornhub.rawValue,
                                   videoID: "",
                                   title: nil,
                                   duration: nil,
                                   thumb: nil,
                                   uploader: nil,
                                   uploaderPath: nil,
                                   uploaderAvatar: nil,
                                   views: nil,
                                   rating: nil,
                                   pageURL: link,
                                   addedAt: nil)
    }

    private static func seal(_ payload: Payload, key: SymmetricKey) throws -> Data {
        guard let plain = try? JSONEncoder().encode(payload),
              let box = try? AES.GCM.seal(plain, using: key),
              let combined = box.combined else {
            throw VaultError.cryptoFailure
        }
        return combined
    }

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        if SecRandomCopyBytes(kSecRandomDefault, count, &bytes) != errSecSuccess {
            for i in 0..<count { bytes[i] = UInt8.random(in: 0...255) }
        }
        return Data(bytes)
    }

    /// PBKDF2-HMAC-SHA256 (CommonCrypto, accéléré matériellement).
    private static func deriveKey(password: String, salt: Data, iterations: Int) -> SymmetricKey? {
        let rounds = UInt32(max(100_000, min(iterations, 5_000_000)))
        var derived = [UInt8](repeating: 0, count: 32)
        let status: Int32 = password.withCString { cPassword in
            salt.withUnsafeBytes { saltBuf in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                     cPassword,
                                     strlen(cPassword),
                                     saltBuf.bindMemory(to: UInt8.self).baseAddress,
                                     salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                     rounds,
                                     &derived,
                                     derived.count)
            }
        }
        guard status == 0 else { return nil }
        return SymmetricKey(data: Data(derived))
    }

    // MARK: - Stockage opaque (aucune métadonnée en clair)

    private var directoryURL: URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        var dir = support.appendingPathComponent("Vault_V52", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    private var fileURL: URL {
        directoryURL.appendingPathComponent("v52_9c41f2.vault")
    }

    private func save(_ blob: StoredBlob) throws {
        do {
            let data = try JSONEncoder().encode(blob)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            throw VaultError.storageFailure
        }
    }

    private func loadBlob() throws -> StoredBlob {
        guard isConfigured else { throw VaultError.notConfigured }
        guard let data = try? Data(contentsOf: fileURL),
              let blob = try? JSONDecoder().decode(StoredBlob.self, from: data) else {
            throw VaultError.storageFailure
        }
        return blob
    }

    private func notifyChange() {
        let post = { NotificationCenter.default.post(name: .incognitoVaultDidChange, object: nil) }
        if Thread.isMainThread { post() } else { DispatchQueue.main.async(execute: post) }
    }
}

// MARK: - Invite d'ajout depuis une fiche vidéo (alertes natives)

enum IncognitoVaultPrompt {

    /// Ajoute `link` au coffre depuis la fiche vidéo en incognito. Crée le coffre
    /// (mot de passe + confirmation) au premier usage, sinon demande le mot de passe.
    static func addLink(_ link: String,
                        video: Video? = nil,
                        from presenter: UIViewController,
                        completion: ((Bool) -> Void)? = nil) {
        guard IncognitoManager.shared.isActive else {
            completion?(false)
            return
        }
        let manager = IncognitoVaultManager.shared
        let visible = presenter.view.window != nil ? presenter : IncognitoManager.topPresenter()
        guard let host = visible, host.presentedViewController == nil else {
            completion?(false)
            return
        }
        if manager.isUnlocked {
            do {
                try manager.add(video: video, link: link)
                completion?(true)
            } catch {
                showError(error.localizedDescription, from: host, completion: completion)
            }
            return
        }
        if manager.isConfigured {
            promptUnlock(link: link, video: video, from: host, completion: completion)
        } else {
            promptCreate(link: link, video: video, from: host, completion: completion)
        }
    }

    private static func promptCreate(link: String, video: Video?, from host: UIViewController, completion: ((Bool) -> Void)?) {
        let alert = UIAlertController(
            title: "Créer le coffre incognito",
            message: "Choisissez un mot de passe de 6 caractères minimum (chiffres, lettres, majuscules, minuscules, caractères spéciaux… peu importe). Il n'est jamais enregistré : sans lui, les liens chiffrés sont illisibles.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "Mot de passe (6 caractères minimum)"
            tf.isSecureTextEntry = true
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.textContentType = .oneTimeCode
        }
        alert.addTextField { tf in
            tf.placeholder = "Confirmer le mot de passe"
            tf.isSecureTextEntry = true
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.textContentType = .oneTimeCode
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completion?(false) })
        alert.addAction(UIAlertAction(title: "Créer et ajouter", style: .default) { [weak host, weak alert] _ in
            let pw = alert?.textFields?.first?.text ?? ""
            let confirm = alert?.textFields?.last?.text ?? ""
            guard let host = host else { completion?(false); return }
            guard pw.count >= IncognitoVaultManager.minimumPasswordLength else {
                showError("Le mot de passe doit contenir au moins 6 caractères.", from: host, completion: completion)
                return
            }
            guard pw == confirm else {
                showError("Les deux mots de passe ne sont pas identiques.", from: host, completion: completion)
                return
            }
            do {
                try IncognitoVaultManager.shared.configure(password: pw)
                try IncognitoVaultManager.shared.add(video: video, link: link)
                completion?(true)
            } catch {
                showError(error.localizedDescription, from: host, completion: completion)
            }
        })
        host.present(alert, animated: true)
    }

    private static func promptUnlock(link: String, video: Video?, from host: UIViewController, completion: ((Bool) -> Void)?) {
        let alert = UIAlertController(
            title: "Déverrouiller le coffre",
            message: "Entrez le mot de passe du coffre pour y ajouter ce lien.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "Mot de passe"
            tf.isSecureTextEntry = true
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.textContentType = .oneTimeCode
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completion?(false) })
        alert.addAction(UIAlertAction(title: "Déverrouiller", style: .default) { [weak host, weak alert] _ in
            let pw = alert?.textFields?.first?.text ?? ""
            guard let host = host else { completion?(false); return }
            do {
                try IncognitoVaultManager.shared.unlock(password: pw)
                try IncognitoVaultManager.shared.add(video: video, link: link)
                completion?(true)
            } catch IncognitoVaultManager.VaultError.wrongPassword {
                showError("Mot de passe incorrect.", from: host, completion: completion)
            } catch {
                showError(error.localizedDescription, from: host, completion: completion)
            }
        })
        host.present(alert, animated: true)
    }

    private static func showError(_ message: String, from host: UIViewController, completion: ((Bool) -> Void)?) {
        let alert = UIAlertController(title: "Coffre incognito", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completion?(false) })
        host.present(alert, animated: true)
    }
}
