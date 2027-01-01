//
//  IncognitoManager.swift
//  calcul'ette
//
//  V4.6.19 : Mode incognito — « n'enregistre RIEN », ni du compte, ni de l'app.
//
//  Pendant une session incognito :
//    • Aucun historique local de visionnage (`UserBookmarks.recordWatchedVideo` no-op).
//    • La page vidéo et la lecture partent SANS les cookies du compte → aucune vue,
//      aucune entrée d'historique côté serveur, ping vcServerUrl supprimé.
//    • Recherche / accueil / profils / suggestions / catégories partent sans cookies.
//    • Le thème passe automatiquement en sombre, le fond et la disposition changent,
//      l'onglet Suggestions disparaît, l'accent reste lisible (noir en clair, blanc en sombre).
//    • Entrée et sortie demandent une confirmation.
//

import Foundation
import ObjectiveC
import UIKit

final class IncognitoManager {

    static let shared = IncognitoManager()

    /// Émis après chaque activation/désactivation.
    static let didChange = Notification.Name("didChangeIncognito_V4618")

    /// Session volatile : jamais persistée. Repasse à false à chaque lancement de l'app.
    private(set) var isActive = false

    // MARK: - V4.6.25 : navigateur privé isolé

    /// Jeton de session propre à l'incognito (cookie PHPSESSID anonyme envoyé au site).
    /// Régénéré à CHAQUE ouverture du mode, jamais persisté, purgé à la fermeture :
    /// le site ne peut pas relier deux sessions incognito entre elles ni au mode normal.
    private(set) var sessionToken = ""

    /// Incrémenté à chaque ouverture / fermeture : permet aux écrans de jeter les
    /// réponses réseau de l'ancien mode et de repartir d'un état vierge.
    private(set) var sessionEpoch = 0

    /// Jeton d'autocomplétion propre à la session incognito : gardé en mémoire
    /// uniquement (jamais dans UserDefaults), effacé à la fermeture.
    var incognitoAutocompleteToken: String?

    /// Cookies d'âge envoyés en incognito, complétés par le jeton de session privé.
    var requestCookieHeader: String {
        var header = Self.ephemeralCookieHeader
        if isActive && !sessionToken.isEmpty {
            header += "; PHPSESSID=\(sessionToken)"
        }
        return header
    }

    /// Cookies d'âge seuls (requêtes anonymes hors incognito : fiches, filtres…).
    static let ephemeralCookieHeader = "accessAgeDisclaimerPH=1; accessPH=1; age_verified=1; cookieConsent=3"

    private static func makeSessionToken() -> String {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let extra = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return String((raw + extra).prefix(40))
    }

    private init() {}

    // MARK: - Fonctions « interdites » en incognito (grisées selon les Réglages)

    enum Feature {
        case favorites, playlists, subscriptions, recording, downloads

        var label: String {
            switch self {
            case .favorites: return "Favoris"
            case .playlists: return "Playlists"
            case .subscriptions: return "Abonnements"
            case .recording: return "Enregistrement vidéo"
            case .downloads: return "Téléchargements"
            }
        }
    }

    func isFeatureDisabled(_ f: Feature) -> Bool {
        guard isActive else { return false }
        let s = AppSettings.shared
        switch f {
        case .favorites:    return s.incognitoDisableFavorites
        case .playlists:    return s.incognitoDisablePlaylists
        case .subscriptions: return s.incognitoDisableSubscriptions
        case .recording:    return s.incognitoDisableRecording
        case .downloads:    return s.incognitoDisableDownloads
        }
    }

    // MARK: - Accent / visibilité

    /// Accent noir demandé pour l'interface incognito (dynamique : noir en clair, blanc en sombre).
    var usesBlackAccent: Bool {
        isActive && AppSettings.shared.incognitoAccentBlack
    }

    /// L'onglet Compte doit être masqué en incognito.
    var shouldHideAccountTab: Bool {
        isActive && AppSettings.shared.incognitoHideAccountTab
    }

    /// Le bandeau historique / hors ligne doit être masqué en incognito.
    var shouldHideHistoryBanner: Bool {
        isActive && AppSettings.shared.incognitoHideHistoryBanner
    }

    /// V4.6.26 : l'onglet Suggestions n'est plus retiré en incognito : il devient
    /// l'onglet « Tendances » (flux Trending + Top du jour en défilement infini).
    var shouldHideSuggestionsTab: Bool {
        false
    }

    /// V4.6.26 : purge complète des artefacts privés (appelée à chaque bascule).
    /// En incognito, seules les miniatures (cache disque des images) sont autorisées,
    /// et elles sont supprimées à la sortie. Le cache de pré-téléchargement HLS est
    /// vidé et désactivé, la progression de lecture n'est jamais enregistrée.
    func purgePrivateArtifacts() {
        URLCache.shared.removeAllCachedResponses()
        NativeImageLoader.shared.clearAllCaches()
        HLSCacheProxy.shared.purgeImmediately()
        ModernAPIService.shared.purgeSessionCaches()
        // V5.0.0 : sessions multi-sites — cookies incognito en mémoire uniquement,
        // session HTTP privée fermée, sessions de pagination oubliées. Le mode normal
        // n'est jamais touché.
        PlatformSessionStore.shared.clearIncognitoSessions()
        Task { await MultiSourceService.shared.resetAllSessions() }
        Self.removeTemporaryExports()
    }

    /// Efface les éventuels fichiers temporaires exportés par l'app (préfixe « calculette_ »).
    private static func removeTemporaryExports() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let items = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        for url in items where url.lastPathComponent.hasPrefix("calculette_") {
            try? fm.removeItem(at: url)
        }
    }

    /// V4.6.19 : grise/dégrise un contrôle selon l'état de sa fonction en incognito.
    /// La teinte d'origine est mémorisée SUR le contrôle (objet associé) : elle disparaît
    /// avec lui, sans dictionnaire qui grandit ni teinte périmée réutilisée.
    private var originalTintKey: UInt8 = 0

    func applyDisabled(_ control: UIControl, feature: Feature, enabledTint: UIColor? = nil) {
        let disabled = isFeatureDisabled(feature)
        control.isEnabled = !disabled
        control.alpha = disabled ? 0.45 : 1.0
        if disabled {
            if let existing = control.tintColor, objc_getAssociatedObject(control, &originalTintKey) == nil {
                objc_setAssociatedObject(control, &originalTintKey, existing, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
            control.tintColor = .systemGray
        } else if let t = enabledTint {
            control.tintColor = t
        } else if let original = objc_getAssociatedObject(control, &originalTintKey) as? UIColor {
            control.tintColor = original
        }
    }

    // MARK: - Activation

    func setActive(_ on: Bool) {
        guard isActive != on else { return }
        // V4.6.21 : capture l'ancienne fenêtre avant le changement, pour une
        // transition animée façon saut dans le multitâche (sélecteur d'apps).
        let window = Self.keyWindow()
        let oldSnapshot = window?.snapshotView(afterScreenUpdates: false)
        // V5.2.0 : le coffre chiffré est toujours verrouillé à l'entrée et à la sortie
        // du mode incognito (clé et liens effacés de la mémoire).
        IncognitoVaultManager.shared.lock()
        isActive = on
        sessionEpoch += 1
        if on {
            // V4.6.25 : nouvelle ouverture = nouveau « navigateur privé » (nouveau jeton,
            // aucun état repris de la session précédente ni du mode normal).
            sessionToken = Self.makeSessionToken()
            incognitoAutocompleteToken = nil
        } else {
            // V4.6.25 : fermeture = purge complète de la session privée.
            sessionToken = ""
            incognitoAutocompleteToken = nil
        }
        ThemeManager.shared.haptic(.medium)
        // V4.6.19 : le thème incognito (sombre + fond) s'applique tout de suite.
        ThemeManager.shared.apply()
        // V4.6.26 : purge complète des caches et fichiers privés à chaque bascule
        // (miniatures, réponses HTTP, caches API, pré-téléchargement HLS, exports).
        purgePrivateArtifacts()
        if !on {
            // Filet de sécurité : les miniatures encore en vol juste après la sortie
            // de l'incognito sont effacées à leur tour.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self = self, !self.isActive else { return }
                NativeImageLoader.shared.clearAllCaches()
                URLCache.shared.removeAllCachedResponses()
            }
        }
        NotificationCenter.default.post(name: .didChangeAccentColor, object: nil)
        NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        if !on {
            // À la sortie, on s'assure que la session du compte est intacte.
            AccountSession.shared.ensureFreshCookies()
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        DispatchQueue.main.async { [weak self] in
            self?.refreshBanner()
        }
        animateWindowChange(window: window, oldSnapshot: oldSnapshot)
    }

    /// V4.6.21 : transition façon « saut dans le multitâche » (sélecteur d'apps).
    /// L'ancienne fenêtre recule en carte aux coins arrondis pendant que la
    /// nouvelle carte jaillit en plein écran avec un léger rebond, comme quand
    /// on touche une app dans le sélecteur d'apps.
    private func animateWindowChange(window: UIWindow?, oldSnapshot: UIView?) {
        // V4.6.23 : respecte « Réduire les animations ».
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        guard let window = window else { return }
        window.layoutIfNeeded()
        guard let oldSnapshot = oldSnapshot,
              let newSnapshot = window.snapshotView(afterScreenUpdates: true) else { return }
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        let cardScale: CGFloat = 0.86
        let cardCorner = min(bounds.width, bounds.height) * 0.11
        let cardTransform = CGAffineTransform(scaleX: cardScale, y: cardScale)

        // Fond assombri, comme derrière les cartes du sélecteur d'apps.
        let backdrop = UIView(frame: bounds)
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        backdrop.alpha = 0
        backdrop.isUserInteractionEnabled = false
        window.addSubview(backdrop)

        oldSnapshot.frame = bounds
        oldSnapshot.isUserInteractionEnabled = false
        oldSnapshot.layer.cornerCurve = .continuous
        oldSnapshot.layer.masksToBounds = true
        oldSnapshot.layer.cornerRadius = 0
        window.addSubview(oldSnapshot)

        newSnapshot.frame = bounds
        newSnapshot.isUserInteractionEnabled = false
        newSnapshot.layer.cornerCurve = .continuous
        newSnapshot.layer.masksToBounds = true
        newSnapshot.layer.cornerRadius = cardCorner
        newSnapshot.transform = cardTransform
        window.addSubview(newSnapshot)

        // L'ancienne carte recule et s'efface derrière.
        UIView.animate(withDuration: 0.42,
                       delay: 0,
                       options: [.curveEaseInOut, .allowUserInteraction]) {
            backdrop.alpha = 1
            oldSnapshot.transform = cardTransform
            oldSnapshot.layer.cornerRadius = cardCorner
            oldSnapshot.alpha = 0
        }
        // La nouvelle carte saute en plein écran avec un petit rebond.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            UIView.animate(withDuration: 0.55,
                           delay: 0,
                           usingSpringWithDamping: 0.78,
                           initialSpringVelocity: 0.45,
                           options: [.curveEaseOut, .allowUserInteraction]) {
                backdrop.alpha = 0
                newSnapshot.transform = .identity
                newSnapshot.layer.cornerRadius = 0
            } completion: { _ in
                backdrop.removeFromSuperview()
                oldSnapshot.removeFromSuperview()
                newSnapshot.removeFromSuperview()
            }
        }
    }

    private static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.flatMap { $0.windows }.first
    }

    func toggle() {
        setActive(!isActive)
    }

    // MARK: - Confirmation d'entrée / de sortie

    /// Présente une alerte de confirmation avant d'entrer ou de sortir de l'incognito.
    /// `completion` reçoit l'état final (true = incognito actif).
    func confirmToggle(on: Bool,
                       from presenter: UIViewController?,
                       completion: ((Bool) -> Void)? = nil) {
        let visiblePresenter = (presenter?.view.window != nil) ? presenter : nil
        guard let host = visiblePresenter ?? Self.topPresenter() else {
            setActive(on)
            completion?(on)
            return
        }
        if host.presentedViewController is UIAlertController { return }
        let title = on ? "Activer le mode incognito ?" : "Quitter le mode incognito ?"
        let message = on
            ? "Rien ne sera enregistré : ni l'historique de l'app, ni celui du compte. Les Réglages et le changement de thème ne seront plus accessibles, l'onglet Suggestions devient Tendances."
            : "L'historique, les favoris, votre compte, les Réglages et le thème retrouvent leur fonctionnement normal. La session incognito actuelle n'a rien enregistré."
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in
            completion?(self.isActive)
        })
        alert.addAction(UIAlertAction(title: on ? "Activer" : "Quitter", style: on ? .default : .destructive) { _ in
            // V4.6.20 : laisse l'alerte finir de se fermer avant la transition.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self else { return }
                self.setActive(on)
                completion?(on)
            }
        })
        if let pop = alert.popoverPresentationController {
            pop.sourceView = host.view
            pop.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        host.present(alert, animated: true)
    }

    /// Demande confirmation puis quitte l'incognito (utilisé par le bandeau).
    func confirmExit() {
        confirmToggle(on: false, from: Self.topPresenter())
    }

    static func topPresenter() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            if let nav = presented as? UINavigationController {
                top = nav.visibleViewController ?? nav
            } else {
                top = presented
            }
        }
        return top
    }

    // MARK: - Icône

    /// Symbole SF choisi par l'utilisateur (personnalisable dans les Réglages).
    var iconName: String {
        Self.resolvedSymbol(AppSettings.shared.incognitoIconName)
    }

    /// V4.6.19 : vérifie que le symbole existe sur cet iOS, sinon repli sûr.
    static func resolvedSymbol(_ raw: String) -> String {
        let fallbacks = ["eye.slash.fill", "eyeglasses", "shield.lefthalf.filled", "lock.fill"]
        if !raw.isEmpty, UIImage(systemName: raw) != nil { return raw }
        for f in fallbacks where UIImage(systemName: f) != nil { return f }
        return "lock.fill"
    }

    static func symbolExists(_ name: String) -> Bool {
        UIImage(systemName: name) != nil
    }

    func icon(pointSize: CGFloat = 19, weight: UIImage.SymbolWeight = .medium) -> UIImage? {
        UIImage(systemName: iconName, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    // MARK: - Bandeau persistant

    func refreshBanner() {
        guard isActive else {
            TopBannerCenter.shared.dismiss(id: "incognito")
            return
        }
        TopBannerCenter.shared.show(
            id: "incognito",
            style: .incognito,
            title: "Mode incognito actif",
            message: "Rien n'est enregistré : ni l'historique de l'app, ni celui du compte.",
            actions: [TopBannerCenter.Action(title: "Quitter l'incognito") { [weak self] in
                self?.confirmExit()
            }],
            autoHide: nil
        )
    }
}
