//
//  NetworkSessionPolicy.swift
//  Stage1st
//
//  Unified User-Agent, cookie synchronization between WKWebView and HTTPCookieStorage,
//  and WAF/CAPTCHA HTML challenge detection.
//

import Foundation
import WebKit

enum NetworkSessionPolicy {
    private static let fallbackUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"
    private static let userAgentLock = NSLock()
    private static var _detectedWebKitUserAgent: String?
    private static var probeWebView: WKWebView?

    private static var detectedWebKitUserAgent: String? {
        get {
            userAgentLock.lock()
            defer { userAgentLock.unlock() }
            return _detectedWebKitUserAgent
        }
        set {
            userAgentLock.lock()
            _detectedWebKitUserAgent = newValue
            userAgentLock.unlock()
        }
    }

    /// Returns the real native WKWebView User-Agent of the current device once probed,
    /// ensuring Alamofire, image downloads, and WKWebView share the exact same fingerprint.
    static var unifiedUserAgent: String {
        return detectedWebKitUserAgent ?? fallbackUserAgent
    }

    static let defaultAcceptLanguage = "zh-CN,zh-Hans;q=0.9,en;q=0.8"

    /// Probe the device's genuine WKWebView navigator.userAgent once on startup without modifying WebKit's fingerprint.
    static func warmUpRealUserAgent(completion: (() -> Void)? = nil) {
        DispatchQueue.main.async {
            if detectedWebKitUserAgent != nil {
                completion?()
                return
            }
            let wv = WKWebView(frame: .zero)
            probeWebView = wv
            wv.evaluateJavaScript("navigator.userAgent") { result, _ in
                if let ua = result as? String, !ua.isEmpty {
                    detectedWebKitUserAgent = ua
                    S1LogInfo("[NetworkPolicy] Captured native WKWebView User-Agent: \(ua)")
                }
                probeWebView = nil
                completion?()
            }
        }
    }

    static func makeDefaultSessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        var headers = configuration.httpAdditionalHeaders ?? [:]
        headers["Accept-Language"] = defaultAcceptLanguage
        configuration.httpAdditionalHeaders = headers
        return configuration
    }

    static func isDiscuzAuthCookie(_ cookie: HTTPCookie) -> Bool {
        let name = cookie.name.lowercased()
        let authSuffixes = ["_auth", "_saltkey", "_sid", "_ulastactivity", "_lastcheckfeed", "_checkfollow", "_lip", "_nofavfid"]
        return authSuffixes.contains { name.hasSuffix($0) }
    }

    static func isWAFCookie(_ cookie: HTTPCookie) -> Bool {
        let name = cookie.name.lowercased()
        return name == "acw_tc"
            || name == "cdn_sec_tc"
            || name.hasPrefix("acw_sc")
            || name.hasPrefix("cf_clearance")
            || name.hasPrefix("__cf_bm")
    }

    static func extractClearanceToken(from cookies: [HTTPCookie]) -> String {
        var v2Token = ""
        for cookie in cookies where cookieMatchesCurrentForum(cookie) {
            let name = cookie.name.lowercased()
            if name == "acw_sc__v3", !cookie.value.isEmpty {
                return "v3:\(cookie.value)"
            }
            if name == "acw_sc__v2", !cookie.value.isEmpty {
                v2Token = "v2:\(cookie.value)"
            }
        }
        return v2Token
    }

    static func currentBaseHost() -> String? {
        return URL(string: AppEnvironment.current.serverAddress.main)?.host
    }

    /// Lightweight same-origin static asset URL with cache-busting timestamp for fast, clean ESA WAF checks.
    static func wafVerifyURL() -> URL {
        let baseMain = AppEnvironment.current.serverAddress.main
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        return URL(string: "\(baseMain)/static/image/smiley/face2017/184.png?_=\(ts)")
            ?? URL(string: "https://stage1st.com/2b/static/image/smiley/face2017/184.png?_=\(ts)")!
    }

    static func rootDomain(from host: String) -> String {
        let parts = host.lowercased().split(separator: ".")
        guard parts.count >= 2 else { return host.lowercased() }
        return parts.suffix(2).joined(separator: ".")
    }

    static func cookieMatchesCurrentForum(_ cookie: HTTPCookie, baseURLString: String? = nil) -> Bool {
        let targetBase = baseURLString ?? AppEnvironment.current.serverAddress.main
        guard let host = URL(string: targetBase)?.host?.lowercased() else {
            return false
        }
        let root = rootDomain(from: host)
        let cookieDomain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cookieDomain == host || cookieDomain == root || host.hasSuffix("." + cookieDomain) || cookieDomain.hasSuffix("." + root)
    }

    private static let knownForumMirrorHosts: Set<String> = [
        "stage1st.com",
        "www.stage1st.com",
        "bbs.saraba1st.com",
        "saraba1st.com",
        "www.saraba1st.com",
        "bbs.stage1.cc",
        "stage1.cc",
    ]

    static func isKnownForumMirrorHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        if knownForumMirrorHosts.contains(lower) {
            return true
        }
        if let baseHost = currentBaseHost()?.lowercased() {
            return lower == baseHost || lower == "www.\(baseHost)" || baseHost == "www.\(lower)"
        }
        return false
    }

    /// Returns true if the URL belongs to the current forum host (or known S1 main mirror host)
    /// and therefore shares the same Aliyun ESA WAF clearance and Discuz login cookies.
    static func isSameOriginForumURL(_ url: URL) -> Bool {
        guard let targetHost = url.host?.lowercased(), !targetHost.isEmpty else {
            return false
        }
        return isKnownForumMirrorHost(targetHost)
    }

    /// Rewrites deprecated static.stage1st.com/image/... and static.saraba1st.com/image/... URLs to the active main host,
    /// and normalizes known S1 mirror hosts / http:// forum URLs to the active HTTPS main base URL.
    static func rewriteDeadStaticURL(_ rawURLString: String) -> String {
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let baseMain = AppEnvironment.current.serverAddress.main
        let staticPrefixes = [
            "https://static.stage1st.com/image/",
            "http://static.stage1st.com/image/",
            "//static.stage1st.com/image/",
            "https://static.saraba1st.com/image/",
            "http://static.saraba1st.com/image/",
            "//static.saraba1st.com/image/",
        ]
        for prefix in staticPrefixes where lower.hasPrefix(prefix) {
            return baseMain + "/static/image/" + trimmed.dropFirst(prefix.count)
        }
        return trimmed
    }

    /// Rewrites known S1 mirror hosts (e.g. bbs.saraba1st.com, http://stage1st.com) to the active main host
    /// so same-origin WKWebView fetch never hits mixed-content or cross-origin CORS blocks.
    static func normalizeForumOriginURL(_ rawURLString: String) -> String {
        let staticFixed = rewriteDeadStaticURL(rawURLString)
        guard let url = URL(string: staticFixed),
              let host = url.host?.lowercased(),
              isKnownForumMirrorHost(host),
              let baseURL = URL(string: AppEnvironment.current.serverAddress.main),
              let baseScheme = baseURL.scheme,
              let baseHost = baseURL.host else {
            return staticFixed
        }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return staticFixed
        }
        components.scheme = baseScheme
        components.host = baseHost
        components.port = baseURL.port
        return components.string ?? staticFixed
    }
}

// MARK: - Cookie Synchronization & Persistence

final class CookieSyncManager {
    static let shared = CookieSyncManager()

    private let persistedCookiesKey = "Stage1st.PersistedForumCookies.v1"

    private init() {}

    /// Sync cookies from WKWebsiteDataStore into HTTPCookieStorage.shared and persist them.
    func syncWebKitToSharedStorage(for baseURLString: String? = nil, completion: (() -> Void)? = nil) {
        DispatchQueue.main.async {
            let cookieStore = WKWebsiteDataStore.default().httpCookieStore
            cookieStore.getAllCookies { [weak self] cookies in
                guard let self = self else {
                    completion?()
                    return
                }
                let matched = cookies.filter { NetworkSessionPolicy.cookieMatchesCurrentForum($0, baseURLString: baseURLString) }
                let storage = AppEnvironment.current.cookieStorage
                for cookie in matched {
                    storage.setCookie(cookie)
                }
                self.persistSharedCookies(for: baseURLString)
                S1LogInfo("[CookieSync] Synced \(matched.count) cookies from WKWebView to HTTPCookieStorage")
                DispatchQueue.main.async {
                    completion?()
                }
            }
        }
    }

    /// Sync cookies from HTTPCookieStorage.shared into WKWebsiteDataStore before opening in-app browser.
    func syncSharedStorageToWebKit(for baseURLString: String? = nil, completion: (() -> Void)? = nil) {
        DispatchQueue.main.async {
            let storage = AppEnvironment.current.cookieStorage
            let matched = (storage.cookies ?? []).filter {
                NetworkSessionPolicy.cookieMatchesCurrentForum($0, baseURLString: baseURLString)
            }
            guard !matched.isEmpty else {
                completion?()
                return
            }

            let cookieStore = WKWebsiteDataStore.default().httpCookieStore
            let group = DispatchGroup()
            for cookie in matched {
                group.enter()
                cookieStore.setCookie(cookie) {
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                S1LogDebug("[CookieSync] Synced \(matched.count) cookies from HTTPCookieStorage to WKWebView")
                completion?()
            }
        }
    }

    /// Persist forum cookies to UserDefaults so valid WAF/login cookies survive app restarts.
    func persistSharedCookies(for baseURLString: String? = nil) {
        let storage = AppEnvironment.current.cookieStorage
        let now = Date()
        let matched = (storage.cookies ?? []).filter { cookie in
            guard NetworkSessionPolicy.cookieMatchesCurrentForum(cookie, baseURLString: baseURLString) else {
                return false
            }
            if let expires = cookie.expiresDate, expires < now {
                return false
            }
            return true
        }

        let serialized: [[String: Any]] = matched.compactMap { cookie in
            guard let properties = cookie.properties else { return nil }
            var dict = [String: Any]()
            for (key, value) in properties {
                if value is String || value is NSNumber || value is Date {
                    dict[key.rawValue] = value
                } else if let url = value as? URL {
                    dict[key.rawValue] = url.absoluteString
                }
            }
            return dict
        }

        UserDefaults.standard.set(serialized, forKey: persistedCookiesKey)
    }

    /// Restore persisted cookies at launch if missing in HTTPCookieStorage.
    func restorePersistedCookiesIfNeeded() {
        guard let serialized = UserDefaults.standard.array(forKey: persistedCookiesKey) as? [[String: Any]] else {
            return
        }
        let storage = AppEnvironment.current.cookieStorage
        let now = Date()
        var restoredCount = 0
        for raw in serialized {
            var props = [HTTPCookiePropertyKey: Any]()
            for (key, value) in raw {
                props[HTTPCookiePropertyKey(key)] = value
            }
            if let cookie = HTTPCookie(properties: props) {
                if let expires = cookie.expiresDate, expires < now {
                    continue
                }
                storage.setCookie(cookie)
                restoredCount += 1
            }
        }
        if restoredCount > 0 {
            S1LogInfo("[CookieSync] Restored \(restoredCount) persisted cookies")
        }
    }

    /// Clear only stale WAF challenge cookies while preserving the user's Discuz login session.
    func clearWAFCookiesOnly(for baseURLString: String? = nil, completion: (() -> Void)? = nil) {
        let storage = AppEnvironment.current.cookieStorage
        for cookie in storage.cookies ?? []
            where NetworkSessionPolicy.cookieMatchesCurrentForum(cookie, baseURLString: baseURLString)
                && NetworkSessionPolicy.isWAFCookie(cookie) {
            storage.deleteCookie(cookie)
        }

        DispatchQueue.main.async {
            let cookieStore = WKWebsiteDataStore.default().httpCookieStore
            cookieStore.getAllCookies { cookies in
                let group = DispatchGroup()
                for cookie in cookies
                    where NetworkSessionPolicy.cookieMatchesCurrentForum(cookie, baseURLString: baseURLString)
                        && NetworkSessionPolicy.isWAFCookie(cookie) {
                    group.enter()
                    cookieStore.delete(cookie) {
                        group.leave()
                    }
                }
                group.notify(queue: .main) {
                    self.persistSharedCookies(for: baseURLString)
                    S1LogDebug("[CookieSync] Cleared stale WAF cookies while keeping auth cookies")
                    completion?()
                }
            }
        }
    }

    /// Clear all forum cookies in both HTTPCookieStorage and WKWebsiteDataStore.
    func clearForumCookies(for baseURLString: String? = nil, completion: (() -> Void)? = nil) {
        let storage = AppEnvironment.current.cookieStorage
        for cookie in storage.cookies ?? [] where NetworkSessionPolicy.cookieMatchesCurrentForum(cookie, baseURLString: baseURLString) {
            storage.deleteCookie(cookie)
        }
        UserDefaults.standard.removeObject(forKey: persistedCookiesKey)

        DispatchQueue.main.async {
            let cookieStore = WKWebsiteDataStore.default().httpCookieStore
            cookieStore.getAllCookies { cookies in
                let group = DispatchGroup()
                for cookie in cookies where NetworkSessionPolicy.cookieMatchesCurrentForum(cookie, baseURLString: baseURLString) {
                    group.enter()
                    cookieStore.delete(cookie) {
                        group.leave()
                    }
                }
                group.notify(queue: .main) {
                    S1LogInfo("[CookieSync] Cleared forum cookies")
                    completion?()
                }
            }
        }
    }
}

// MARK: - WAF / CAPTCHA Detection

enum WAFDetector {
    /// Strict technical WAF/CAPTCHA challenge tokens that do not appear in ordinary forum discussions.
    private static let strictWAFMarkers: [String] = [
        "_waf_is_mobile",
        "window._waf_",
        "acw_sc__v",
        "aliyun_waf",
        "denied by http_security_level",
        "cf-browser-verification",
        "__cf_chl",
        "challenge-platform",
    ]

    /// Secondary markers that only signal a WAF challenge when the body is NOT a normal Discuz page.
    private static let softWAFMarkers: [String] = [
        "en_tip",
        "cn_tip",
        "g-recaptcha",
        "h-captcha",
        "turnstile",
        "请完成安全验证",
        "正在检查您的浏览器",
        "人机验证",
        "滑动验证",
    ]

    private static let discuzPageMarkers: [String] = [
        "discuz_uid",
        "name=\"formhash\"",
        "name='formhash'",
        "id=\"threadlist\"",
        "id=\"postlist\"",
        "id=\"messagetext\"",
        "<?xml",
        "succeedhandle_",
        "errorhandle_",
    ]

    static func isWAFChallenge(requestURL: URL?, response: HTTPURLResponse?, data: Data?) -> Bool {
        let statusCode = response?.statusCode ?? 0
        let mimeType = (response?.mimeType ?? "").lowercased()
        let isMobileAPI = requestURL?.path.contains("/api/mobile/") == true

        if let tengineError = response?.value(forHTTPHeaderField: "X-Tengine-Error")?.lowercased(),
           tengineError.contains("http_security_level") {
            return true
        }

        let bodyPreview: String
        if let data = data, !data.isEmpty {
            let prefixData = data.prefix(8192)
            bodyPreview = String(data: prefixData, encoding: .utf8)
                ?? String(data: prefixData, encoding: .ascii)
                ?? ""
        } else {
            bodyPreview = ""
        }

        let trimmed = bodyPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = trimmed.lowercased()

        // Valid HTTP 200 Mobile API JSON is never a WAF challenge even if a thread title/post discusses "人机验证".
        if isMobileAPI && statusCode == 200 && lowercased.hasPrefix("{") {
            return false
        }

        // Strict technical WAF/CAPTCHA markers in body
        for marker in strictWAFMarkers {
            if lowercased.contains(marker) {
                return true
            }
        }

        // Discuz PHP / database error pages (e.g. HTTP 503 "stage1st.com - System Error") without WAF headers/markers
        // are backend server errors, NOT WAF challenges.
        if isDiscuzSystemErrorPage(lowercasedBody: lowercased) {
            return false
        }

        let looksLikeDiscuzPage = discuzPageMarkers.contains { lowercased.contains($0) }
        if !looksLikeDiscuzPage {
            for marker in softWAFMarkers {
                if lowercased.contains(marker.lowercased()) {
                    return true
                }
            }
        }

        // Mobile API endpoints always return JSON; receiving HTML or challenge status indicates WAF interception
        if isMobileAPI {
            if !lowercased.hasPrefix("{") && (mimeType.contains("text/html") || lowercased.hasPrefix("<!doctype") || lowercased.hasPrefix("<html") || lowercased.hasPrefix("<script")) {
                return true
            }
            if [403, 405, 429, 520, 521, 522, 523, 524, 525].contains(statusCode) && !lowercased.hasPrefix("{") {
                return true
            }
        }

        // Non-API endpoints (forum.php / misc.php) with blocking status and HTML challenge
        if [403, 405, 429].contains(statusCode) && !looksLikeDiscuzPage && (mimeType.contains("text/html") || lowercased.hasPrefix("<!doctype") || lowercased.hasPrefix("<html")) {
            return true
        }

        return false
    }

    static func isDiscuzSystemErrorPage(lowercasedBody: String) -> Bool {
        return lowercasedBody.contains("system error")
            || lowercasedBody.contains("discuz! database error")
            || lowercasedBody.contains("discuz! system error")
            || lowercasedBody.contains("php debug")
    }

    static func plainTextSummary(from body: String, maxLength: Int = 240) -> String {
        let prefix = String(body.prefix(4000))
        let flattened = prefix
            .replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(flattened.prefix(maxLength))
    }
}
