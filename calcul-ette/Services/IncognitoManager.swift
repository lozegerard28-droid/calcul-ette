//
//  IncognitoManager.swift
//  calcul'ette
//
//  V4.6.17 : Mode incognito — « n'enregistre RIEN », ni du compte, ni de l'app.
//
//  Pendant une session incognito :
//    • Aucun historique local de visionnage (`UserBookmarks.recordWatchedVideo` no-op).
//    • La page vidéo et la lecture partent SANS les cookies du compte → aucune vue,
//      aucune entrée d'historique côté serveur, ping vcServerUrl supprimé.
//    • Recherche / accueil / profils / suggestions / catégories partent sans cookies
//      (aucune recherche ni navigation rattachée au compte).
//    • La reprise « dernier point lu » (état serveur par compte) est neutralisée.
//    • Favoris / playlists / abonnements (écritures au compte) sont désactivés.
//    • Les nouveaux téléchargements hors ligne sont refusés (une trace persistante
//      sur le disque contredit l'incognito).
//    • La traduction des titres via Google est suspendue (les titres trahiraient la session).
//    • Bandeau « Incognito » visible tant que le mode est actif.
//
//  La session est VOLATILE : elle se coupe automatiquement à la fermeture de l'app.
//  À la sortie, tout remet exactement comme avant (login, favoris, historique, rien purgé).
//

import Foundation
import UIKit

final class IncognitoManager {

    static let shared = IncognitoManager()

    /// Émis après chaque activation/désactivation (l'UI recharge ses états).
    static let didChange = Notification.Name("didChangeIncognito_V4617")

    /// Session volatile : jamais persistée. Repasse à false à chaque lancement de l'app.
    private(set) var isActive = false

    private init() {}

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

    // MARK: - Bandeau persistant

    func refreshBanner() {
        guard isActive else {
            TopBannerCenter.shared.dismiss(id: "incognito")
            return
        }
        // Libellés français bruts : la couche de traduction de l'app les traduit au moment
        // où les composants UIKit les affichent (convention des autres bandeaux).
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
