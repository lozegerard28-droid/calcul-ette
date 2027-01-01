//
//  PlatformWebLoginViewController.swift
//  calcul'ette
//
//  V5.0.0 : connexion par navigateur (WKWebView) pour les sites partenaires.
//  L'utilisateur se connecte sur le site du partenaire, puis « Terminé » récupère
//  les cookies du domaine et les confie à `PlatformSessionStore` (normal : persisté ;
//  incognito : mémoire seulement, data store non persistant, jamais partagé).
//

import UIKit
import WebKit

final class PlatformWebLoginViewController: UIViewController, WKNavigationDelegate {

    let platform: PlatformID
    /// Appelé après la fermeture : `true` si une session a été enregistrée.
    var onFinished: ((Bool) -> Void)?

    private var webView: WKWebView!
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let hintLabel = UILabel()
    private let hintContainer = UIView()

    init(platform: PlatformID) {
        self.platform = platform
        super.init(nibName: nil, bundle: nil)
        title = String(format: "Connexion à %@", platform.displayName)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        webView?.navigationDelegate = nil
        webView?.stopLoading()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let close = UIBarButtonItem(title: "Annuler", style: .plain, target: self, action: #selector(onCancel))
        let done = UIBarButtonItem(title: "Terminé", style: .done, target: self, action: #selector(onDone))
        navigationItem.leftBarButtonItem = close
        navigationItem.rightBarButtonItem = done

        let config = WKWebViewConfiguration()
        // Incognito : data store non persistant propre à cette ouverture, jamais partagé
        // avec le mode normal. Normal : data store par défaut (cookies par domaine).
        if IncognitoManager.shared.isActive {
            config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        } else {
            config.websiteDataStore = WKWebsiteDataStore.default()
        }
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        if #available(iOS 14.0, *) {
            config.defaultWebpagePreferences.preferredContentMode = .mobile
        }

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        if #available(iOS 16.4, *) {
            webView.isInspectable = false
        }
        view.addSubview(webView)

        hintContainer.translatesAutoresizingMaskIntoConstraints = false
        hintContainer.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.96)
        hintContainer.layer.cornerRadius = 14
        hintContainer.layer.cornerCurve = .continuous
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.text = "Connectez-vous sur le site, puis revenez ici et touchez « Terminé »."
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.adjustsFontForContentSizeCategory = true
        hintLabel.textColor = .secondaryLabel
        hintLabel.numberOfLines = 0
        hintContainer.addSubview(hintLabel)
        view.addSubview(hintContainer)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            hintContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            hintContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            hintContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            hintLabel.topAnchor.constraint(equalTo: hintContainer.topAnchor, constant: 9),
            hintLabel.bottomAnchor.constraint(equalTo: hintContainer.bottomAnchor, constant: -9),
            hintLabel.leadingAnchor.constraint(equalTo: hintContainer.leadingAnchor, constant: 12),
            hintLabel.trailingAnchor.constraint(equalTo: hintContainer.trailingAnchor, constant: -12),

            webView.topAnchor.constraint(equalTo: hintContainer.bottomAnchor, constant: 8),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        loadStartPage()
    }

    private func loadStartPage() {
        // Page d'accueil du site : l'utilisateur ouvre la connexion depuis la navigation.
        let raw = platform.baseURL + "/"
        guard let url = URL(string: raw) else { return }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(req)
        spinner.startAnimating()
    }

    // MARK: - Actions

    @objc private func onCancel() {
        dismiss(animated: true) { [onFinished] in onFinished?(false) }
    }

    @objc private func onDone() {
        spinner.startAnimating()
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            defer { DispatchQueue.main.async { self?.spinner.stopAnimating() } }
            guard let self = self else { return }
            let matched = cookies.filter { self.matchesPlatformDomain($0) }
            guard !matched.isEmpty else {
                DispatchQueue.main.async { self.showNoSessionAlert() }
                return
            }
            // V5.6.0 : ne plus marquer « connecté » sur de simples cookies anonymes
            // (âge, consentement). L'utilisateur confirme explicitement la session.
            DispatchQueue.main.async { self.confirmSession(cookies: matched) }
        }
    }

    /// V5.6.0 : demande de confirmation avant d'enregistrer les cookies du site.
    private func confirmSession(cookies: [HTTPCookie]) {
        let alert = UIAlertController(
            title: "Confirmer la connexion",
            message: String(format: "Vos cookies pour %@ ont été récupérés. Si vous êtes bien connecté sur le site, touchez « Je suis connecté » pour enregistrer la session. Sinon, continuez la connexion.", platform.displayName),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Continuer sur le site", style: .cancel))
        alert.addAction(UIAlertAction(title: "Je suis connecté", style: .default) { [weak self] _ in
            guard let self = self else { return }
            PlatformSessionStore.shared.storeBrowserCookies(platform: self.platform, cookies: cookies)
            PlatformSessionStore.shared.markConnected(platform: self.platform, username: nil, method: "browser")
            self.finishWithSuccess()
        })
        present(alert, animated: true)
    }

    private func matchesPlatformDomain(_ cookie: HTTPCookie) -> Bool {
        let bare = platform.host.lowercased().replacingOccurrences(of: "www.", with: "")
        let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return !bare.isEmpty && (domain == bare || domain.hasSuffix("." + bare) || bare.hasSuffix("." + domain))
    }

    private func finishWithSuccess() {
        let alert = UIAlertController(
            title: nil,
            message: String(format: "Session enregistrée pour %@.", platform.displayName),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let cb = self.onFinished
            self.dismiss(animated: true) { cb?(true) }
        })
        present(alert, animated: true)
    }

    private func showNoSessionAlert() {
        let alert = UIAlertController(
            title: nil,
            message: "Aucune session détectée. Terminez la connexion sur le site puis réessayez.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spinner.stopAnimating()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimating()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimating()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(.allow)
    }
}
