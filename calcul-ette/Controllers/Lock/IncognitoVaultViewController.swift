//
//  IncognitoVaultViewController.swift
//  calcul'ette
//
//  V5.2.0 : onglet « Coffre » du mode incognito.
//
//  • N'existe que dans la barre d'onglets de l'incognito (séparation complète avec le
//    mode normal).
//  • Premier usage : création d'un mot de passe de 6 caractères minimum (aucune autre
//    règle), puis déverrouillage aux usages suivants.
//  • Affiche uniquement les liens de vidéos enregistrés (chiffrés sur disque par
//    IncognitoVaultManager : PBKDF2-HMAC-SHA256 + AES-256-GCM).
//  • Chaque lien peut être copié, supprimé ou ouvert dans une fiche vidéo incognito.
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
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let emptyLabel = UILabel()
    private let deleteVaultButton = UIButton(type: .system)

    private enum Mode { case create, unlock, unlocked }
    private var mode: Mode = .unlock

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

    deinit {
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

        subtitleLabel.text = "Liens chiffrés · AES-256-GCM · mot de passe requis"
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

        // Coffre déverrouillé (liste des liens)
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
        addCfg.title = "Ajouter un lien"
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
        tableView.separatorStyle = .singleLine
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "VaultLinkCell")
        tableView.layer.cornerRadius = 14
        tableView.layer.cornerCurve = .continuous
        tableView.clipsToBounds = true
        tableView.setContentHuggingPriority(.defaultLow, for: .vertical)
        tableView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        tableView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        listBox.addArrangedSubview(tableView)

        emptyLabel.text = "Aucun lien enregistré.\nDans une vidéo en incognito, touchez « Ajouter au coffre incognito »."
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
        field.autocapitalizationType = .none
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
        } else {
            mode = .create
        }
        errorLabel.isHidden = true

        switch mode {
        case .create:
            authBox.isHidden = false
            listBox.isHidden = true
            spacer.isHidden = false
            authTitleLabel.text = "Créer votre coffre incognito"
            authInfoLabel.text = "Choisissez un mot de passe de 6 caractères minimum (chiffres, lettres, majuscules, minuscules, caractères spéciaux… peu importe).\n\nLe mot de passe n'est jamais enregistré. Seuls les liens des vidéos sont conservés, chiffrés en AES-256-GCM avec une clé dérivée du mot de passe par PBKDF2-HMAC-SHA256 (310 000 tours)."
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
            authInfoLabel.text = "Entrez votre mot de passe pour afficher et gérer les liens chiffrés."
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
        case .unlocked:
            authBox.isHidden = true
            listBox.isHidden = false
            spacer.isHidden = true
            passwordField.text = ""
            confirmField.text = ""
            let count = manager.links.count
            listInfoLabel.text = count == 0 ? "Coffre déverrouillé" : "\(count) lien\(count > 1 ? "s" : "") chiffré\(count > 1 ? "s" : "")"
            tableView.isHidden = count == 0
            emptyLabel.isHidden = count > 0
            tableView.reloadData()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    // MARK: - Actions

    @objc private func fieldChanged() {
        errorLabel.isHidden = true
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    @objc private func primaryTapped() {
        view.endEditing(true)
        let manager = IncognitoVaultManager.shared
        let password = passwordField.text ?? ""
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
            showError("Mot de passe incorrect.")
            ThemeManager.shared.notificationHaptic(.error)
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func showError(_ message: String) {
        errorLabel.text = message
        errorLabel.isHidden = false
    }

    @objc private func lockTapped() {
        ThemeManager.shared.haptic(.light)
        IncognitoVaultManager.shared.lock()
        reloadUI()
    }

    @objc private func addTapped() {
        ThemeManager.shared.haptic()
        guard IncognitoVaultManager.shared.isUnlocked else { reloadUI(); return }
        let alert = UIAlertController(title: "Ajouter un lien",
                                      message: "Collez le lien d'une vidéo (Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang ou Eporner). Seul le lien est conservé, chiffré.",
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
                                      message: "Tous les liens chiffrés seront définitivement effacés. Cette action est irréversible.",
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

    private func openLink(_ link: String) {
        guard IncognitoVaultManager.shared.isUnlocked, IncognitoManager.shared.isActive else {
            reloadUI()
            return
        }
        ThemeManager.shared.haptic()
        Task { [weak self] in
            do {
                let video = try await VideoLinkResolver.resolve(link)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    let detail = VideoDetailViewController()
                    detail.video = video
                    detail.modalPresentationStyle = .pageSheet
                    if #available(iOS 15.0, *) {
                        detail.sheetPresentationController?.detents = [.large()]
                        detail.sheetPresentationController?.prefersGrabberVisible = true
                        detail.sheetPresentationController?.preferredCornerRadius = 24
                    }
                    self.present(detail, animated: true)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.presentSimpleAlert(title: "Ouverture impossible", message: error.localizedDescription)
                }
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
        IncognitoVaultManager.shared.links.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "VaultLinkCell", for: indexPath)
        let links = IncognitoVaultManager.shared.links
        guard indexPath.row < links.count else { return cell }
        let link = links[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = link
        content.textProperties.font = .systemFont(ofSize: 13.5, weight: .medium)
        content.textProperties.color = .label
        content.textProperties.numberOfLines = 2
        content.textProperties.lineBreakMode = .byTruncatingMiddle
        if let parsed = VideoLinkResolver.parse(link) {
            content.secondaryText = "\(parsed.platform.displayName) · \(parsed.platform.host)"
        } else {
            content.secondaryText = "Lien de vidéo"
        }
        content.secondaryTextProperties.font = .systemFont(ofSize: 11.5, weight: .medium)
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: "link")
        content.imageProperties.tintColor = ThemeManager.shared.accentColor
        cell.contentConfiguration = content
        cell.backgroundColor = ThemeManager.shared.cardColor
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let links = IncognitoVaultManager.shared.links
        guard indexPath.row < links.count else { return }
        openLink(links[indexPath.row])
    }

    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let links = IncognitoVaultManager.shared.links
        guard indexPath.row < links.count else { return nil }
        let link = links[indexPath.row]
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
            UIPasteboard.general.string = link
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
