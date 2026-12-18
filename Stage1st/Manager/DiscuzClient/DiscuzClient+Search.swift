//
//  DiscuzClient+Search.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/1/6.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Alamofire
import Fuzi

public extension DiscuzClient {

    @discardableResult
    func search(
        for keyword: String,
        formhash: String,
        completion: @escaping (Result<([S1Topic], String?), Error>) -> Void
    ) -> CancellableRequest {
        let trimmedHash = formhash.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHash.isEmpty {
            return performSearchPost(keyword: keyword, formhash: trimmedHash, allowFormhashRefresh: true, completion: completion)
        }

        // Fetch a fresh formhash from the desktop search page before posting so Discuz submitcheck succeeds.
        return fetchSearchFormhash { [weak self] hashResult in
            guard let self = self else { return }
            switch hashResult {
            case let .success(freshHash):
                if !freshHash.isEmpty {
                    AppEnvironment.current.dataCenter.formhash.send(freshHash)
                }
                _ = self.performSearchPost(keyword: keyword, formhash: freshHash, allowFormhashRefresh: false, completion: completion)
            case let .failure(error):
                S1LogWarn("[Search] Failed to prefetch search formhash: \(error); attempting search anyway")
                _ = self.performSearchPost(keyword: keyword, formhash: "", allowFormhashRefresh: false, completion: completion)
            }
        }
    }

    @discardableResult
    private func fetchSearchFormhash(completion: @escaping (Result<String, Error>) -> Void) -> CancellableRequest {
        let urlString = baseURL() + "/search.php?mod=forum&mobile=no"
        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                let html = response.bodyText
                if let hash = Self.extractFormhash(from: html) {
                    S1LogInfo("[Search] Prefetched search formhash len=\(hash.count)")
                    completion(.success(hash))
                } else {
                    completion(.success(""))
                }
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    private func performSearchPost(
        keyword: String,
        formhash: String,
        allowFormhashRefresh: Bool,
        completion: @escaping (Result<([S1Topic], String?), Error>) -> Void
    ) -> CancellableRequest {
        var params: [String: String] = [
            "mod": "forum",
            "srchtype": "title",
            "srhfid": "",
            "srhlocality": "forum::index",
            "srchtxt": keyword,
            "searchsubmit": "yes"
        ]
        if !formhash.isEmpty {
            params["formhash"] = formhash
        }

        // Request desktop template explicitly (mobile=no) because WebKitBridgeTransport uses an iPhone Safari UA;
        // parseSearchResponse also handles Mobile Touch HTML as fallback in case a 302 omits mobile=no.
        let urlString = baseURL() + "/search.php?mod=forum&searchsubmit=yes&mobile=no"
        return WebKitBridgeTransport.shared.fetchText(
            urlString: urlString,
            method: "POST",
            formParameters: params
        ) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let response):
                // If Discuz returned an HTML meta/JS redirect containing searchid=, follow it explicitly.
                if let redirectSearchID = Self.extractRedirectSearchID(from: response.bodyText),
                   !Self.hasSearchResultContainer(in: response.bodyText) {
                    S1LogInfo("[Search] Following HTML/JS redirect to searchid=\(redirectSearchID)")
                    _ = self.search(with: redirectSearchID, page: 1, completion: completion)
                    return
                }

                let parsed = Self.parseSearchResponse(response, page: 1)
                if case .failure = parsed,
                   allowFormhashRefresh,
                   let freshHash = Self.extractFormhash(from: response.bodyText),
                   !freshHash.isEmpty,
                   freshHash != formhash {
                    S1LogInfo("[Search] Retrying search with refreshed formhash from response")
                    AppEnvironment.current.dataCenter.formhash.send(freshHash)
                    _ = self.performSearchPost(keyword: keyword, formhash: freshHash, allowFormhashRefresh: false, completion: completion)
                    return
                }
                completion(parsed)
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func search(
        with searchID: String,
        page: Int,
        completion: @escaping (Result<([S1Topic], String?), Error>) -> Void
    ) -> CancellableRequest {

        let urlString = generateURLString(
            baseURL() + "/search.php",
            parameters: [
                "mod": "forum",
                "searchid": searchID,
                "orderby": "lastpost",
                "ascdesc": "desc",
                "page": page,
                "searchsubmit": "yes",
                "mobile": "no"
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case .success(let response):
                completion(Self.parseSearchResponse(response, page: page))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    static func extractFormhash(from html: String) -> String? {
        let patterns = [
            #"<input[^>]*name=["']formhash["'][^>]*value=["']([a-zA-Z0-9]+)["']"#,
            #"<input[^>]*value=["']([a-zA-Z0-9]+)["'][^>]*name=["']formhash["']"#,
            #"formhash=([a-zA-Z0-9]+)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                return String(html[range])
            }
        }
        return nil
    }

    static func extractRedirectSearchID(from html: String) -> String? {
        let patterns = [
            #"<meta[^>]*http-equiv=["']?refresh["']?[^>]*content=["'][^"']*url=([^"'>\s]+)"#,
            #"(?:window\.)?location(?:\.href)?\s*=\s*["']([^"']*searchid=\d+[^"']*)["']"#,
            #"location\.replace\(\s*["']([^"']*searchid=\d+[^"']*)["']\s*\)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                let target = String(html[range]).aibo_stringByUnescapingFromHTML()
                if let sid = Parser.extractQuerys(from: target)["searchid"], !sid.isEmpty {
                    return sid
                }
            }
        }
        return nil
    }

    private static func hasSearchResultContainer(in html: String) -> Bool {
        return html.contains("id=\"threadlist\"")
            || html.contains("id='threadlist'")
            || html.contains("class=\"threadlist\"")
            || html.contains("class='threadlist'")
            || html.contains("class=\"pbw\"")
            || html.contains("class='pbw'")
    }

    static func parseSearchResponse(_ response: WebKitHTTPResponse, page: Int) -> Result<([S1Topic], String?), Error> {
        let html = response.bodyText
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(DiscuzError.searchResultParseFailed)
        }

        guard let document = try? HTMLDocument(string: html) else {
            S1LogWarn("[Search] Fuzi HTMLDocument failed to parse page \(page), prefix: \(html.prefix(200))")
            return .failure(DiscuzError.searchResultParseFailed)
        }

        // 1) Desktop Discuz search results: <div id="threadlist"><ul><li class="pbw" id="tid">
        var listItems = Array(document.xpath("//div[@id='threadlist']//li[contains(@class,'pbw')]"))
        if listItems.isEmpty {
            listItems = Array(document.xpath("//li[contains(@class,'pbw')]"))
        }

        // 2) Mobile Touch Discuz search results: <div class="threadlist"><ul><li><a href="forum.php?mod=viewthread&tid=...">
        if listItems.isEmpty {
            listItems = Array(document.xpath("//div[contains(@class,'threadlist')]//li[.//a[contains(@href,'viewthread') or contains(@href,'thread-')]]"))
        }

        // 3) Generic thread container anchor fallback
        if listItems.isEmpty {
            listItems = Array(document.xpath("//div[@id='threadlist' or contains(@class,'threadlist') or contains(@class,'slst')]//a[contains(@href,'viewthread') or contains(@href,'thread-')]"))
        }

        S1LogInfo("[Search] Page \(page) parsed \(listItems.count) raw items, status=\(response.statusCode), url=\(response.url?.absoluteString ?? "nil")")

        var seenTopicIDs = Set<Int>()
        var topics = [S1Topic]()
        for item in listItems {
            guard let topic = S1Topic(searchElement: item) else { continue }
            let tid = topic.topicID.intValue
            if !seenTopicIDs.contains(tid) {
                seenTopicIDs.insert(tid)
                topics.append(topic)
            }
        }

        if topics.isEmpty {
            let alertXPath = "//div[@id='messagetext']|//div[contains(@class,'alert_error')]|//div[contains(@class,'alert_info')]|//div[contains(@class,'jump_c')]"
            if let alertNode = document.xpath(alertXPath).first {
                let alertText = alertNode.stringValue
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !alertText.isEmpty,
                   !alertText.contains("没有找到匹配结果"),
                   !alertText.contains("没有找到相关内容") {
                    S1LogWarn("[Search] Server returned alert: \(alertText)")
                    return .failure(DiscuzError.serverError(message: alertText))
                }
            }

            let isGenuineZeroResults = html.contains("没有找到匹配结果")
                || html.contains("没有找到相关内容")
                || html.contains("相关内容 0")
                || html.contains("找到 0 个")
                || (document.xpath("//div[@id='threadlist']|//div[contains(@class,'threadlist')]").first != nil && html.contains("没有找到"))

            if !isGenuineZeroResults {
                let pageTitle = document.xpath("//title").first?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let summary = WAFDetector.plainTextSummary(from: html, maxLength: 160)
                S1LogWarn("[Search] Empty topics without zero-result marker! status=\(response.statusCode) url=\(response.url?.absoluteString ?? "nil") title=\(pageTitle) summary=\(summary)")
                if !summary.isEmpty {
                    return .failure(DiscuzError.serverError(message: "搜索未返回结果：\(summary)"))
                }
                return .failure(DiscuzError.searchResultParseFailed)
            }
        }

        var nextSearchID: String?
        let nextAnchor = document.xpath("//div[@class='pg']//a[@class='nxt']").first
            ?? document.xpath("//div[contains(@class,'pg') or contains(@class,'page')]//a[contains(@class,'nxt') or contains(text(),'下一页')]").first
            ?? document.xpath("//a[contains(@href,'searchid=') and (contains(@class,'nxt') or contains(text(),'下一页'))]").first

        if let nextHref = nextAnchor?.attributes["href"] {
            let unescapedHref = nextHref.aibo_stringByUnescapingFromHTML()
            let queries = Parser.extractQuerys(from: unescapedHref)
            if let extractedID = queries["searchid"], !extractedID.isEmpty {
                nextSearchID = extractedID
            } else if let finalURL = response.url?.absoluteString,
                      let fallbackID = Parser.extractQuerys(from: finalURL)["searchid"],
                      !fallbackID.isEmpty {
                nextSearchID = fallbackID
            }
        }

        S1LogInfo("[Search] Page \(page) resolved \(topics.count) topics, nextSearchID=\(nextSearchID ?? "nil")")
        return .success((topics, nextSearchID))
    }
}
