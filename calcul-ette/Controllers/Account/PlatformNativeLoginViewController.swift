//
//  PlatformNativeLoginViewController.swift
//  calcul'ette
//
//  V5.0.0 : formulaire de connexion native générique pour un site partenaire.
//  Pornhub garde son écran natif historique (`LoginViewController`) ; ce contrôleur
//  sert aux sites dont le provider expose `loginNative`. En cas d'échec, le message
//  du provider est affiché (par exemple : utilisez la connexion par navigateur).
//

import UIKit

final class PlatformNativeLoginViewController: UIViewController {

    let platform: PlatformID
    var onSuccess: (() -> Void)?

    private let identifierField = UITextField()
    private let passwordField = UITextField()
    private let errorLabel = UILabel()
    private let loginButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private var isSubmitting = false

    init(platform: PlatformID) {
        self.platform = platform
        super.init(nibName: nil, bundle: nil)
        title = "Connexion native"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Annuler", style: .plain, target: self, action: #selector(onCancel))

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.alignment = .fill
        scrollView.addSubview(contentStack)

        // Badge + titre du site
        let badge = PlatformBadgeView(platform: platform, size: 44)
        let nameLabel = UILabel()
        nameLabel.font = ThemeManager.roundedFont(size: 20, weight: .bold)
        nameLabel.textColor = .label
        nameLabel.text = String(format: "Connexion à %@", platform.displayName)
        nameLabel.numberOfLines = 0
        let header = UIStackView(arrangedSubviews: [badge, nameLabel])
        header.axis = .horizontal
        header.spacing = 12
        header.alignment = .center
        contentStack.addArrangedSubview(header)
        contentStack.setCustomSpacing(18, after: header)

        configureField(identifierField, placeholder: "Identifiant ou e-mail")
        identifierField.textContentType = .username
        identifierField.autocapitalizationType = .none
        identifierField.autocorrectionType = .no
        identifierField.keyboardType = .emailAddress
        identifierField.returnKeyType = .next
        identifierField.delegate = self

        configureField(passwordField, placeholder: "Mot de passe")
        passwordField.textContentType = .password
        passwordField.isSecureTextEntry = true
        passwordField.autocapitalizationType = .none
        passwordField.autocorrectionType = .no
        passwordField.returnKeyType = .done
        passwordField.delegate = self

        contentStack.addArrangedSubview(identifierField)
        contentStack.addArrangedSubview(passwordField)

        errorLabel.font = .preferredFont(forTextStyle: .footnote)
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        contentStack.addArrangedSubview(errorLabel)

        var cfg = UIButton.Configuration.filled()
        cfg.title = "Se connecter"
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = ThemeManager.shared.accentBackgroundColor
        cfg.baseForegroundColor = ThemeManager.shared.accentForegroundColor
        loginButton.configuration = cfg
        loginButton.translatesAutoresizingMaskIntoConstraints = false
        loginButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        loginButton.addTarget(self, action: #selector(onSubmit), for: .touchUpInside)
        contentStack.addArrangedSubview(loginButton)
        contentStack.setCustomSpacing(10, after: loginButton)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        contentStack.addArrangedSubview(spinner)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20)
        ])
    }

    private func configureField(_ field: UITextField, placeholder: String) {
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholder = placeholder
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.backgroundColor = .secondarySystemGroupedBackground
        field.layer.cornerRadius = 12
        field.layer.cornerCurve = .continuous
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.rightViewMode = .always
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
    }

    @objc private func onCancel() {
        dismiss(animated: true)
    }

    @objc private func onSubmit() {
        guard !isSubmitting else { return }
        view.endEditing(true)
        let identifier = identifierField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let password = passwordField.text ?? ""
        guard !identifier.isEmpty, !password.isEmpty else {
            showError("Connexion impossible. Vérifiez vos identifiants.")
            return
        }
        isSubmitting = true
        errorLabel.isHidden = true
        spinner.startAnimating()
        loginButton.isEnabled = false
        var cfg = loginButton.configuration
        cfg?.showsActivityIndicator = true
        cfg?.title = "Connexion…"
        loginButton.configuration = cfg

        let platform = self.platform
        Task { [weak self] in
            let result = await PlatformRegistry.shared.provider(for: platform).loginNative(identifier: identifier, password: password)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isSubmitting = false
                self.spinner.stopAnimating()
                self.loginButton.isEnabled = true
                var cfg = self.loginButton.configuration
                cfg?.showsActivityIndicator = false
                cfg?.title = "Se connecter"
                self.loginButton.configuration = cfg
                switch result {
                case .success:
                    PlatformSessionStore.shared.saveCredentials(platform: platform, identifier: identifier, password: password)
                    PlatformSessionStore.shared.markConnected(platform: platform, username: identifier, method: "native")
                    self.onSuccess?()
                    self.dismiss(animated: true)
                case .failure(let message):
                    self.showError(message.isEmpty ? "Connexion impossible. Vérifiez vos identifiants." : message)
                }
            }
        }
    }

    private func showError(_ message: String) {
        errorLabel.text = message
        errorLabel.isHidden = false
    }
}

extension PlatformNativeLoginViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === identifierField {
            passwordField.becomeFirstResponder()
        } else {
            textField.resignFirstResponder()
            onSubmit()
        }
        return true
    }
}
