//
//  ServerAddress.swift
//  Stage1st
//
//  Created by Zheng Li on 06/04/2017.
//  Copyright © 2017 Renaissance. All rights reserved.
//

import CocoaLumberjack

class ServerAddress: NSObject, NSCoding {
    struct Constants {
        static let mainURLKey = "main"
        static let usedURLsKey = "used"
        static let apiURLKey = "api"
        static let pageURLKey = "page"
        static let lastUpdateDateKey = "date"
    }

    /// HTTP share / original page should use this domain.
    let main: String

    /// HTTP page requests should use this domain.
    let page: String

    /// Discuz! API requests should sent to this domain.
    let api: String

    /// Used to recognize topic URLs of current forum.
    let used: [String]

    /// Used to find out latest server address data.
    let lastUpdateDate: Date

    static let presets: [String] = [
        "https://stage1st.com/2b",
        "https://bbs.saraba1st.com/2b",
    ]

    static func normalizedBaseURL(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed), url.host != nil else {
            return nil
        }
        return trimmed
    }

    static func custom(baseURL: String) -> ServerAddress {
        let normalized = normalizedBaseURL(baseURL) ?? `default`.main
        var knownUsed = `default`.used
        for candidate in [`default`.main, "https://stage1st.com/2b", "https://bbs.saraba1st.com/2b"] where !knownUsed.contains(candidate) {
            knownUsed.append(candidate)
        }
        return ServerAddress(
            main: normalized,
            page: normalized,
            api: normalized,
            used: knownUsed,
            lastUpdateDate: Date()
        )
    }

    static let `default` = ServerAddress(
        main: "https://stage1st.com/2b",
        page: "https://stage1st.com/2b",
        api: "https://stage1st.com/2b",
        used: [
            "http://bbs.saraba1st.com",
            "http://www.stage1st.com",
            "http://bbs.stage1.cc",
            "http://119.23.22.79",
            "https://bbs.saraba1st.com",
            "https://bbs.saraba1st.com/2b",
            "https://stage1st.com/2b",
        ],
        lastUpdateDate: DateComponents(
            calendar: Calendar.current,
            year: 2025,
            month: 4,
            day: 16,
            hour: 12,
            minute: 0,
            second: 0,
            nanosecond: 0
        ).date ?? Date.distantPast
    )

    init(main: String, page: String, api: String, used: [String], lastUpdateDate: Date) {
        self.main = main
        self.page = page
        self.api = api
        self.used = used
        self.lastUpdateDate = lastUpdateDate
    }

    init?(record: CKRecord) {
        guard let rawMainURL = record["mainURL"] as? String,
              let mainURL = ServerAddress.normalizedBaseURL(rawMainURL) else {
            S1LogError("No valid mainURL in \(record)")
            return nil
        }

        self.main = mainURL
        self.page = (record["pageURL"] as? String).flatMap { ServerAddress.normalizedBaseURL($0) } ?? mainURL
        self.api = (record["apiURL"] as? String).flatMap { ServerAddress.normalizedBaseURL($0) } ?? mainURL
        self.used = record["usedURLs"] as? [String] ?? [String]()
        self.lastUpdateDate = record.modificationDate ?? Date.distantPast
    }

    required init?(coder aDecoder: NSCoder) {
        guard
            let rawMainURL = aDecoder.decodeObject(forKey: Constants.mainURLKey) as? String,
            let mainURL = ServerAddress.normalizedBaseURL(rawMainURL),
            let rawPageURL = aDecoder.decodeObject(forKey: Constants.pageURLKey) as? String,
            let rawApiURL = aDecoder.decodeObject(forKey: Constants.apiURLKey) as? String,
            let usedURLs = aDecoder.decodeObject(forKey: Constants.usedURLsKey) as? [String],
            let lastUpdateDate = aDecoder.decodeObject(forKey: Constants.lastUpdateDateKey) as? Date
        else {
            return nil
        }

        main = mainURL
        page = ServerAddress.normalizedBaseURL(rawPageURL) ?? mainURL
        api = ServerAddress.normalizedBaseURL(rawApiURL) ?? mainURL
        used = usedURLs
        self.lastUpdateDate = lastUpdateDate
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(main, forKey: Constants.mainURLKey)
        aCoder.encode(page, forKey: Constants.pageURLKey)
        aCoder.encode(api, forKey: Constants.apiURLKey)
        aCoder.encode(used, forKey: Constants.usedURLsKey)
        aCoder.encode(lastUpdateDate, forKey: Constants.lastUpdateDateKey)
    }

    override var description: String {
        return super.description + """

        main: \(main)
        page: \(page)
        api: \(api)
        used: \(used)
        lastUpdateDate: \(lastUpdateDate)
        """
    }
}

extension ServerAddress {
    func hasSameDomain(with url: URL) -> Bool {
        for baseURL in [main, page, api] + used {
            if url.absoluteString.hasPrefix(baseURL) {
                return true
            }
        }

        guard let targetHost = url.host?.lowercased(), !targetHost.isEmpty else {
            return false
        }
        let targetRoot = NetworkSessionPolicy.rootDomain(from: targetHost)
        let knownRoots: Set<String> = ["stage1st.com", "saraba1st.com", "stage1.cc"]
        if knownRoots.contains(targetRoot) {
            return true
        }
        for baseURL in [main, page, api] + used {
            if let baseHost = URL(string: baseURL)?.host?.lowercased(), !baseHost.isEmpty {
                if baseHost == targetHost || NetworkSessionPolicy.rootDomain(from: baseHost) == targetRoot {
                    return true
                }
            }
        }
        return false
    }

    /// Resolves both full S1 URLs (any http/https/www/mirror host variant) and relative Discuz links
    /// that WKWebView resolved against a local `file://` template baseURL (e.g. `file:///.../forum.php?...`),
    /// and unescapes double-encoded `&amp;` query separators emitted by Discuz mobile API v4.
    func resolveForumURL(from url: URL) -> URL? {
        func cleanAmpersands(_ raw: String) -> String {
            var s = raw
            while s.contains("&amp;") {
                s = s.replacingOccurrences(of: "&amp;", with: "&")
            }
            return s
        }

        if url.isFileURL {
            if FileManager.default.fileExists(atPath: url.path) {
                return nil
            }
            let fileName = url.lastPathComponent
            let isDiscuzRelativeLink = fileName == "forum.php"
                || fileName == "redirect.php"
                || fileName == "home.php"
                || fileName == "misc.php"
                || (fileName.hasPrefix("thread-") && fileName.hasSuffix(".html"))
            guard isDiscuzRelativeLink else {
                return nil
            }
            var reconstructed = main + "/" + fileName
            if let query = url.query, !query.isEmpty {
                reconstructed += "?" + query
            }
            if let fragment = url.fragment, !fragment.isEmpty {
                reconstructed += "#" + fragment
            }
            return URL(string: cleanAmpersands(reconstructed))
        }

        guard hasSameDomain(with: url) else {
            return nil
        }
        let cleaned = cleanAmpersands(url.absoluteString)
        let normalized = NetworkSessionPolicy.normalizeForumOriginURL(cleaned)
        return URL(string: normalized) ?? URL(string: cleaned) ?? url
    }

    func isPrefered(to serverAddress: ServerAddress) -> Bool {
        return lastUpdateDate.s1_isLaterThan(date: serverAddress.lastUpdateDate)
    }
}
