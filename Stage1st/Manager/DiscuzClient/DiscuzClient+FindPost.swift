//
//  DiscuzClient+FindPost.swift
//  Stage1st
//
//  Created by Zheng Li on 2022/10/5.
//  Copyright © 2022 Renaissance. All rights reserved.
//

import Foundation

public extension DiscuzClient {

    @discardableResult
    func findPost(
        with referenceURLString: String,
        completion: @escaping (Result<S1Topic, Error>) -> Void
    ) -> CancellableRequest {
        var cleanedReference = referenceURLString
        while cleanedReference.contains("&amp;") {
            cleanedReference = cleanedReference.replacingOccurrences(of: "&amp;", with: "&")
        }

        let rawNormalizedURLString: String
        if cleanedReference.lowercased().hasPrefix("http://") || cleanedReference.lowercased().hasPrefix("https://") {
            rawNormalizedURLString = NetworkSessionPolicy.normalizeForumOriginURL(cleanedReference)
        } else if cleanedReference.hasPrefix("/") {
            if let base = URL(string: baseURL()), let scheme = base.scheme, let host = base.host {
                rawNormalizedURLString = "\(scheme)://\(host)\(cleanedReference)"
            } else {
                rawNormalizedURLString = baseURL() + cleanedReference
            }
        } else {
            rawNormalizedURLString = baseURL() + "/" + cleanedReference
        }

        // Force desktop mode (mobile=no) so Discuz computes findpost page numbers at desktop ppp=30
        // rather than mobile touch ppp=10/15/20 (WebKitBridgeTransport sends an iPhone Safari UA).
        let normalizedURLString: String
        if rawNormalizedURLString.lowercased().contains("mobile=") {
            normalizedURLString = rawNormalizedURLString
        } else {
            let parts = rawNormalizedURLString.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let basePart = String(parts[0])
            let separator = basePart.contains("?") ? "&" : "?"
            if parts.count == 2 {
                normalizedURLString = "\(basePart)\(separator)mobile=no#\(parts[1])"
            } else {
                normalizedURLString = "\(basePart)\(separator)mobile=no"
            }
        }

        let originalQueries = Parser.extractQuerys(from: normalizedURLString)
        let originalPID = originalQueries["pid"]
        let originalTIDString = originalQueries["ptid"] ?? originalQueries["tid"]

        return WebKitBridgeTransport.shared.fetchText(urlString: normalizedURLString) { result in
            switch result {
            case let .success(response):
                let finalURLString = response.url?.absoluteString ?? normalizedURLString
                S1LogDebug("[FindPost] Resolved \(normalizedURLString) -> \(finalURLString)")

                if let topic = Parser.extractTopic(from: finalURLString) {
                    if topic.locateFloorIDTag == nil, let pid = originalPID, !pid.isEmpty {
                        topic.locateFloorIDTag = "pid\(pid)"
                    }
                    if topic.lastViewedPage == nil {
                        topic.lastViewedPage = 1
                    }
                    completion(.success(topic))
                    return
                }

                // Fallback: prefer <link rel="canonical"> before bare thread-TID-PAGE-1.html (which can match breadcrumbs).
                let canonicalTagPattern = #"rel=["']canonical["'][^>]*href=["'][^"']*(thread-[0-9]+-[0-9]+-[0-9]+\.html)"#
                if let matched = S1Global.regexExtract(
                    from: response.bodyText,
                    withPattern: canonicalTagPattern,
                    andColums: [1]
                )?.first, let topic = Parser.extractTopic(from: matched) {
                    if topic.locateFloorIDTag == nil, let pid = originalPID, !pid.isEmpty {
                        topic.locateFloorIDTag = "pid\(pid)"
                    }
                    completion(.success(topic))
                    return
                }

                if let tidStr = originalTIDString, !tidStr.isEmpty {
                    let scopedPattern = #"thread-\#(tidStr)-([0-9]+)-[0-9]+\.html"#
                    if let matched = S1Global.regexExtract(
                        from: response.bodyText,
                        withPattern: scopedPattern,
                        andColums: [0]
                    )?.first, let topic = Parser.extractTopic(from: matched) {
                        if topic.locateFloorIDTag == nil, let pid = originalPID, !pid.isEmpty {
                            topic.locateFloorIDTag = "pid\(pid)"
                        }
                        completion(.success(topic))
                        return
                    }
                }

                if let tidStr = originalTIDString, let tid = Int(tidStr) {
                    let fallbackTopic = S1Topic(topicID: NSNumber(value: tid))
                    fallbackTopic.lastViewedPage = 1
                    if let pid = originalPID, !pid.isEmpty {
                        fallbackTopic.locateFloorIDTag = "pid\(pid)"
                    }
                    S1LogWarn("[FindPost] Redirect URL did not carry page; falling back to tid=\(tid)")
                    completion(.success(fallbackTopic))
                    return
                }

                completion(.failure(DiscuzError.serverError(message: "无法解析目标帖子链接（\(finalURLString.prefix(80))）")))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    func findPost(urlString: String) async throws -> S1Topic {
        return try await withCheckedThrowingContinuation { continuation in
            findPost(with: urlString) { result in continuation.resume(with: result) }
        }
    }

    @discardableResult
    func findPost(
        withPath referencePath: String,
        completion: @escaping (Result<S1Topic, Error>) -> Void
    ) -> CancellableRequest {
        return findPost(with: referencePath, completion: completion)
    }
}
