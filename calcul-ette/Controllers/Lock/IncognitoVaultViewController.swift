//
//  IncognitoVaultViewController.swift
//  calcul'ette
//
//  V5.3.0 : onglet « Coffre » du mode incognito.
//
//  • N'existe que dans la barre d'onglets de l'incognito (séparation complète avec le
//    mode normal).
//  • Premier usage : création d'un mot de passe de 6 caractères minimum (aucune autre
//    règle), puis déverrouillage aux usages suivants.
//  • Affiche les vidéos enregistrées comme des cartes normales : miniature, titre,
//    durée, logo du site et compte (métadonnées chiffrées AES-256-GCM avec le lien).
//

import UIKit

final class IncognitoVaultViewController: UIViewController {

    private let rootStack = UIStackView()
    private let spacer = UIView()

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    private let authBox = UIStackView()
    private let authTitleLabel = UILabel()
    private let authInfoLabel = UILabel()
    private let passwordField = UITextField()
    private let confirmField = UITextField()
    private let errorLabel = UILabel()
    private let primaryButton = UIButton(type: .system)

    private let listBox = UIStackView()
    private let listInfoLabel = UILabel()
    private let lockButton = UIButton(type: .system)
    private let addButton = UIButton(type: .system)
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let deleteVaultButton = UIButton(type: .system)

    private enum Mode { case create, unlock, unlocked }
    private var mode: Mode = .unlock

    /// V5.3.0 : liens dont on a déjà tenté de récupérer la miniature / le titre.
    private var enrichmentAttempted = Set<String>()

    /// V5.6.0 : minuterie du blocage anti-brute-force du coffre.
    private var lockoutTimer: Timer?
    private var lastLockoutShownSeconds: Int = -1
    private var isShowingVaultLockout: Bool = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeManager.shared.backgroundColor
        setupViews()
        reloadUI()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onVaultChanged),
                                               name: .incognitoVaultDidChange,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onVaultChanged),
                                               name: IncognitoManager.didChange,
                                               object: nil)
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadUI()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        lockoutTimer?.invalidate()
        lockoutTimer = nil
    }

    deinit {
        lockoutTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func onVaultChanged() {
        DispatchQueue.main.async { [weak self] in self?.reloadUI() }
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, !tableView.isHidden else { return }
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: true)
    }

    // MARK: - Mise en page

    private func setupViews() {
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.axis = .vertical
        rootStack.spacing = 14
        rootStack.alignment = .fill
        view.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            rootStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8)
        ])

        // En-tête
        let iconBg = UIView()
        iconBg.translatesAutoresizingMaskIntoConstraints = false
        iconBg.backgroundColor = ThemeManager.shared.accentColor.withAlphaComponent(0.16)
        iconBg.layer.cornerRadius = 22
        iconBg.layer.cornerCurve = .continuous
        let icon = UIImageView(image: UIImage(systemName: "lock.shield.fill",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = ThemeManager.shared.accentColor
        icon.contentMode = .center
        iconBg.addSubview(icon)
        NSLayoutConstraint.activate([
            iconBg.widthAnchor.constraint(equalToConstant: 44),
            iconBg.heightAnchor.constraint(equalToConstant: 44),
            icon.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor)
        ])

        titleLabel.text = "Coffre incognito"
        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.75

        subtitleLabel.text = "Vidéos chiffrées · AES-256-GCM · mot de passe requis"
        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2

        let titleStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        titleStack.axis = .vertical
        titleStack.spacing = 2
        let headerRow = UIStackView(arrangedSubviews: [iconBg, titleStack])
        headerRow.axis = .horizontal
        headerRow.spacing = 12
        headerRow.alignment = .center
        rootStack.addArrangedSubview(headerRow)

        // Formulaire (création / déverrouillage)
        authBox.axis = .vertical
        authBox.spacing = 12
        authBox.alignment = .fill

        authTitleLabel.font = .systemFont(ofSize: 19, weight: .bold)
        authTitleLabel.textColor = .label
        authTitleLabel.numberOfLines = 0

        authInfoLabel.font = .preferredFont(forTextStyle: .subheadline)
        authInfoLabel.adjustsFontForContentSizeCategory = true
        authInfoLabel.textColor = .secondaryLabel
        authInfoLabel.numberOfLines = 0

        configureField(passwordField, placeholder: "Mot de passe (6 caractères minimum)", returnKey: .next)
        configureField(confirmField, placeholder: "Confirmer le mot de passe", returnKey: .done)
        passwordField.addTarget(self, action: #selector(primaryTapped), for: .editingDidEndOnExit)
        confirmField.addTarget(self, action: #selector(primaryTapped), for: .editingDidEndOnExit)
        passwordField.addTarget(self, action: #selector(fieldChanged), for: .editingChanged)
        confirmField.addTarget(self, action: #selector(fieldChanged), for: .editingChanged)

        errorLabel.font = .preferredFont(forTextStyle: .footnote)
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true

        var pCfg = UIButton.Configuration.filled()
        pCfg.title = "Déverrouiller"
        pCfg.cornerStyle = .large
        pCfg.buttonSize = .large
        pCfg.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
        pCfg.baseForegroundColor = ThemeManager.shared.accentForegroundColor
        primaryButton.configuration = pCfg
        primaryButton.addTarget(self, action: #selector(primaryTapped), for: .touchUpInside)
        primaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true

        [authTitleLabel, authInfoLabel, passwordField, confirmField, errorLabel, primaryButton]
            .forEach { authBox.addArrangedSubview($0) }
        rootStack.addArrangedSubview(authBox)

        // Coffre déverrouillé (liste des vidéos)
        listBox.axis = .vertical
        listBox.spacing = 12
        listBox.alignment = .fill

        listInfoLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        listInfoLabel.textColor = .secondaryLabel
        listInfoLabel.numberOfLines = 1

        var lockCfg = UIButton.Configuration.tinted()
        lockCfg.title = "Verrouiller"
        lockCfg.image = UIImage(systemName: "lock.fill")
        lockCfg.imagePadding = 5
        lockCfg.buttonSize = .small
        lockCfg.cornerStyle = .capsule
        lockCfg.baseBackgroundColor = ThemeManager.shared.accentColor
        lockCfg.baseForegroundColor = ThemeManager.shared.accentColor
        lockButton.configuration = lockCfg
        lockButton.addTarget(self, action: #selector(lockTapped), for: .touchUpInside)
        lockButton.setContentHuggingPriority(.required, for: .horizontal)
        lockButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let listHeader = UIStackView(arrangedSubviews: [listInfoLabel, lockButton])
        listHeader.axis = .horizontal
        listHeader.spacing = 8
        listHeader.alignment = .center
        listBox.addArrangedSubview(listHeader)

        var addCfg = UIButton.Configuration.tinted()
        addCfg.title = "Ajouter une vidéo"
        addCfg.image = UIImage(systemName: "plus.circle.fill")
        addCfg.imagePadding = 6
        addCfg.cornerStyle = .medium
        addCfg.baseBackgroundColor = ThemeManager.shared.accentColor
        addCfg.baseForegroundColor = ThemeManager.shared.accentColor
        addButton.configuration = addCfg
        addButton.addTarget(self, action: #selector(addTapped), for: .touchUpInside)
        listBox.addArrangedSubview(addButton)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 92
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(VaultVideoCell.self, forCellReuseIdentifier: VaultVideoCell.reuseID)
        tableView.layer.cornerRadius = 14
        tableView.layer.cornerCurve = .continuous
        tableView.clipsToBounds = true
        tableView.setContentHuggingPriority(.defaultLow, for: .vertical)
        tableView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        tableView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        listBox.addArrangedSubview(tableView)

        emptyLabel.text = "Aucune vidéo enregistrée.\nDans une vidéo en incognito, touchez « Ajouter au coffre incognito »."
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        listBox.addArrangedSubview(emptyLabel)

        var delCfg = UIButton.Configuration.plain()
        delCfg.title = "Supprimer définitivement le coffre"
        delCfg.image = UIImage(systemName: "trash")
        delCfg.imagePadding = 5
        delCfg.baseForegroundColor = .systemRed
        delCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            return out
        }
        deleteVaultButton.configuration = delCfg
        deleteVaultButton.addTarget(self, action: #selector(deleteVaultTapped), for: .touchUpInside)
        listBox.addArrangedSubview(deleteVaultButton)

        rootStack.addArrangedSubview(listBox)

        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        spacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .vertical)
        rootStack.addArrangedSubview(spacer)
    }

    private func configureField(_ field: UITextField, placeholder: String, returnKey: UIReturnKeyType) {
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholder = placeholder
        field.isSecureTextEntry = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.textContentType = .oneTimeCode
        field.returnKeyType = returnKey
        field.font = .systemFont(ofSize: 16)
        field.textColor = .label
        field.backgroundColor = ThemeManager.shared.cardColor
        field.layer.cornerRadius = 12
        field.layer.cornerCurve = .continuous
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.rightViewMode = .always
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        field.delegate = self
    }

    // MARK: - États

    private func reloadUI() {
        let manager = IncognitoVaultManager.shared
        if manager.isUnlocked {
            mode = .unlocked
        } else if manager.isConfigured {
            mode = .unlock
            enrichmentAttempted.removeAll()
        } else {
            mode = .create
            enrichmentAttempted.removeAll()
        }
        errorLabel.isHidden = true
        if mode != .unlock {
            stopVaultLockoutTimer()
            passwordField.isEnabled = true
            primaryButton.isEnabled = true
        }

        switch mode {
        case .create:
            authBox.isHidden = false
            listBox.isHidden = true
            spacer.isHidden = false
            authTitleLabel.text = "Créer votre coffre incognito"
            authInfoLabel.text = "Choisissez un mot de passe de 6 caractères minimum (chiffres, lettres, majuscules, minuscules, caractères spéciaux… peu importe).\n\nLe mot de passe n'est jamais enregistré. Les vidéos (lien, titre, miniature, durée) sont conservées chiffrées en AES-256-GCM avec une clé dérivée du mot de passe par PBKDF2-HMAC-SHA256 (310 000 tours)."
            passwordField.placeholder = "Mot de passe (6 caractères minimum)"
            confirmField.isHidden = false
            confirmField.placeholder = "Confirmer le mot de passe"
            passwordField.textContentType = .newPassword
            confirmField.textContentType = .newPassword
            var cfg = primaryButton.configuration
            cfg?.title = "Créer le coffre"
            cfg?.image = UIImage(systemName: "lock.shield.fill")
            cfg?.imagePadding = 8
            primaryButton.configuration = cfg
            passwordField.text = ""
            confirmField.text = ""
        case .unlock:
            authBox.isHidden = false
            listBox.isHidden = true
            spacer.isHidden = false
            authTitleLabel.text = "Coffre verrouillé"
            authInfoLabel.text = "Entrez votre mot de passe pour afficher et gérer les vidéos chiffrées."
            passwordField.placeholder = "Mot de passe"
            confirmField.isHidden = true
            passwordField.textContentType = .oneTimeCode
            var cfg = primaryButton.configuration
            cfg?.title = "Déverrouiller"
            cfg?.image = UIImage(systemName: "lock.open.fill")
            cfg?.imagePadding = 8
            primaryButton.configuration = cfg
            passwordField.text = ""
            confirmField.text = ""
            // V5.6.0 : si un blocage anti-brute-force est en cours, afficher le temps restant.
            refreshVaultLockoutUI()
        case .unlocked:
            authBox.isHidden = true
            listBox.isHidden = false
            spacer.isHidden = true
            passwordField.text = ""
            confirmField.text = ""
            let count = manager.entries.count
            listInfoLabel.text = count == 0 ? "Coffre déverrouillé" : "\(count) vidéo\(count > 1 ? "s" : "") chiffrée\(count > 1 ? "s" : "")"
            tableView.isHidden = count == 0
            emptyLabel.isHidden = count > 0
            tableView.reloadData()
            enrichMissingEntriesIfNeeded()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    /// V5.3.0 : complète les anciennes entrées « lien seul » (titre, miniature, durée)
    /// en interrogeant le site, une seule fois par lien et par déverrouillage.
    private func enrichMissingEntriesIfNeeded() {
        let manager = IncognitoVaultManager.shared
        guard manager.isUnlocked, IncognitoManager.shared.isActive else { return }
        for entry in manager.entries where entry.needsEnrichment {
            let link = entry.link
            if enrichmentAttempted.contains(link) { continue }
            enrichmentAttempted.insert(link)
            Task { [weak self] in
                let video = try? await VideoLinkResolver.resolve(link)
                await MainActor.run { [weak self] in
                    guard let self = self, let video = video else { return }
                    let current = IncognitoVaultManager.shared
                    guard current.isUnlocked, IncognitoManager.shared.isActive,
                          let idx = current.entries.firstIndex(where: { $0.link == link }) else { return }
                    try? current.updateEntry(at: idx, video: video)
                    self.tableView.reloadData()
                }
            }
        }
    }

    // MARK: - Actions

    @objc private func fieldChanged() {
        // V5.6.0 : ne pas masquer le compte à rebours du blocage anti-brute-force.
        if mode == .unlock && IncognitoVaultManager.shared.isUnlockLockedOut { return }
        errorLabel.isHidden = true
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    @objc private func primaryTapped() {
        view.endEditing(true)
        let manager = IncognitoVaultManager.shared
        let password = passwordField.text ?? ""
        // V5.6.0 : pendant le blocage, aucun essai n'est effectué (temps restant affiché).
        if mode == .unlock && manager.isUnlockLockedOut {
            refreshVaultLockoutUI()
            return
        }
        do {
            switch mode {
            case .create:
                guard password.count >= IncognitoVaultManager.minimumPasswordLength else {
                    showError("Le mot de passe doit contenir au moins 6 caractères.")
                    return
                }
                guard password == (confirmField.text ?? "") else {
                    showError("Les deux mots de passe ne sont pas identiques.")
                    return
                }
                ThemeManager.shared.haptic(.medium)
                try manager.configure(password: password)
                ThemeManager.shared.notificationHaptic(.success)
            case .unlock:
                ThemeManager.shared.haptic(.light)
                try manager.unlock(password: password)
                ThemeManager.shared.notificationHaptic(.success)
            case .unlocked:
                break
            }
            reloadUI()
        } catch IncognitoVaultManager.VaultError.wrongPassword {
            if manager.isUnlockLockedOut {
                refreshVaultLockoutUI()
            } else {
                showError("Mot de passe incorrect.")
            }
            ThemeManager.shared.notificationHaptic(.error)
        } catch IncognitoVaultManager.VaultError.tooManyAttempts(let seconds) {
            ThemeManager.shared.notificationHaptic(.error)
            passwordField.text = ""
            showVaultLockout(seconds: seconds)
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func showError(_ message: String) {
        isShowingVaultLockout = false
        errorLabel.text = message
        errorLabel.isHidden = false
    }

    // MARK: - V5.6.0 : Blocage anti-brute-force (affichage du temps restant)

    /// Met à jour l'écran selon l'état de blocage du coffre (sans essai).
    private func refreshVaultLockoutUI() {
        let manager = IncognitoVaultManager.shared
        guard mode == .unlock else { return }
        let remaining = manager.unlockLockoutSecondsRemaining()
        if remaining > 0 {
            showVaultLockout(seconds: remaining)
        } else {
            stopVaultLockoutTimer()
            passwordField.isEnabled = true
            primaryButton.isEnabled = true
            if isShowingVaultLockout {
                isShowingVaultLockout = false
                errorLabel.isHidden = true
            }
        }
    }

    private func showVaultLockout(seconds: Int) {
        let remaining = max(1, seconds)
        isShowingVaultLockout = true
        lastLockoutShownSeconds = remaining
        errorLabel.textColor = .systemRed
        errorLabel.text = "Trop d'essais. Réessayez dans \(remaining) s."
        errorLabel.isHidden = false
        passwordField.isEnabled = false
        primaryButton.isEnabled = false
        startVaultLockoutTimerIfNeeded()
    }

    private func startVaultLockoutTimerIfNeeded() {
        guard lockoutTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tickVaultLockout()
        }
        RunLoop.main.add(timer, forMode: .common)
        lockoutTimer = timer
    }

    private func tickVaultLockout() {
        let remaining = IncognitoVaultManager.shared.unlockLockoutSecondsRemaining()
        if remaining <= 0 {
            stopVaultLockoutTimer()
            isShowingVaultLockout = false
            passwordField.isEnabled = true
            primaryButton.isEnabled = true
            errorLabel.isHidden = true
            passwordField.text = ""
            return
        }
        guard remaining != lastLockoutShownSeconds else { return }
        lastLockoutShownSeconds = remaining
        errorLabel.text = "Trop d'essais. Réessayez dans \(remaining) s."
    }

    private func stopVaultLockoutTimer() {
        lockoutTimer?.invalidate()
        lockoutTimer = nil
        lastLockoutShownSeconds = -1
    }

    @objc private func lockTapped() {
        ThemeManager.shared.haptic(.light)
        IncognitoVaultManager.shared.lock()
        reloadUI()
    }

    @objc private func addTapped() {
        ThemeManager.shared.haptic()
        guard IncognitoVaultManager.shared.isUnlocked else { reloadUI(); return }
        let alert = UIAlertController(title: "Ajouter une vidéo",
                                      message: "Collez le lien d'une vidéo (Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang ou Eporner). Le lien et ses informations (titre, miniature) sont conservés chiffrés.",
                                      preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "https://…"
            tf.keyboardType = .URL
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Ajouter", style: .default) { [weak self, weak alert] _ in
            let raw = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self = self else { return }
            guard VideoLinkResolver.parse(raw) != nil else {
                self.presentSimpleAlert(title: "Lien non reconnu",
                                        message: "Collez le lien d'une vidéo Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang ou Eporner.")
                return
            }
            do {
                try IncognitoVaultManager.shared.add(link: raw)
                ThemeManager.shared.notificationHaptic(.success)
                self.reloadUI()
            } catch {
                self.presentSimpleAlert(title: "Coffre incognito", message: error.localizedDescription)
            }
        })
        present(alert, animated: true)
    }

    @objc private func deleteVaultTapped() {
        ThemeManager.shared.haptic(.medium)
        let alert = UIAlertController(title: "Supprimer le coffre ?",
                                      message: "Toutes les vidéos chiffrées seront définitivement effacées. Cette action est irréversible.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Supprimer", style: .destructive) { [weak self] _ in
            IncognitoVaultManager.shared.destroy()
            self?.reloadUI()
        })
        present(alert, animated: true)
    }

    private func presentSimpleAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func presentDetail(_ video: Video) {
        guard IncognitoVaultManager.shared.isUnlocked, IncognitoManager.shared.isActive else {
            reloadUI()
            return
        }
        let detail = VideoDetailViewController()
        detail.video = video
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }

    private func openLink(_ entry: IncognitoVaultEntry) {
        guard IncognitoVaultManager.shared.isUnlocked, IncognitoManager.shared.isActive else {
            reloadUI()
            return
        }
        ThemeManager.shared.haptic()
        let link = entry.link
        Task { [weak self] in
            var video: Video? = nil
            var failure: Error? = nil
            do {
                video = try await VideoLinkResolver.resolve(link)
            } catch {
                failure = error
                video = entry.video
            }
            guard let resolved = video else {
                await MainActor.run { [weak self] in
                    self?.presentSimpleAlert(title: "Ouverture impossible",
                                             message: failure?.localizedDescription ?? "Lien introuvable.")
                }
                return
            }
            // Complète la fiche chiffrée avec les infos réelles du site.
            await MainActor.run {
                let current = IncognitoVaultManager.shared
                if current.isUnlocked, let idx = current.entries.firstIndex(where: { $0.link == link }) {
                    try? current.updateEntry(at: idx, video: resolved)
                }
            }
            await MainActor.run { [weak self] in
                self?.presentDetail(resolved)
            }
        }
    }
}

extension IncognitoVaultViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === passwordField, mode == .create, confirmField.isHidden == false {
            confirmField.becomeFirstResponder()
        } else {
            textField.resignFirstResponder()
        }
        return true
    }
}

extension IncognitoVaultViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        IncognitoVaultManager.shared.entries.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: VaultVideoCell.reuseID, for: indexPath) as! VaultVideoCell
        let entries = IncognitoVaultManager.shared.entries
        guard indexPath.row < entries.count else { return cell }
        cell.configure(with: entries[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let entries = IncognitoVaultManager.shared.entries
        guard indexPath.row < entries.count else { return }
        openLink(entries[indexPath.row])
    }

    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let entries = IncognitoVaultManager.shared.entries
        guard indexPath.row < entries.count else { return nil }
        let entry = entries[indexPath.row]
        let delete = UIContextualAction(style: .destructive, title: "Supprimer") { [weak self] _, _, done in
            do {
                try IncognitoVaultManager.shared.remove(at: indexPath.row)
                done(true)
                self?.reloadUI()
            } catch {
                done(false)
            }
        }
        delete.image = UIImage(systemName: "trash")
        let copy = UIContextualAction(style: .normal, title: "Copier") { [weak self] _, _, done in
            UIPasteboard.general.string = entry.link
            ThemeManager.shared.notificationHaptic(.success)
            done(true)
            let toast = UIAlertController(title: "Lien copié", message: nil, preferredStyle: .alert)
            toast.addAction(UIAlertAction(title: "OK", style: .default))
            self?.present(toast, animated: true)
        }
        copy.image = UIImage(systemName: "doc.on.doc")
        copy.backgroundColor = ThemeManager.shared.accentColor
        return UISwipeActionsConfiguration(actions: [delete, copy])
    }
}

// MARK: - V5.3.0 : carte vidéo du coffre (miniature, titre, durée, site)

private final class VaultVideoCell: UITableViewCell {
    static let reuseID = "VaultVideoCell"

    private let card = UIView()
    private let thumbView = UIImageView()
    private let placeholderIcon = UIImageView()
    private let platformBadge = UIImageView()
    private let durationLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.6
        card.clipsToBounds = true
        contentView.addSubview(card)

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.layer.cornerRadius = 10
        thumbView.layer.cornerCurve = .continuous
        thumbView.backgroundColor = .tertiarySystemGroupedBackground
        card.addSubview(thumbView)

        placeholderIcon.translatesAutoresizingMaskIntoConstraints = false
        placeholderIcon.image = UIImage(systemName: "play.rectangle.fill",
                                        withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .regular))
        placeholderIcon.contentMode = .scaleAspectFit
        placeholderIcon.tintColor = ThemeManager.shared.accentColor.withAlphaComponent(0.75)
        thumbView.addSubview(placeholderIcon)

        platformBadge.translatesAutoresizingMaskIntoConstraints = false
        platformBadge.contentMode = .scaleAspectFit
        platformBadge.layer.shadowColor = UIColor.black.cgColor
        platformBadge.layer.shadowOpacity = 0.3
        platformBadge.layer.shadowRadius = 2
        platformBadge.layer.shadowOffset = CGSize(width: 0, height: 1)
        card.addSubview(platformBadge)

        durationLabel.translatesAutoresizingMaskIntoConstraints = false
        durationLabel.font = .systemFont(ofSize: 10.5, weight: .bold)
        durationLabel.textColor = .white
        durationLabel.textAlignment = .center
        durationLabel.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        durationLabel.layer.cornerRadius = 5
        durationLabel.layer.masksToBounds = true
        durationLabel.isHidden = true
        card.addSubview(durationLabel)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.numberOfLines = 2
        titleLabel.textColor = .label
        card.addSubview(titleLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 1
        card.addSubview(metaLabel)

        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        card.addSubview(chevron)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            thumbView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 112),
            thumbView.heightAnchor.constraint(equalToConstant: 63),
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: 83),

            placeholderIcon.centerXAnchor.constraint(equalTo: thumbView.centerXAnchor),
            placeholderIcon.centerYAnchor.constraint(equalTo: thumbView.centerYAnchor),

            platformBadge.leadingAnchor.constraint(equalTo: thumbView.leadingAnchor, constant: 5),
            platformBadge.topAnchor.constraint(equalTo: thumbView.topAnchor, constant: 5),
            platformBadge.widthAnchor.constraint(equalToConstant: 20),
            platformBadge.heightAnchor.constraint(equalToConstant: 20),

            durationLabel.trailingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: -4),
            durationLabel.bottomAnchor.constraint(equalTo: thumbView.bottomAnchor, constant: -4),
            durationLabel.heightAnchor.constraint(equalToConstant: 17),
            durationLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 34),

            titleLabel.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 11),
            titleLabel.topAnchor.constraint(equalTo: thumbView.topAnchor, constant: 1),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -6),

            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -6),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: thumbView.bottomAnchor),

            chevron.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            chevron.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 10),
            chevron.heightAnchor.constraint(equalToConstant: 16)
        ])
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func applyTheme() {
        let theme = ThemeManager.shared
        card.backgroundColor = theme.cardColor
        card.layer.borderColor = theme.cardBorderColor.cgColor
        thumbView.backgroundColor = IncognitoManager.shared.isActive ? ThemeManager.incognitoCard : .tertiarySystemGroupedBackground
        titleLabel.textColor = IncognitoManager.shared.isActive ? .white : .label
        metaLabel.textColor = theme.secondaryLabelColor
        placeholderIcon.tintColor = theme.accentColor.withAlphaComponent(0.75)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbView.cancelImageLoad()
        thumbView.image = nil
        thumbView.contentMode = .scaleAspectFill
        titleLabel.text = nil
        metaLabel.text = nil
        durationLabel.isHidden = true
        platformBadge.image = nil
        placeholderIcon.isHidden = false
    }

    func configure(with entry: IncognitoVaultEntry) {
        applyTheme()
        let platform = entry.platform
        platformBadge.image = PlatformBadgeRenderer.image(for: platform, size: 20)

        let rawTitle = (entry.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTitle.isEmpty, rawTitle != "Vidéo" {
            titleLabel.text = rawTitle
        } else {
            titleLabel.text = entry.link
        }
        var meta: [String] = [platform.displayName]
        if let uploader = entry.uploader, !uploader.isEmpty { meta.append(uploader) }
        if rawTitle.isEmpty || rawTitle == "Vidéo" { meta.append("Lien enregistré") }
        metaLabel.text = meta.joined(separator: " · ")

        if let d = entry.duration?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            durationLabel.text = " \(d) "
            durationLabel.isHidden = false
        } else {
            durationLabel.isHidden = true
        }

        if let raw = entry.thumb, !raw.isEmpty, let url = URL(string: raw) {
            placeholderIcon.isHidden = false
            thumbView.contentMode = .scaleAspectFill
            thumbView.setImage(with: url, placeholder: nil) { [weak self] img in
                guard let self = self else { return }
                self.placeholderIcon.isHidden = (img != nil)
                self.thumbView.contentMode = (img == nil) ? .center : .scaleAspectFill
            }
        } else {
            thumbView.cancelImageLoad()
            thumbView.image = nil
            thumbView.contentMode = .center
            placeholderIcon.isHidden = false
        }

        accessibilityLabel = rawTitle.isEmpty ? entry.link : rawTitle
        accessibilityHint = meta.joined(separator: ", ")
    }
}
