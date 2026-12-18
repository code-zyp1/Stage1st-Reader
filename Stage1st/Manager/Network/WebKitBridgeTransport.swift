//
//  WebKitBridgeTransport.swift
//  Stage1st
//
//  Same-origin WKWebView fetch transport sharing the exact WKProcessPool, WKWebsiteDataStore,
//  native TLS fingerprint, and User-Agent with the in-app WAF verification browser.
//

import UIKit
import WebKit
import Alamofire

public protocol CancellableRequest: AnyObject {
    func cancelRequest()
}

extension Alamofire.Request: CancellableRequest {
    public func cancelRequest() {
        _ = self.cancel()
    }
}

public final class WebKitBridgeTask: CancellableRequest {
    fileprivate var isCancelled = false

    public func cancelRequest() {
        isCancelled = true
    }
}

public struct WebKitHTTPResponse {
    public let url: URL?
    public let statusCode: Int
    public let contentType: String
    public let tengineError: String
    public let bodyText: String
    public let binaryData: Data?

    public var data: Data {
        return binaryData ?? Data(bodyText.utf8)
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) {
        self.target = target
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

final class WebKitBridgeTransport: NSObject {
    static let shared = WebKitBridgeTransport()

    private let bridgeHandlerName = "s1Bridge"
    private let postVerifyBackoffDelays: [TimeInterval] = [0.8, 1.5, 3.0]
    private let serverErrorRetryDelays: [TimeInterval] = [0.5, 1.2]
    private let hiddenContainerView: UIView
    private(set) var sharedWebView: WKWebView

    private var isBorrowedForUI = false
    private var isOriginReady = false
    private var isBootstrappingOrigin = false
    private var currentOriginBase: String?

    private var waitingForOriginCompletions: [(Result<Void, Error>) -> Void] = []
    private var pendingFetchCallbacks: [String: (Result<WebKitHTTPResponse, Error>) -> Void] = [:]
    private var bootstrapCheckWorkItem: DispatchWorkItem?

    private override init() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        container.alpha = 0.01
        container.isUserInteractionEnabled = false
        container.clipsToBounds = true
        self.hiddenContainerView = container

        let userContentController = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController = userContentController
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        self.sharedWebView = webView

        super.init()

        userContentController.add(WeakScriptMessageHandler(target: self), name: bridgeHandlerName)
        sharedWebView.navigationDelegate = self
        attachWebViewToHiddenContainer()
    }

    // MARK: - Window Attachment & UI Borrow / Return

    private func ensureHiddenContainerInWindow() {
        guard hiddenContainerView.superview == nil else { return }
        if let window = Self.activeKeyWindow() {
            window.insertSubview(hiddenContainerView, at: 0)
        }
    }

    private func attachWebViewToHiddenContainer() {
        ensureHiddenContainerInWindow()
        sharedWebView.removeFromSuperview()
        sharedWebView.navigationDelegate = self
        sharedWebView.uiDelegate = nil
        sharedWebView.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        hiddenContainerView.addSubview(sharedWebView)
    }

    func borrowWebViewForUI() -> WKWebView {
        isBorrowedForUI = true
        isBootstrappingOrigin = false
        bootstrapCheckWorkItem?.cancel()
        failAllPendingFetches(with: DiscuzError.wafChallengeRequired)
        sharedWebView.removeFromSuperview()
        return sharedWebView
    }

    func returnWebViewFromUI(passed: Bool) {
        isBorrowedForUI = false
        attachWebViewToHiddenContainer()

        if passed {
            let expectedBase = AppEnvironment.current.serverAddress.main
            if let currentHost = sharedWebView.url?.host?.lowercased(),
               let expectedHost = URL(string: expectedBase)?.host?.lowercased(),
               NetworkSessionPolicy.rootDomain(from: currentHost) == NetworkSessionPolicy.rootDomain(from: expectedHost) {
                isOriginReady = true
                currentOriginBase = expectedBase
                // Wait briefly so newly issued ESA edge cookies settle before replaying queued fetches.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    self?.drainOriginWaiters(with: .success(()))
                }
            } else {
                isOriginReady = false
                currentOriginBase = nil
                if !waitingForOriginCompletions.isEmpty {
                    isBootstrappingOrigin = true
                    ensureHiddenContainerInWindow()
                    sharedWebView.load(URLRequest(url: NetworkSessionPolicy.wafVerifyURL()))
                }
            }
        } else {
            drainOriginWaiters(with: .failure(DiscuzError.wafChallengeCancelled))
        }
    }

    private func failAllPendingFetches(with error: Error) {
        let callbacks = pendingFetchCallbacks
        pendingFetchCallbacks.removeAll()
        for (_, cb) in callbacks {
            cb(.failure(error))
        }
    }

    func invalidateOrigin() {
        DispatchQueue.main.async { [weak self] in
            self?.isOriginReady = false
            self?.currentOriginBase = nil
        }
    }

    // MARK: - Public Request API

    @discardableResult
    func fetchText(
        urlString: String,
        method: String = "GET",
        formParameters: [String: String]? = nil,
        formPairs: [(String, String)]? = nil,
        completion: @escaping (Result<WebKitHTTPResponse, Error>) -> Void
    ) -> WebKitBridgeTask {
        let task = WebKitBridgeTask()
        DispatchQueue.main.async { [weak self] in
            self?.executeFetch(
                task: task,
                urlString: urlString,
                method: method,
                formParameters: formParameters,
                formPairs: formPairs,
                multipartPayload: nil,
                responseMode: "text",
                didPromptWAF: false,
                backoffRound: 0,
                serverErrorRound: 0,
                completion: completion
            )
        }
        return task
    }

    @discardableResult
    func fetchBinary(
        urlString: String,
        completion: @escaping (Result<WebKitHTTPResponse, Error>) -> Void
    ) -> WebKitBridgeTask {
        let task = WebKitBridgeTask()
        DispatchQueue.main.async { [weak self] in
            self?.executeFetch(
                task: task,
                urlString: urlString,
                method: "GET",
                formParameters: nil,
                formPairs: nil,
                multipartPayload: nil,
                responseMode: "binary",
                didPromptWAF: false,
                backoffRound: 0,
                serverErrorRound: 0,
                completion: completion
            )
        }
        return task
    }

    @discardableResult
    func uploadMultipart(
        urlString: String,
        fields: [String: String],
        fileFieldName: String,
        fileName: String,
        mimeType: String,
        fileData: Data,
        completion: @escaping (Result<WebKitHTTPResponse, Error>) -> Void
    ) -> WebKitBridgeTask {
        let task = WebKitBridgeTask()
        let payload: [String: Any] = [
            "fields": fields,
            "fileFieldName": fileFieldName,
            "fileName": fileName,
            "mimeType": mimeType,
            "fileBase64": fileData.base64EncodedString(),
        ]
        DispatchQueue.main.async { [weak self] in
            self?.executeFetch(
                task: task,
                urlString: urlString,
                method: "POST",
                formParameters: nil,
                formPairs: nil,
                multipartPayload: payload,
                responseMode: "text",
                didPromptWAF: false,
                backoffRound: 0,
                serverErrorRound: 0,
                completion: completion
            )
        }
        return task
    }

    // MARK: - Internal Execution & Origin Bootstrap

    private func executeFetch(
        task: WebKitBridgeTask,
        urlString: String,
        method: String,
        formParameters: [String: String]?,
        formPairs: [(String, String)]?,
        multipartPayload: [String: Any]?,
        responseMode: String,
        didPromptWAF: Bool,
        backoffRound: Int,
        serverErrorRound: Int,
        completion: @escaping (Result<WebKitHTTPResponse, Error>) -> Void
    ) {
        if task.isCancelled {
            completion(.failure(URLError(.cancelled)))
            return
        }

        ensureOriginReady { [weak self] originResult in
            guard let self = self else { return }
            if task.isCancelled {
                completion(.failure(URLError(.cancelled)))
                return
            }

            switch originResult {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                self.dispatchJSTransport(
                    task: task,
                    urlString: urlString,
                    method: method,
                    formParameters: formParameters,
                    formPairs: formPairs,
                    multipartPayload: multipartPayload,
                    responseMode: responseMode,
                    didPromptWAF: didPromptWAF,
                    backoffRound: backoffRound,
                    serverErrorRound: serverErrorRound,
                    completion: completion
                )
            }
        }
    }

    private func ensureOriginReady(completion: @escaping (Result<Void, Error>) -> Void) {
        let expectedBase = AppEnvironment.current.serverAddress.main

        if isBorrowedForUI {
            waitingForOriginCompletions.append(completion)
            return
        }

        if isOriginReady, currentOriginBase == expectedBase, sharedWebView.url != nil {
            ensureHiddenContainerInWindow()
            completion(.success(()))
            return
        }

        waitingForOriginCompletions.append(completion)

        if isBootstrappingOrigin {
            return
        }

        isBootstrappingOrigin = true
        ensureHiddenContainerInWindow()

        let bootstrapURL = NetworkSessionPolicy.wafVerifyURL()
        S1LogInfo("[WebKitBridge] Bootstrapping lightweight same-origin context at \(bootstrapURL.absoluteString)")
        sharedWebView.load(URLRequest(url: bootstrapURL))
    }

    private func drainOriginWaiters(with result: Result<Void, Error>) {
        let callbacks = waitingForOriginCompletions
        waitingForOriginCompletions.removeAll()
        for callback in callbacks {
            callback(result)
        }
    }

    private static func activeKeyWindow() -> UIWindow? {
        if #available(iOS 13.0, *) {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .filter { !($0 is Toast) }
            return windows.first { $0.isKeyWindow } ?? windows.first
        } else {
            return UIApplication.shared.keyWindow
        }
    }
}

// MARK: - JS Fetch Dispatch & Post-WAF Backoff

private extension WebKitBridgeTransport {
    func dispatchJSTransport(
        task: WebKitBridgeTask,
        urlString: String,
        method: String,
        formParameters: [String: String]?,
        formPairs: [(String, String)]?,
        multipartPayload: [String: Any]?,
        responseMode: String,
        didPromptWAF: Bool,
        backoffRound: Int,
        serverErrorRound: Int,
        completion: @escaping (Result<WebKitHTTPResponse, Error>) -> Void
    ) {
        let requestID = UUID().uuidString

        var payload: [String: Any] = [
            "id": requestID,
            "url": urlString,
            "method": method,
            "responseMode": responseMode,
        ]
        if let formPairs = formPairs {
            payload["formPairs"] = formPairs.map { [$0.0, $0.1] }
        } else if let formParameters = formParameters {
            payload["form"] = formParameters
        }
        if let multipartPayload = multipartPayload {
            payload["multipart"] = multipartPayload
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let jsonLiteral = String(data: jsonData, encoding: .utf8) else {
            completion(.failure(DiscuzError.serverError(message: "无法序列化请求参数")))
            return
        }

        pendingFetchCallbacks[requestID] = { [weak self] result in
            guard let self = self else { return }
            if task.isCancelled {
                completion(.failure(URLError(.cancelled)))
                return
            }

            switch result {
            case let .success(response):
                var headerFields = ["Content-Type": response.contentType]
                if !response.tengineError.isEmpty {
                    headerFields["X-Tengine-Error"] = response.tengineError
                }
                let safeResponseURL = response.url
                    ?? URL(string: urlString)
                    ?? NetworkSessionPolicy.wafVerifyURL()
                let fakeHTTPResponse = HTTPURLResponse(
                    url: safeResponseURL,
                    statusCode: response.statusCode,
                    httpVersion: "HTTP/1.1",
                    headerFields: headerFields
                )
                if WAFDetector.isWAFChallenge(requestURL: safeResponseURL, response: fakeHTTPResponse, data: response.data) {
                    self.handleWAFResponse(
                        task: task,
                        urlString: urlString,
                        method: method,
                        formParameters: formParameters,
                        formPairs: formPairs,
                        multipartPayload: multipartPayload,
                        responseMode: responseMode,
                        response: response,
                        didPromptWAF: didPromptWAF,
                        backoffRound: backoffRound,
                        completion: completion
                    )
                    return
                }
                if response.statusCode >= 500 || response.statusCode == 429 {
                    let summary = WAFDetector.plainTextSummary(from: response.bodyText, maxLength: 240)
                    S1LogWarn("[WebKitBridge] Server HTTP \(response.statusCode) url=\(urlString) retry=\(serverErrorRound) summary=\(summary)")
                    if method.uppercased() == "GET", serverErrorRound < self.serverErrorRetryDelays.count {
                        let delay = self.serverErrorRetryDelays[serverErrorRound]
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                            self?.executeFetch(
                                task: task,
                                urlString: urlString,
                                method: method,
                                formParameters: formParameters,
                                formPairs: formPairs,
                                multipartPayload: multipartPayload,
                                responseMode: responseMode,
                                didPromptWAF: didPromptWAF,
                                backoffRound: backoffRound,
                                serverErrorRound: serverErrorRound + 1,
                                completion: completion
                            )
                        }
                        return
                    }
                    let shortSummary = WAFDetector.plainTextSummary(from: response.bodyText, maxLength: 80)
                    let message = shortSummary.isEmpty
                        ? "服务器返回 HTTP \(response.statusCode)，请稍后重试"
                        : "服务器错误 (\(response.statusCode))：\(shortSummary)"
                    completion(.failure(DiscuzError.serverError(message: message)))
                    return
                }
                S1LogDebug("[WebKitBridge] OK \(response.statusCode) \(urlString) len=\(response.data.count)")
                completion(.success(response))
            case let .failure(error):
                completion(.failure(error))
            }
        }

        let script = buildFetchScript(jsonLiteral: jsonLiteral)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30.0) { [weak self] in
            guard let self = self, let cb = self.pendingFetchCallbacks.removeValue(forKey: requestID) else { return }
            S1LogWarn("[WebKitBridge] Fetch timed out after 30s url=\(urlString)")
            cb(.failure(URLError(.timedOut)))
        }
        sharedWebView.evaluateJavaScript(script) { [weak self] _, error in
            if let error = error, let cb = self?.pendingFetchCallbacks.removeValue(forKey: requestID) {
                cb(.failure(error))
            }
        }
    }

    func handleWAFResponse(
        task: WebKitBridgeTask,
        urlString: String,
        method: String,
        formParameters: [String: String]?,
        formPairs: [(String, String)]?,
        multipartPayload: [String: Any]?,
        responseMode: String,
        response: WebKitHTTPResponse,
        didPromptWAF: Bool,
        backoffRound: Int,
        completion: @escaping (Result<WebKitHTTPResponse, Error>) -> Void
    ) {
        let preview = WAFDetector.plainTextSummary(from: response.bodyText, maxLength: 240)
        S1LogWarn("[WebKitBridge] WAF hit url=\(urlString) status=\(response.statusCode) xTengine=\(response.tengineError) ct=\(response.contentType) prompted=\(didPromptWAF) backoff=\(backoffRound) summary=\(preview)")

        if didPromptWAF || WAFChallengeCoordinator.shared.isWithinPostPassGracePeriod {
            if backoffRound < postVerifyBackoffDelays.count {
                let delay = postVerifyBackoffDelays[backoffRound]
                S1LogInfo("[WebKitBridge] Post-WAF backoff retry #\(backoffRound + 1) after \(delay)s")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.executeFetch(
                        task: task,
                        urlString: urlString,
                        method: method,
                        formParameters: formParameters,
                        formPairs: formPairs,
                        multipartPayload: multipartPayload,
                        responseMode: responseMode,
                        didPromptWAF: true,
                        backoffRound: backoffRound + 1,
                        serverErrorRound: 0,
                        completion: completion
                    )
                }
            } else {
                completion(.failure(DiscuzError.wafChallengeRequired))
            }
            return
        }

        WAFChallengeCoordinator.shared.handleWAFChallenge(targetURL: NetworkSessionPolicy.wafVerifyURL(), alreadyLoadedInSharedWebView: false) { [weak self] passed in
            guard let self = self else { return }
            if passed {
                self.executeFetch(
                    task: task,
                    urlString: urlString,
                    method: method,
                    formParameters: formParameters,
                    formPairs: formPairs,
                    multipartPayload: multipartPayload,
                    responseMode: responseMode,
                    didPromptWAF: true,
                    backoffRound: 0,
                    serverErrorRound: 0,
                    completion: completion
                )
            } else {
                completion(.failure(DiscuzError.wafChallengeCancelled))
            }
        }
    }

    func buildFetchScript(jsonLiteral: String) -> String {
        return """
        (function(req) {
            var post = function(msg) {
                try { window.webkit.messageHandlers.\(bridgeHandlerName).postMessage(msg); } catch (e) {}
            };
            try {
                var opts = { method: req.method || 'GET', credentials: 'include' };
                if (req.multipart) {
                    var fd = new FormData();
                    var fields = req.multipart.fields || {};
                    Object.keys(fields).forEach(function(k) { fd.append(k, fields[k]); });
                    var b64 = req.multipart.fileBase64 || '';
                    var bin = atob(b64);
                    var bytes = new Uint8Array(bin.length);
                    for (var i = 0; i < bin.length; i++) { bytes[i] = bin.charCodeAt(i); }
                    var blob = new Blob([bytes], { type: req.multipart.mimeType || 'image/jpeg' });
                    fd.append(req.multipart.fileFieldName || 'Filedata', blob, req.multipart.fileName || 'upload.jpg');
                    opts.body = fd;
                } else if (req.formPairs) {
                    var pairParams = new URLSearchParams();
                    req.formPairs.forEach(function(pair) {
                        if (pair && pair.length >= 2) { pairParams.append(pair[0], pair[1]); }
                    });
                    opts.headers = { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8' };
                    opts.body = pairParams.toString();
                } else if (req.form) {
                    var params = new URLSearchParams();
                    Object.keys(req.form).forEach(function(k) { params.append(k, req.form[k]); });
                    opts.headers = { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8' };
                    opts.body = params.toString();
                }
                var fetchUrl = req.url;
                try {
                    var parsed = new URL(req.url, location.href);
                    var hostLower = (parsed.hostname || '').toLowerCase();
                    var knownMirrors = ['stage1st.com', 'www.stage1st.com', 'bbs.saraba1st.com', 'saraba1st.com', 'www.saraba1st.com', 'bbs.stage1.cc', 'stage1.cc'];
                    var pParts = hostLower.split('.').slice(-2).join('.');
                    var lParts = (location.hostname || '').toLowerCase().split('.').slice(-2).join('.');
                    if (parsed.origin !== location.origin && (pParts === lParts || knownMirrors.indexOf(hostLower) !== -1)) {
                        fetchUrl = parsed.pathname + parsed.search;
                    }
                } catch (e) {}
                fetch(fetchUrl, opts).then(function(resp) {
                    var ct = resp.headers.get('content-type') || '';
                    var te = resp.headers.get('x-tengine-error') || '';
                    if (req.responseMode === 'binary' && ct.toLowerCase().indexOf('text/html') === -1) {
                        return resp.arrayBuffer().then(function(buf) {
                            var bytes = new Uint8Array(buf);
                            var chunks = [];
                            var step = 0x8000;
                            for (var i = 0; i < bytes.length; i += step) {
                                chunks.push(String.fromCharCode.apply(null, bytes.subarray(i, i + step)));
                            }
                            post({
                                id: req.id,
                                status: resp.status,
                                contentType: ct,
                                tengineError: te,
                                url: resp.url || req.url,
                                bodyBase64: btoa(chunks.join(''))
                            });
                        });
                    }
                    return resp.text().then(function(text) {
                        post({
                            id: req.id,
                            status: resp.status,
                            contentType: ct,
                            tengineError: te,
                            url: resp.url || req.url,
                            body: text
                        });
                    });
                }).catch(function(err) {
                    post({ id: req.id, error: String(err) });
                });
            } catch (e) {
                post({ id: req.id, error: String(e) });
            }
        })(\(jsonLiteral));
        """
    }
}

// MARK: - WKScriptMessageHandler

extension WebKitBridgeTransport: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == bridgeHandlerName,
              let dict = message.body as? [String: Any],
              let requestID = dict["id"] as? String,
              let callback = pendingFetchCallbacks.removeValue(forKey: requestID) else {
            return
        }

        if let errorText = dict["error"] as? String {
            S1LogWarn("[WebKitBridge] JS fetch error: \(errorText)")
            callback(.failure(DiscuzError.serverError(message: "网络请求失败：\(errorText)")))
            return
        }

        let status = dict["status"] as? Int ?? 0
        let contentType = dict["contentType"] as? String ?? ""
        let tengineError = dict["tengineError"] as? String ?? ""
        let responseURLString = dict["url"] as? String
        let body = dict["body"] as? String ?? ""
        let binaryData: Data?
        if let base64 = dict["bodyBase64"] as? String {
            binaryData = Data(base64Encoded: base64)
        } else {
            binaryData = nil
        }

        callback(.success(WebKitHTTPResponse(
            url: responseURLString.flatMap { URL(string: $0) },
            statusCode: status,
            contentType: contentType,
            tengineError: tengineError,
            bodyText: body,
            binaryData: binaryData
        )))
    }
}

// MARK: - WKNavigationDelegate (Bootstrap only)

extension WebKitBridgeTransport: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard isBootstrappingOrigin, !isBorrowedForUI else { return }

        bootstrapCheckWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.evaluateBootstrapPage()
        }
        bootstrapCheckWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: workItem)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleBootstrapFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleBootstrapFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        S1LogWarn("[WebKitBridge] WebContent process terminated; failing in-flight requests and resetting origin")
        bootstrapCheckWorkItem?.cancel()
        isOriginReady = false
        isBootstrappingOrigin = false
        currentOriginBase = nil
        failAllPendingFetches(with: DiscuzError.serverError(message: "网络进程已重置，请重试"))
        drainOriginWaiters(with: .failure(DiscuzError.serverError(message: "网络进程已重置，请重试")))
    }

    private func handleBootstrapFailure(_ error: Error) {
        guard isBootstrappingOrigin, !isBorrowedForUI else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        S1LogWarn("[WebKitBridge] Bootstrap failed: \(error)")
        isBootstrappingOrigin = false
        drainOriginWaiters(with: .failure(error))
    }

    private func evaluateBootstrapPage() {
        guard isBootstrappingOrigin, !isBorrowedForUI else { return }

        let js = """
        (function() {
            var imgs = document.images;
            var imgLoaded = (imgs && imgs.length === 1 && imgs[0].complete && imgs[0].naturalWidth > 0);
            var html = (document.documentElement && document.documentElement.innerHTML) ? document.documentElement.innerHTML.slice(0, 3000) : '';
            return JSON.stringify({ imgLoaded: imgLoaded, html: html });
        })()
        """

        sharedWebView.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self, self.isBootstrappingOrigin, !self.isBorrowedForUI else { return }
            self.isBootstrappingOrigin = false

            let expectedBase = AppEnvironment.current.serverAddress.main
            var imgLoaded = false
            var html = ""

            if let jsonString = result as? String,
               let data = jsonString.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                imgLoaded = (dict["imgLoaded"] as? Bool) ?? false
                html = ((dict["html"] as? String) ?? "").lowercased()
            }

            let isWAFPage = html.contains("_waf_is_mobile")
                || html.contains("window._waf_")
                || html.contains("acw_sc")
                || html.contains("en_tip")
                || html.contains("cn_tip")
                || html.contains("滑动验证")
                || html.contains("人机验证")
                || html.contains("安全验证")

            if imgLoaded && !isWAFPage {
                S1LogInfo("[WebKitBridge] Lightweight origin bootstrap passed immediately")
                self.isOriginReady = true
                self.currentOriginBase = expectedBase
                CookieSyncManager.shared.syncWebKitToSharedStorage()
                self.drainOriginWaiters(with: .success(()))
            } else {
                S1LogInfo("[WebKitBridge] Bootstrap hit WAF challenge; presenting verification sheet")
                let targetURL = self.sharedWebView.url ?? NetworkSessionPolicy.wafVerifyURL()
                // Note: returnWebViewFromUI(passed:) drains waitingForOriginCompletions after cookies settle.
                WAFChallengeCoordinator.shared.handleWAFChallenge(targetURL: targetURL, alreadyLoadedInSharedWebView: true) { _ in }
            }
        }
    }
}
