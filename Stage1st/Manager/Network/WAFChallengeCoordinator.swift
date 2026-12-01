//
//  WAFChallengeCoordinator.swift
//  Stage1st
//
//  Coordinates manual user WAF / CAPTCHA verification and web login using the exact same
//  WKWebView instance as WebKitBridgeTransport, with zero auto-dismiss loops.
//

import UIKit
import WebKit
import SnapKit
import Alamofire

enum InAppWebAuthMode {
    case wafVerification(targetURL: URL, alreadyLoaded: Bool)
    case webLogin
}

final class WAFChallengeCoordinator {
    static let shared = WAFChallengeCoordinator()

    private(set) var isPresenting = false
    private var pendingCompletions: [(Bool) -> Void] = []
    private var lastCancelledDate: Date?
    private var lastPassedDate: Date?
    private let cancelCooldown: TimeInterval = 10.0
    private let postPassCooldown: TimeInterval = 4.0

    private init() {}

    /// Triggered automatically when any API call or origin bootstrap hits a WAF / CAPTCHA page.
    /// Concurrent callers share a single modal sheet and all resume once the user finishes verification.
    func handleWAFChallenge(
        targetURL: URL?,
        alreadyLoadedInSharedWebView: Bool = false,
        completion: @escaping (Bool) -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else {
                completion(false)
                return
            }

            if !self.isPresenting,
               let lastCancelled = self.lastCancelledDate,
               Date().timeIntervalSince(lastCancelled) < self.cancelCooldown {
                S1LogDebug("[WAF] Skipping prompt due to recent user cancellation cooldown")
                completion(false)
                return
            }

            if !self.isPresenting,
               let lastPassed = self.lastPassedDate,
               Date().timeIntervalSince(lastPassed) < self.postPassCooldown {
                S1LogWarn("[WAF] Hit WAF immediately after user dismissed sheet; avoiding instant re-pop")
                Toast.shared.post(message: "验证未生效，请下拉刷新或稍后重试", duration: .second(2.5))
                completion(false)
                return
            }

            self.pendingCompletions.append(completion)

            if self.isPresenting {
                S1LogDebug("[WAF] Already presenting challenge sheet; queued caller (\(self.pendingCompletions.count))")
                return
            }

            let resolvedURL = self.resolveDisplayURL(from: targetURL)
            self.presentSheet(
                mode: .wafVerification(targetURL: resolvedURL, alreadyLoaded: alreadyLoadedInSharedWebView),
                presenter: nil
            )
        }
    }

    /// Triggered manually from Settings or Login for verification or web-based login.
    func presentManual(
        mode: InAppWebAuthMode,
        from presenter: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else {
                completion?(false)
                return
            }
            self.lastCancelledDate = nil
            if let completion = completion {
                self.pendingCompletions.append(completion)
            }
            if self.isPresenting {
                return
            }
            self.presentSheet(mode: mode, presenter: presenter)
        }
    }

    private func resolveDisplayURL(from failedURL: URL?) -> URL {
        let baseMain = AppEnvironment.current.serverAddress.main
        if let failedURL = failedURL, !failedURL.path.contains("/api/mobile/") {
            return failedURL
        }
        return URL(string: baseMain + "/forum.php") ?? URL(string: "https://stage1st.com/2b/forum.php")!
    }

    private func presentSheet(mode: InAppWebAuthMode, presenter: UIViewController?) {
        guard let hostVC = presenter ?? Self.topMostViewController() else {
            S1LogWarn("[WAF] Unable to find topMostViewController to present verification sheet")
            self.completeAll(passed: false)
            return
        }

        isPresenting = true

        // Borrow the exact same native WKWebView instance without overwriting its WAF cookies or UA.
        let sharedWebView = WebKitBridgeTransport.shared.borrowWebViewForUI()
        let challengeVC = WAFChallengeViewController(mode: mode, webView: sharedWebView) { [weak self] passed in
            guard let self = self else { return }
            self.isPresenting = false
            if passed {
                self.lastPassedDate = Date()
            } else {
                self.lastCancelledDate = Date()
            }
            WebKitBridgeTransport.shared.returnWebViewFromUI(passed: passed)
            self.completeAll(passed: passed)
        }

        let nav = UINavigationController(rootViewController: challengeVC)
        nav.modalPresentationStyle = .pageSheet
        nav.presentationController?.delegate = challengeVC
        hostVC.present(nav, animated: true, completion: nil)
    }

    private func completeAll(passed: Bool) {
        let callbacks = pendingCompletions
        pendingCompletions.removeAll()
        isPresenting = false
        for callback in callbacks {
            callback(passed)
        }
    }

    private static func topMostViewController() -> UIViewController? {
        let keyWindow: UIWindow?
        if #available(iOS 13.0, *) {
            keyWindow = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow } ?? UIApplication.shared.windows.first
        } else {
            keyWindow = UIApplication.shared.keyWindow
        }

        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

// MARK: - In-App Verification & Web Login ViewController

final class WAFChallengeViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, UIAdaptivePresentationControllerDelegate {
    private let mode: InAppWebAuthMode
    private let webView: WKWebView
    private let onComplete: (Bool) -> Void
    private var didFinishCallback = false
    private var hasNotifiedPass = false

    private let bannerView = UIView()
    private let bannerLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let toolBar = UIToolbar(frame: .zero)

    private var backItem: UIBarButtonItem!
    private var forwardItem: UIBarButtonItem!
    private var progressObservation: NSKeyValueObservation?
    private var statusCheckWorkItem: DispatchWorkItem?

    init(mode: InAppWebAuthMode, webView: WKWebView, onComplete: @escaping (Bool) -> Void) {
        self.mode = mode
        self.webView = webView
        self.onComplete = onComplete
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        statusCheckWorkItem?.cancel()
        progressObservation?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupNavigationBar()
        setupViews()
        applyTheme()
        loadInitialPageIfNeeded()
    }

    private func setupNavigationBar() {
        switch mode {
        case .wafVerification:
            navigationItem.title = "安全验证"
        case .webLogin:
            navigationItem.title = "网页登录"
        }

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(cancelTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成并刷新",
            style: .done,
            target: self,
            action: #selector(doneTapped)
        )
    }

    private func setupViews() {
        bannerLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .medium)
        bannerLabel.numberOfLines = 2
        bannerLabel.textAlignment = .center
        switch mode {
        case .wafVerification:
            bannerLabel.text = "请完成下方验证；看到正常论坛页面后，点右上角「完成并刷新」"
        case .webLogin:
            bannerLabel.text = "请在网页完成验证与登录，登录成功后点右上角「完成并刷新」"
        }

        bannerView.addSubview(bannerLabel)
        bannerLabel.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(8)
            make.bottom.equalToSuperview().offset(-8)
            make.leading.equalToSuperview().offset(14)
            make.trailing.equalToSuperview().offset(-14)
        }

        view.addSubview(bannerView)
        bannerView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalToSuperview()
        }

        view.addSubview(progressView)
        progressView.snp.makeConstraints { make in
            make.top.equalTo(bannerView.snp.bottom)
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(2.0)
        }

        backItem = UIBarButtonItem(image: UIImage(systemName: "chevron.left"), style: .plain, target: self, action: #selector(goBack))
        forwardItem = UIBarButtonItem(image: UIImage(systemName: "chevron.right"), style: .plain, target: self, action: #selector(goForward))
        let refreshItem = UIBarButtonItem(image: UIImage(systemName: "arrow.clockwise"), style: .plain, target: self, action: #selector(reloadPage))
        let clearItem = UIBarButtonItem(image: UIImage(systemName: "trash"), style: .plain, target: self, action: #selector(clearCookiesAndReload))
        let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        backItem.isEnabled = webView.canGoBack
        forwardItem.isEnabled = webView.canGoForward
        toolBar.setItems([backItem, flex, forwardItem, flex, refreshItem, flex, clearItem], animated: false)

        view.addSubview(toolBar)
        toolBar.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(view.safeAreaLayoutGuide.snp.bottom)
        }

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        view.addSubview(webView)
        webView.snp.makeConstraints { make in
            make.top.equalTo(progressView.snp.bottom)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(toolBar.snp.top)
        }

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
            guard let self = self, let value = change.newValue else { return }
            DispatchQueue.main.async {
                if value >= 1.0 {
                    UIView.animate(withDuration: 0.25, animations: {
                        self.progressView.setProgress(1.0, animated: true)
                        self.progressView.alpha = 0.0
                    }, completion: { _ in
                        self.progressView.setProgress(0.0, animated: false)
                    })
                } else {
                    self.progressView.alpha = 1.0
                    self.progressView.setProgress(Float(value), animated: true)
                }
            }
        }
    }

    private func applyTheme() {
        let colorManager = AppEnvironment.current.colorManager
        let isDark = colorManager.isDarkTheme()

        view.backgroundColor = colorManager.colorForKey("default.background.light")
        bannerView.backgroundColor = colorManager.colorForKey("appearance.navigationbar.bartint")
        bannerLabel.textColor = colorManager.colorForKey("appearance.navigationbar.title")
        progressView.tintColor = colorManager.colorForKey("default.text.tint")

        navigationController?.navigationBar.barStyle = isDark ? .black : .default
        navigationController?.navigationBar.barTintColor = colorManager.colorForKey("appearance.navigationbar.bartint")
        navigationController?.navigationBar.tintColor = colorManager.colorForKey("appearance.navigationbar.tint")
        navigationController?.navigationBar.titleTextAttributes = [
            .foregroundColor: colorManager.colorForKey("appearance.navigationbar.title"),
            .font: UIFont.boldSystemFont(ofSize: 17.0)
        ]

        toolBar.barStyle = isDark ? .black : .default
        toolBar.barTintColor = colorManager.colorForKey("appearance.toolbar.bartint")
        toolBar.tintColor = colorManager.colorForKey("appearance.toolbar.tint")
    }

    private func loadInitialPageIfNeeded() {
        switch mode {
        case let .wafVerification(targetURL, alreadyLoaded):
            if alreadyLoaded, webView.url != nil {
                return
            }
            webView.load(URLRequest(url: targetURL))
        case .webLogin:
            let base = AppEnvironment.current.serverAddress.main
            let url = URL(string: base + "/member.php?mod=logging&action=login&mobile=2")
                ?? URL(string: base + "/forum.php")!
            webView.load(URLRequest(url: url))
        }
    }

    // MARK: - Actions

    @objc private func cancelTapped() {
        finish(passed: false, syncCookies: false, dismissSelf: true)
    }

    @objc private func doneTapped() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        finish(passed: true, syncCookies: true, dismissSelf: true)
    }

    @objc private func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    @objc private func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    @objc private func reloadPage() {
        webView.reload()
    }

    @objc private func clearCookiesAndReload() {
        CookieSyncManager.shared.clearForumCookies { [weak self] in
            guard let self = self else { return }
            self.bannerLabel.text = "已清除当前站点 Cookie，正在重新加载…"
            let base = AppEnvironment.current.serverAddress.main
            let url: URL
            switch self.mode {
            case let .wafVerification(targetURL, _):
                url = targetURL
            case .webLogin:
                url = URL(string: base + "/member.php?mod=logging&action=login&mobile=2") ?? URL(string: base + "/forum.php")!
            }
            self.webView.load(URLRequest(url: url))
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(passed: hasNotifiedPass, syncCookies: hasNotifiedPass, dismissSelf: false)
    }

    private func finish(passed: Bool, syncCookies: Bool, dismissSelf: Bool) {
        guard !didFinishCallback else { return }
        didFinishCallback = true
        statusCheckWorkItem?.cancel()

        let shouldRefreshUser: Bool
        if case .webLogin = mode, passed {
            shouldRefreshUser = true
        } else {
            shouldRefreshUser = false
        }

        // Sync cookies asynchronously in the background — never block dismissing the modal on WKHTTPCookieStore.
        if syncCookies {
            CookieSyncManager.shared.syncWebKitToSharedStorage()
        }

        let afterDismiss: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.onComplete(passed)
            if shouldRefreshUser {
                Self.refreshUsernameAfterWebLogin()
            }
        }

        if dismissSelf {
            let controllerToDismiss = self.navigationController ?? self
            if controllerToDismiss.presentingViewController != nil {
                controllerToDismiss.dismiss(animated: true, completion: afterDismiss)
            } else {
                self.dismiss(animated: true, completion: afterDismiss)
            }
        } else {
            afterDismiss()
        }
    }

    private static func refreshUsernameAfterWebLogin() {
        let fid = AppEnvironment.current.settings.forumOrderV2.value.first ?? 75
        AppEnvironment.current.apiService.topics(in: fid, page: 1) { result in
            if case let .success(parsed) = result, let username = parsed.username, !username.isEmpty {
                AppEnvironment.current.settings.currentUsername.value = username
                NotificationCenter.default.post(name: DiscuzClient.loginStatusDidChangeNotification, object: nil)
                DispatchQueue.main.async {
                    Toast.shared.post(message: "已登录：\(username)", duration: .second(2.0))
                }
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        backItem.isEnabled = webView.canGoBack
        forwardItem.isEnabled = webView.canGoForward
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        backItem.isEnabled = webView.canGoBack
        forwardItem.isEnabled = webView.canGoForward

        statusCheckWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.updateBannerIfPassed()
        }
        statusCheckWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: workItem)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    /// Gently updates the top banner once normal forum content appears, without auto-dismissing the sheet.
    private func updateBannerIfPassed() {
        guard !didFinishCallback else { return }

        let js = """
        (function() {
            var title = document.title || '';
            var html = (document.documentElement && document.documentElement.innerHTML) ? document.documentElement.innerHTML.slice(0, 4000) : '';
            return JSON.stringify({ title: title, html: html });
        })()
        """

        webView.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self,
                  !self.didFinishCallback,
                  let jsonString = result as? String,
                  let data = jsonString.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String]
            else {
                return
            }

            let title = (dict["title"] ?? "").lowercased()
            let html = (dict["html"] ?? "").lowercased()

            let stillBlocked = html.contains("_waf_is_mobile")
                || html.contains("window._waf_")
                || html.contains("acw_sc")
                || html.contains("en_tip")
                || html.contains("cn_tip")
                || html.contains("cf-browser-verification")
                || html.contains("turnstile")
                || html.contains("滑动验证")
                || html.contains("人机验证")
                || html.contains("安全验证")
                || title.isEmpty

            let looksLikeForum = title.contains("stage1st")
                || title.contains("saraba1st")
                || html.contains("discuz")
                || html.contains("formhash")

            if !stillBlocked && looksLikeForum {
                if !self.hasNotifiedPass {
                    self.hasNotifiedPass = true
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.success)
                }
                UIView.animate(withDuration: 0.2) {
                    if case .webLogin = self.mode {
                        self.bannerLabel.text = "页面已就绪，完成登录后请点击右上角「完成并刷新」"
                    } else {
                        self.bannerLabel.text = "✓ 验证已通过！请点击右上角「完成并刷新」返回看帖"
                    }
                    self.bannerView.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.18)
                }
            }
        }
    }
}

// MARK: - Alamofire RequestInterceptor (Fallback for direct Alamofire calls)

final class WAFRequestInterceptor: RequestInterceptor {
    private let maxRetryCount = 1

    func adapt(_ urlRequest: URLRequest, for session: Session, completion: @escaping (Result<URLRequest, Error>) -> Void) {
        var adapted = urlRequest
        adapted.setValue(NetworkSessionPolicy.unifiedUserAgent, forHTTPHeaderField: "User-Agent")
        adapted.setValue(NetworkSessionPolicy.defaultAcceptLanguage, forHTTPHeaderField: "Accept-Language")

        let baseMain = AppEnvironment.current.serverAddress.main
        if adapted.value(forHTTPHeaderField: "Referer") == nil {
            adapted.setValue(baseMain + "/", forHTTPHeaderField: "Referer")
        }

        if let url = adapted.url,
           let cookies = AppEnvironment.current.cookieStorage.cookies(for: url),
           !cookies.isEmpty {
            let cookieHeaders = HTTPCookie.requestHeaderFields(with: cookies)
            for (headerField, headerValue) in cookieHeaders {
                adapted.setValue(headerValue, forHTTPHeaderField: headerField)
            }
        }

        completion(.success(adapted))
    }

    func retry(_ request: Request, for session: Session, dueTo error: Error, completion: @escaping (RetryResult) -> Void) {
        guard request.retryCount < maxRetryCount else {
            completion(.doNotRetry)
            return
        }

        let data = (request as? DataRequest)?.data
        let httpResponse = request.response
        let requestURL = request.request?.url

        if WAFDetector.isWAFChallenge(requestURL: requestURL, response: httpResponse, data: data) {
            S1LogWarn("[WAF] Intercepted WAF challenge for \(requestURL?.absoluteString ?? "unknown") (status: \(httpResponse?.statusCode ?? 0))")
            WAFChallengeCoordinator.shared.handleWAFChallenge(targetURL: requestURL, alreadyLoadedInSharedWebView: false) { passed in
                if passed {
                    completion(.retryWithDelay(0.2))
                } else {
                    completion(.doNotRetryWithError(DiscuzError.wafChallengeCancelled))
                }
            }
            return
        }

        completion(.doNotRetry)
    }
}
