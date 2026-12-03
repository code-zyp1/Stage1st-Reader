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
        let normalizedURLString: String
        if referenceURLString.hasPrefix("http://") || referenceURLString.hasPrefix("https://") {
            normalizedURLString = referenceURLString
        } else {
            let trimmed = referenceURLString.hasPrefix("/") ? String(referenceURLString.dropFirst()) : referenceURLString
            normalizedURLString = baseURL() + "/" + trimmed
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

                // Fallback: extract canonical thread URL from redirected HTML if present.
                if let canonicalURL = S1Global.regexExtract(
                    from: response.bodyText,
                    withPattern: #"thread-([0-9]+)-([0-9]+)-[0-9]+\.html"#,
                    andColums: [0]
                )?.first, let topic = Parser.extractTopic(from: canonicalURL) {
                    if topic.locateFloorIDTag == nil, let pid = originalPID, !pid.isEmpty {
                        topic.locateFloorIDTag = "pid\(pid)"
                    }
                    completion(.success(topic))
                    return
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
