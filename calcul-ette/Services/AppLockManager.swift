//
//  AppLockManager_V41.swift  (V41 : + notification didUnlockApp)
//  calcul'ette
//
//  V36: Window-level security & Apple Calculator decoy coordinator:
//    - Presents a dedicated `UIWindow` above the entire app hierarchy so zero
//      frames or modals leak underneath while locked.
//    - Pauses any playing video/audio immediately on lock (`didEngageAppLock`).
//    - Switches seamlessly from Passcode prompt -> Apple Calculator decoy when
//      a wrong code is entered, and unlocks when `realCode + =` is typed in the Calculator.
//    - Applies a native `UIVisualEffectView` privacy blur in the iOS App Switcher.
//

import UIKit

extension Notification.Name {
    /// V41 : publié quand l'utilisateur vient de déverrouiller l'app (code ou Calculatrice).
    static let didUnlockApp = Notification.Name("didUnlockApp_V41")
}

final class AppLockManager {
    static let shared = AppLockManager()

    private weak var hostScene: UIWindowScene?
    private weak var mainAppWindow: UIWindow?
    private var lockWindow: UIWindow?
    private var switcherBlurView: UIVisualEffectView?
    private var backgroundEnteredAt: Date?
    private(set) var isLocked: Bool = false

    private init() {}

    func attach(scene: UIWindowScene, mainWindow: UIWindow) {
        self.hostScene = scene
        self.mainAppWindow = mainWindow
        if AppSettings.shared.isAppLockEnabled {
            presentLockGate(startInCalculator: AppSettings.shared.directCalculatorStealthMode, animated: false)
        }
    }

    // MARK: - Anti-brute-force du code d'accès (V5.6.0)
    //
    // Compteur d'échecs persistant (UserDefaults) et blocage progressif
    // à partir du 5e code faux : 30 s, 1 min, 2 min, 4 min, 8 min, puis 15 min.
    // Le blocage s'applique à l'écran de code ET à la Calculatrice leurre.
    // Tout succès (code ou biométrie) remet le compteur à zéro.

    private static let failedAttemptsKey = "appLockFailedAttempts_V56"
    private static let lockoutUntilKey = "appLockLockoutUntil_V56"
    static let maxAttemptsBeforeLockout = 5
    static let maxPasscodeLockout: TimeInterval = 15 * 60

    /// Nombre d'échecs consécutifs enregistrés (persistant).
    var failedPasscodeAttempts: Int {
        UserDefaults.standard.integer(forKey: Self.failedAttemptsKey)
    }

    /// Temps restant avant le prochain essai autorisé (0 si aucun blocage).
    var passcodeLockoutRemaining: TimeInterval {
        let until = UserDefaults.standard.double(forKey: Self.lockoutUntilKey)
        guard until > 0 else { return 0 }
        return max(0, Date(timeIntervalSince1970: until).timeIntervalSinceNow)
    }

    var isPasscodeLockoutActive: Bool {
        passcodeLockoutRemaining > 0
    }

    /// Secondes restantes (arrondi supérieur), pour l'affichage.
    func passcodeLockoutSecondsRemaining() -> Int {
        Int(ceil(passcodeLockoutRemaining))
    }

    /// Enregistre un code faux et applique le blocage progressif.
    /// Retourne la durée de blocage décidée (0 si aucun blocage).
    @discardableResult
    func registerFailedPasscodeAttempt() -> TimeInterval {
        let defaults = UserDefaults.standard
        let attempts = defaults.integer(forKey: Self.failedAttemptsKey) + 1
        defaults.set(attempts, forKey: Self.failedAttemptsKey)
        guard attempts >= Self.maxAttemptsBeforeLockout else { return 0 }
        // 5e échec → 30 s ; 6e → 60 s ; 7e → 120 s ; 8e → 240 s ; 9e → 480 s ; 10e+ → 900 s.
        let steps = Double(min(attempts - Self.maxAttemptsBeforeLockout, 5))
        let delay = min(30 * pow(2, steps), Self.maxPasscodeLockout)
        defaults.set(Date().addingTimeInterval(delay).timeIntervalSince1970, forKey: Self.lockoutUntilKey)
        return delay
    }

    /// Remet le compteur et le blocage à zéro (succès du code ou de la biométrie).
    func resetPasscodeAttempts() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.failedAttemptsKey)
        defaults.removeObject(forKey: Self.lockoutUntilKey)
    }

    // MARK: - Scene Lifecycle Hooks

    func handleWillResignActive() {
        guard AppSettings.shared.privacyBlurInSwitcher, !isLocked else { return }
        installSwitcherBlur()
    }

    func handleDidBecomeActive() {
        removeSwitcherBlur()
    }

    func handleDidEnterBackground() {
        backgroundEnteredAt = Date()
        if AppSettings.shared.isAppLockEnabled && AppSettings.shared.lockDelay == .immediately {
            // Engage lock right as the app enters background so zero frame flashes on reopen!
            presentLockGate(startInCalculator: AppSettings.shared.directCalculatorStealthMode, animated: false)
        } else if AppSettings.shared.privacyBlurInSwitcher {
            installSwitcherBlur()
        }
    }

    func handleWillEnterForeground() {
        removeSwitcherBlur()
        guard AppSettings.shared.isAppLockEnabled else {
            backgroundEnteredAt = nil
            return
        }
        if isLocked {
            backgroundEnteredAt = nil
            return
        }
        if let bgDate = backgroundEnteredAt {
            let elapsed = Date().timeIntervalSince(bgDate)
            backgroundEnteredAt = nil
            if elapsed >= AppSettings.shared.lockDelay.seconds {
                presentLockGate(startInCalculator: AppSettings.shared.directCalculatorStealthMode, animated: false)
            }
        }
    }

    // MARK: - Manual Actions (from Settings)

    func lockImmediately(startInCalculator: Bool = false) {
        guard AppSettings.shared.isAppLockEnabled else { return }
        presentLockGate(startInCalculator: startInCalculator, animated: true)
    }

    // MARK: - Lock Window Presentation

    private func resolvedScene() -> UIWindowScene? {
        if let s = hostScene { return s }
        return UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
    }

    private func presentLockGate(startInCalculator: Bool, animated: Bool) {
        guard let scene = resolvedScene() else { return }
        removeSwitcherBlur()

        // Pause any active video/audio player immediately
        NotificationCenter.default.post(name: .didEngageAppLock, object: nil)
        mainAppWindow?.endEditing(true)

        let win: UIWindow
        if let existing = lockWindow {
            win = existing
        } else {
            let created = UIWindow(windowScene: scene)
            created.windowLevel = .alert + 1
            created.backgroundColor = startInCalculator ? .black : .systemBackground
            lockWindow = created
            win = created
        }

        isLocked = true
        let rootVC: UIViewController
        if startInCalculator {
            win.tag = 99_036 // Keep Calculator pure dark regardless of app theme
            win.overrideUserInterfaceStyle = .dark
            rootVC = makeCalculatorController()
        } else {
            win.tag = 0
            let mode = ThemeManager.shared.mode
            // V4.6.23 : l'incognito impose le thème sombre, même sur l'écran de code.
            if IncognitoManager.shared.isActive {
                win.overrideUserInterfaceStyle = .dark
            } else {
                win.overrideUserInterfaceStyle = mode == .dark ? .dark : (mode == .light ? .light : .unspecified)
            }
            win.tintColor = ThemeManager.shared.accentColor
            rootVC = makePasscodeUnlockController()
        }
        win.rootViewController = rootVC

        if animated && !UIAccessibility.isReduceMotionEnabled {
            win.alpha = 0
            win.makeKeyAndVisible()
            rootVC.view.frame = win.bounds
            rootVC.view.setNeedsLayout()
            rootVC.view.layoutIfNeeded()
            UIView.animate(withDuration: 0.20, delay: 0, options: .curveEaseOut) {
                win.alpha = 1
            }
        } else {
            win.alpha = 1
            win.makeKeyAndVisible()
            rootVC.view.frame = win.bounds
            rootVC.view.setNeedsLayout()
            rootVC.view.layoutIfNeeded()
        }
    }

    private func switchToCalculatorDecoy() {
        guard let win = lockWindow else { return }
        NotificationCenter.default.post(name: .didEngageAppLock, object: nil)
        win.tag = 99_036
        win.overrideUserInterfaceStyle = .dark
        win.backgroundColor = .black
        let calc = makeCalculatorController()
        calc.loadViewIfNeeded()
        calc.view.frame = win.bounds
        calc.view.setNeedsLayout()
        calc.view.layoutIfNeeded()

        let duration = UIAccessibility.isReduceMotionEnabled ? 0.12 : 0.24
        UIView.transition(
            with: win,
            duration: duration,
            options: .transitionCrossDissolve,
            animations: {
                win.rootViewController = calc
                calc.view.frame = win.bounds
                calc.view.layoutIfNeeded()
            }
        )
    }

    private func unlockApp() {
        guard let win = lockWindow else {
            isLocked = false
            NotificationCenter.default.post(name: .didUnlockApp, object: nil)
            return
        }
        isLocked = false
        backgroundEnteredAt = nil
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let duration = reduceMotion ? 0.15 : 0.26

        UIView.animate(withDuration: duration, delay: 0, options: .curveEaseOut, animations: {
            win.alpha = 0
            if !reduceMotion {
                win.transform = CGAffineTransform(scaleX: 1.04, y: 1.04)
            }
        }) { [weak self] _ in
            win.isHidden = true
            win.rootViewController = nil
            win.transform = .identity
            self?.lockWindow = nil
            self?.mainAppWindow?.makeKeyAndVisible()
            ThemeManager.shared.apply()
            NotificationCenter.default.post(name: .didUnlockApp, object: nil)
        }
    }

    private func makePasscodeUnlockController() -> PasscodeEntryViewController_V37 {
        let vc = PasscodeEntryViewController_V37(mode: .unlock)
        vc.onUnlockSuccess = { [weak self] in
            self?.unlockApp()
        }
        vc.onWrongCodeOpenCalculator = { [weak self] in
            self?.switchToCalculatorDecoy()
        }
        return vc
    }

    private func makeCalculatorController() -> AppleCalculatorViewController_V37 {
        let calc = AppleCalculatorViewController_V37()
        calc.isPreviewMode = false
        calc.onSecretUnlock = { [weak self] in
            self?.unlockApp()
        }
        return calc
    }

    // MARK: - iOS App Switcher Privacy Blur

    private func installSwitcherBlur() {
        guard switcherBlurView == nil, let win = mainAppWindow else { return }
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.frame = win.bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        blur.isUserInteractionEnabled = false

        let lockImg = UIImageView(image: UIImage(systemName: "eye.slash.fill",
                                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)))
        lockImg.tintColor = .secondaryLabel
        lockImg.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(lockImg)
        NSLayoutConstraint.activate([
            lockImg.centerXAnchor.constraint(equalTo: blur.contentView.centerXAnchor),
            lockImg.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor)
        ])

        // V4611/V4614 : le flou vit dans la vue RACINE (jamais sur la fenêtre, jamais
        // au-dessus des vues présentées) ET n'est pas installé pendant qu'un écran est
        // présenté — LiveContainer peut déclencher un faux resignActive à tout moment.
        guard win.rootViewController?.presentedViewController == nil else { return }
        (win.rootViewController?.view ?? win).addSubview(blur)
        switcherBlurView = blur
    }

    /// V4611 : purge immédiate, sans animation — appelée par les écrans critiques
    /// (connexion web) pour garantir qu'aucun flou résiduel ne les recouvre.
    func purgeSwitcherBlurNow() {
        guard let blur = switcherBlurView else { return }
        switcherBlurView = nil
        blur.removeFromSuperview()
    }

    private func removeSwitcherBlur() {
        guard let blur = switcherBlurView else { return }
        switcherBlurView = nil
        UIView.animate(withDuration: 0.14, animations: {
            blur.alpha = 0
        }) { _ in
            blur.removeFromSuperview()
        }
    }
}
