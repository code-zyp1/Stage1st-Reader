//
//  WAFChallengeCoordinator.swift
//  Stage1st
//
//  Handles on-demand user verification for dynamic WAF / CAPTCHA challenges and web login,
//  deduplicating concurrent triggers and automatically syncing cookies + replaying requests.
//

import UIKit
import WebKit
import SnapKit
import Alamofire

enum InAppWebAuthMode {
    case wafVerification(targetURL: URL)
    case webLogin
}

final class WAFChallengeCoordinator {
    static let shared = WAFChallengeCoordinator()

    private var isPresenting = false
    private var pendingCompletions: [(Bool) -> Void] = []
    private var lastCancelledDate: Date?
    private let cancelCooldown: TimeInterval = 4.0

    private init() {}

    /// Triggered automatically by WAFRequestInterceptor when any API call hits a WAF / CAPTCHA page.
    /// Concurrent callers share a single modal sheet and all resume once verification completes.
    func handleWAFChallenge(targetURL: URL?, completion: @escaping (Bool) -> Void) {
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

            self.pendingCompletions.append(completion)

            if self.isPresenting {
                S1LogDebug("[WAF] Already presenting challenge sheet; queued caller (\(self.pendingCompletions.count))")
                return
            }

            let resolvedURL = self.resolveDisplayURL(from: targetURL)
            self.presentSheet(mode: .wafVerification(targetURL: resolvedURL), presenter: nil)
        }
    }

    /// Triggered manually from Settings, Login, or Toolbar for verification or web-based login.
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
        // Mobile JSON API endpoints render raw JSON in WebView after WAF passes, so open the human-readable forum page instead.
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

        CookieSyncManager.shared.syncSharedStorageToWebKit { [weak self, weak hostVC] in
            guard let self = self, let hostVC = hostVC else {
                self?.completeAll(passed: false)
                return
            }

            let challengeVC = WAFChallengeViewController(mode: mode) { [weak self] passed in
                guard let self = self else { return }
                if !passed {
                    self.lastCancelledDate = Date()
                }
                self.completeAll(passed: passed)
            }

            let nav = UINavigationController(rootViewController: challengeVC)
            nav.modalPresentationStyle = .pageSheet
            nav.presentationController?.delegate = challengeVC
            hostVC.present(nav, animated: true, completion: nil)
        }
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
    private let onComplete: (Bool) -> Void
    private var didFinishCallback = false
    private var hasCompletedInitialLoad = false
    private var isAutoClosing = false

    private let bannerView = UIView()
    private let bannerLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let webView: WKWebView
    private let toolBar = UIToolbar(frame: .zero)

    private var backItem: UIBarButtonItem!
    private var forwardItem: UIBarButtonItem!
    private var progressObservation: NSKeyValueObservation?
    private var autoCheckWorkItem: DispatchWorkItem?

    init(mode: InAppWebAuthMode, onComplete: @escaping (Bool) -> Void) {
        self.mode = mode
        self.onComplete = onComplete

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        self.webView = WKWebView(frame: .zero, configuration: config)
        self.webView.customUserAgent = NetworkSessionPolicy.unifiedUserAgent

        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        autoCheckWorkItem?.cancel()
        progressObservation?.invalidate()
        webView.stopLoading()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupNavigationBar()
        setupViews()
        applyTheme()
        loadInitialPage()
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
            bannerLabel.text = "论坛触发反爬验证，请手动完成后自动返回，或点击右上角「完成并刷新」"
        case .webLogin:
            bannerLabel.text = "请在网页完成登录（如遇验证码请手动通过），登录后点击右上角「完成并刷新」"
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
        backItem.isEnabled = false
        forwardItem.isEnabled = false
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

    private func loadInitialPage() {
        let url: URL
        switch mode {
        case let .wafVerification(targetURL):
            url = targetURL
        case .webLogin:
            let base = AppEnvironment.current.serverAddress.main
            url = URL(string: base + "/member.php?mod=logging&action=login&mobile=2")
                ?? URL(string: base + "/forum.php")!
        }

        var request = URLRequest(url: url)
        request.setValue(NetworkSessionPolicy.unifiedUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(NetworkSessionPolicy.defaultAcceptLanguage, forHTTPHeaderField: "Accept-Language")
        webView.load(request)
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
        if webView.canGoBack {
            webView.goBack()
        }
    }

    @objc private func goForward() {
        if webView.canGoForward {
            webView.goForward()
        }
    }

    @objc private func reloadPage() {
        webView.reload()
    }

    @objc private func clearCookiesAndReload() {
        CookieSyncManager.shared.clearForumCookies { [weak self] in
            self?.bannerLabel.text = "已清除当前站点 Cookie，正在重新加载…"
            self?.loadInitialPage()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        // If user swiped down the sheet after solving verification, still sync cookies and treat as passed.
        finish(passed: hasCompletedInitialLoad, syncCookies: true, dismissSelf: false)
    }

    private func finish(passed: Bool, syncCookies: Bool, dismissSelf: Bool) {
        guard !didFinishCallback else { return }
        didFinishCallback = true
        autoCheckWorkItem?.cancel()

        let finalize: () -> Void = { [weak self] in
            guard let self = self else { return }
            if dismissSelf {
                self.dismiss(animated: true) {
                    self.onComplete(passed)
                }
            } else {
                self.onComplete(passed)
            }
        }

        if syncCookies {
            CookieSyncManager.shared.syncWebKitToSharedStorage {
                if case .webLogin = self.mode, passed {
                    self.refreshUsernameAfterWebLogin {
                        finalize()
                    }
                } else {
                    finalize()
                }
            }
        } else {
            finalize()
        }
    }

    /// After web login finishes, perform a quick lightweight API call to sync logged-in username state.
    private func refreshUsernameAfterWebLogin(completion: @escaping () -> Void) {
        let fid = AppEnvironment.current.settings.forumOrderV2.value.first ?? 75
        AppEnvironment.current.apiService.topics(in: fid, page: 1) { result in
            if case let .success(parsed) = result, let username = parsed.username, !username.isEmpty {
                AppEnvironment.current.settings.currentUsername.value = username
                NotificationCenter.default.post(name: DiscuzClient.loginStatusDidChangeNotification, object: nil)
                DispatchQueue.main.async {
                    Toast.shared.post(message: "已登录：\(username)", duration: .second(2.0))
                }
            }
            DispatchQueue.main.async {
                completion()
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
        hasCompletedInitialLoad = true

        if case .wafVerification = mode {
            scheduleAutoPassCheck()
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    private func scheduleAutoPassCheck() {
        autoCheckWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.checkIfWAFPassed()
        }
        autoCheckWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: workItem)
    }

    private func checkIfWAFPassed() {
        guard !didFinishCallback, !isAutoClosing else { return }

        let js = """
        (function() {
            var title = document.title || '';
            var html = (document.documentElement && document.documentElement.innerHTML) ? document.documentElement.innerHTML.slice(0, 4000) : '';
            return JSON.stringify({ title: title, html: html, href: location.href });
        })()
        """

        webView.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self,
                  !self.didFinishCallback,
                  !self.isAutoClosing,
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
                || html.contains("cf-browser-verification")
                || html.contains("turnstile")
                || html.contains("滑动验证")
                || html.contains("人机验证")
                || html.contains("安全验证")
                || title.isEmpty

            let looksLikeForum = title.contains("stage1st")
                || title.contains("saraba1st")
                || title.contains("s1")
                || html.contains("forum.php")
                || html.contains("discuz")
                || html.contains("thread-")

            if !stillBlocked && looksLikeForum {
                self.isAutoClosing = true
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(.success)
                UIView.animate(withDuration: 0.2) {
                    self.bannerLabel.text = "验证已通过，正在同步 Cookie 并返回…"
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    self?.finish(passed: true, syncCookies: true, dismissSelf: true)
                }
            }
        }
    }
}

// MARK: - Alamofire RequestInterceptor

final class WAFRequestInterceptor: RequestInterceptor {
    private let maxRetryCount = 2

    func adapt(_ urlRequest: URLRequest, for session: Session, completion: @escaping (Result<URLRequest, Error>) -> Void) {
        var adapted = urlRequest
        adapted.setValue(NetworkSessionPolicy.unifiedUserAgent, forHTTPHeaderField: "User-Agent")
        adapted.setValue(NetworkSessionPolicy.defaultAcceptLanguage, forHTTPHeaderField: "Accept-Language")

        let baseMain = AppEnvironment.current.serverAddress.main
        if adapted.value(forHTTPHeaderField: "Referer") == nil {
            adapted.setValue(baseMain + "/", forHTTPHeaderField: "Referer")
        }

        // Refresh Cookie header from HTTPCookieStorage.shared so retried requests always carry newly synced WAF cookies.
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
            S1LogWarn("[WAF] Intercepted WAF challenge for \(requestURL?.absoluteString ?? "unknown") (status: \(httpResponse?.statusCode ?? 0), retry: \(request.retryCount))")
            WAFChallengeCoordinator.shared.handleWAFChallenge(targetURL: requestURL) { passed in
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
