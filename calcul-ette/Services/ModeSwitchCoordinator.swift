//
//  ModeSwitchCoordinator.swift
//  calcul'ette
//
//  V4.6.26 : bascule fiable normal ↔ incognito depuis une fiche (vidéo, profil…).
//
//  Ancien problème : `VideoDetailViewController.switchMode` fermait la fiche,
//  changeait de mode puis tentait de présenter la nouvelle fiche pendant que
//  TabBarController reconstruisait ses onglets → la présentation échouait et
//  l'utilisateur se retrouvait sans rien (la vidéo « se fermait »).
//
//  Ici : on ferme toutes les feuilles, on change de mode, on attend que la
//  nouvelle hiérarchie (onglets, transition de fenêtre) soit stable, puis on
//  présente la fiche de destination depuis le contrôleur visible du moment,
//  avec plusieurs tentatives. Aucun état privé n'est transporté : la fiche
//  d'arrivée est reconstruite avec les seules données publiques (vidéo/profil).
//

import UIKit

final class ModeSwitchCoordinator {

    /// Bascule vers le mode demandé et rouvre `destination()` dans ce mode.
    /// - Parameters:
    ///   - goingIncognito : `true` pour ouvrir en incognito, `false` pour revenir au mode normal.
    ///   - presenter : le contrôleur à l'origine de l'action (ex. la fiche courante).
    ///   - destination : fabrique de la fiche d'arrivée (données publiques uniquement).
    static func switchMode(toIncognito goingIncognito: Bool,
                            from presenter: UIViewController?,
                            destination: @escaping () -> UIViewController) {
        guard IncognitoManager.shared.isActive != goingIncognito else { return }
        let makeDestination = destination
        let root = keyWindow()?.rootViewController

        let changeModeAndPresent: () -> Void = { [weak root] in
            IncognitoManager.shared.setActive(goingIncognito)
            let newController = makeDestination()
            // Laisse TabBarController reconstruire ses onglets et la transition de
            // fenêtre (snapshots) se terminer avant de présenter la fiche.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
                present(newController, root: root, attemptsLeft: 3)
            }
        }

        if let root = root, root.presentedViewController != nil {
            // Ferme toutes les feuilles (fiche vidéo, profil, aperçu…) ouvertes
            // par-dessus les onglets, pour repartir d'un état propre.
            root.dismiss(animated: true) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: changeModeAndPresent)
            }
        } else if let presenter = presenter, presenter.presentedViewController != nil || presenter.view.window != nil {
            presenter.dismiss(animated: true) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: changeModeAndPresent)
            }
        } else {
            changeModeAndPresent()
        }
    }

    // MARK: - Présentation robuste

    private static func present(_ controller: UIViewController, root: UIViewController?, attemptsLeft: Int) {
        guard attemptsLeft > 0 else { return }

        let host = visibleHost(root: root)
        guard let target = host,
              target.viewIfLoaded?.window != nil,
              target.presentedViewController == nil else {
            // Hiérarchie encore en mouvement (transition, alerte…) : on réessaie.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                present(controller, root: root, attemptsLeft: attemptsLeft - 1)
            }
            return
        }

        controller.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            controller.sheetPresentationController?.detents = [.large()]
            controller.sheetPresentationController?.prefersGrabberVisible = true
            controller.sheetPresentationController?.preferredCornerRadius = 24
        }
        target.present(controller, animated: true)
    }

    /// Contrôleur le plus haut de la hiérarchie d'onglets (hors modales).
    private static func visibleHost(root: UIViewController?) -> UIViewController? {
        guard let root = root else { return IncognitoManager.topPresenter() }
        if let tab = root as? UITabBarController {
            let selected = tab.selectedViewController ?? tab
            if let nav = selected as? UINavigationController {
                return nav.visibleViewController ?? nav.topViewController ?? nav
            }
            return selected
        }
        if let nav = root as? UINavigationController {
            return nav.visibleViewController ?? nav.topViewController ?? nav
        }
        return root
    }

    private static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.flatMap { $0.windows }.first
    }

    // MARK: - Aides d'interface (bouton « Voir en incognito » / « Voir avec historique »)

    /// Style commun du bouton de bascule (fiche vidéo, fiche profil).
    static func applyStyle(to button: UIButton, symbolName: String?, title: String) {
        let theme = ThemeManager.shared
        let incognito = IncognitoManager.shared.isActive
        var cfg = UIButton.Configuration.filled()
        cfg.title = title
        if let symbolName = symbolName {
            cfg.image = UIImage(systemName: symbolName,
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        }
        cfg.imagePadding = 8
        cfg.imagePlacement = .leading
        cfg.cornerStyle = .large
        cfg.background.cornerRadius = 15
        cfg.background.backgroundColor = theme.accentBackgroundColor
        cfg.baseForegroundColor = theme.accentForegroundColor
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        cfg.titleLineBreakMode = .byWordWrapping
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            return out
        }
        button.configuration = cfg
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.textAlignment = .center
        button.accessibilityLabel = title
        button.accessibilityHint = incognito
            ? "Repasse en mode normal et ouvre cette page avec l'historique du compte."
            : "Ouvre cette page dans une nouvelle session incognito, sans rien enregistrer."
    }
}
