//
//  IncognitoManager.swift
//  calcul'ette
//
//  V4.6.18 : Mode incognito — « n'enregistre RIEN », ni du compte, ni de l'app.
//
//  Pendant une session incognito :
//    • Aucun historique local de visionnage (`UserBookmarks.recordWatchedVideo` no-op).
//    • La page vidéo et la lecture partent SANS les cookies du compte → aucune vue,
//      aucune entrée d'historique côté serveur, ping vcServerUrl supprimé.
//    • Recherche / accueil / profils / suggestions / catégories partent sans cookies
//      (aucune recherche ni navigation rattachée au compte).
//    • La reprise « dernier point lu » (état serveur par compte) est neutralisée.
//
//  V4.6.18 — Interface incognito :
//    • Accent noir (ThemeManager) et, selon les Réglages, l'onglet Compte + le bandeau
//      historique sont masqués, et les fonctions « interdites » (abonnement, favoris,
//      playlists, enregistrement vidéo, téléchargements) sont grisées.
//    • Chaque fonction est désactivable/modifiable dans les Réglages (Réglages › Incognito).
//    • Icône permanente dans l'en-tête (Activation), personnalisable (Réglages › Icône).
//
//  La session est VOLATILE : elle se coupe automatiquement à la fermeture de l'app.
//  À la sortie, tout remet exactement comme avant (login, favoris, historique, rien purgé).
//

import Foundation
import UIKit

final class IncognitoManager {

    static let shared = IncognitoManager()

    /// Émis après chaque activation/désactivation (l'UI recharge ses états, grise/dégrise,
    /// applique l'accent, masque/affiche les tabs et bandeaux).
    static let didChange = Notification.Name("didChangeIncognito_V4618")

    /// Session volatile : jamais persistée. Repasse à false à chaque lancement de l'app.
    private(set) var isActive = false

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

    /// Une fonction est « grisée » si le mode est actif ET son interrupteur est sur « Désactiver ».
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

    /// Accent noir demandé pour l'interface incognito.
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

    /// V4.6.18 : grise/dégrise un contrôle selon l'état de sa fonction en incognito.
    /// `isEnabled=false` déclenche l'apparence désactivée native (grisée) de UIKit.
    func applyDisabled(_ control: UIControl, feature: Feature, enabledTint: UIColor? = nil) {
        let disabled = isFeatureDisabled(feature)
        control.isEnabled = !disabled
        control.alpha = disabled ? 0.45 : 1.0
        if disabled {
            control.tintColor = .systemGray
        } else if let t = enabledTint {
            control.tintColor = t
        }
    }

    // MARK: - Activation

    func setActive(_ on: Bool) {
        guard isActive != on else { return }
        isActive = on
        ThemeManager.shared.haptic(.medium)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        DispatchQueue.main.async { [weak self] in
            self?.refreshBanner()
        }
    }

    func toggle() {
        setActive(!isActive)
    }

    // MARK: - Icône

    /// Symbole SF choisi par l'utilisateur (personnalisable dans les Réglages).
    var iconName: String {
        AppSettings.shared.incognitoIconName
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
        // V4.6.18 : le bandeau incognito respecte la visibilité des bandeaux historiques.
        TopBannerCenter.shared.show(
            id: "incognito",
            style: .info,
            title: "Mode incognito actif",
            message: "Rien n'est enregistré : ni l'historique de l'app, ni celui du compte.",
            actions: [TopBannerCenter.Action(title: "Quitter l'incognito") { [weak self] in
                self?.setActive(false)
            }],
            autoHide: nil
        )
    }
}
