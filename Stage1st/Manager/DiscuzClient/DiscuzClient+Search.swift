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

        let urlString = baseURL() + "/search.php?mod=forum&searchsubmit=yes"
        return WebKitBridgeTransport.shared.fetchText(
            urlString: urlString,
            method: "POST",
            formParameters: params
        ) { result in
            switch result {
            case .success(let response):
                completion(Self.parseSearchResponse(response, page: 1))
            case .failure(let error):
                completion(.failure(DiscuzError.serverError(message: error.localizedDescription)))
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
                "searchsubmit": "yes"
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case .success(let response):
                completion(Self.parseSearchResponse(response, page: page))
            case .failure(let error):
                completion(.failure(DiscuzError.serverError(message: error.localizedDescription)))
            }
        }
    }

    private static func parseSearchResponse(_ response: WebKitHTTPResponse, page: Int) -> Result<([S1Topic], String?), Error> {
        let html = response.bodyText
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(DiscuzError.searchResultParseFailed)
        }

        guard let document = try? HTMLDocument(string: html) else {
            S1LogWarn("[Search] Fuzi HTMLDocument failed to parse page \(page), prefix: \(html.prefix(200))")
            return .failure(DiscuzError.searchResultParseFailed)
        }

        let listItems = Array(document.xpath("//div[@id='threadlist']//li[contains(@class,'pbw')]"))
        S1LogInfo("[Search] Page \(page) parsed \(listItems.count) raw items, url=\(response.url?.absoluteString ?? "nil")")
        let topics = listItems.compactMap { S1Topic(searchElement: $0) }

        if topics.isEmpty {
            if let alertNode = document.xpath("//div[@id='messagetext']|//div[contains(@class,'alert_error')]|//div[contains(@class,'alert_info')]").first {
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
            if document.xpath("//div[@id='threadlist']").first == nil &&
                !html.contains("没有找到") &&
                !html.contains("相关内容 0") &&
                !html.contains("searchid") {
                let summary = WAFDetector.plainTextSummary(from: html, maxLength: 140)
                S1LogWarn("[Search] Unexpected HTML without threadlist: \(summary)")
                if !summary.isEmpty {
                    return .failure(DiscuzError.serverError(message: summary))
                }
                return .failure(DiscuzError.searchResultParseFailed)
            }
        }

        var nextSearchID: String?
        if let nextHref = document.xpath("//div[@class='pg']//a[@class='nxt']").first?.attributes["href"] {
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
