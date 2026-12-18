//
//  DiscuzClient+Teleport.swift
//  Stage1st
//
//  Created by Zheng Li on 5/24/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import Foundation
import Alamofire

func generateURLString(_ baseURLString: String, parameters: Parameters) -> String {
    guard let url = URL(string: baseURLString)
        ?? URL(string: baseURLString.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else {
        S1LogError("[URL] Invalid baseURLString: \(baseURLString)")
        return baseURLString
    }
    let urlRequest = URLRequest(url: url)
    let encodedURLRequest = try? URLEncoding.queryString.encode(urlRequest, with: parameters)
    return encodedURLRequest?.url?.absoluteString ?? baseURLString
}

// MARK: - Topic List

public extension DiscuzClient {

    struct ParsedTopics {
        let forum: Forum
        let topics: [S1Topic]
        let username: String?
        let formhash: String?
        let noticeCount: NoticeCount?
    }

    @discardableResult
    func topics(
        in forumID: Int,
        page: Int,
        completion: @escaping (Result<ParsedTopics, Error>) -> Void
    ) -> CancellableRequest {
        let parameters: Parameters = [
            "module": "forumdisplay",
            "version": 4,
            "filter": "typeid",
            "tpp": 50,
            "fid": forumID,
            "page": page,
        ]

        let urlString = generateURLString(baseURL() + "/api/mobile/index.php", parameters: parameters)

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                do {
                    let rawTopicList = try JSONDecoder().decode(RawTopicList.self, from: response.data)

                    if let serverErrorMessage = rawTopicList.error, serverErrorMessage != "" {
                        completion(.failure(DiscuzError.serverError(message: serverErrorMessage)))
                        return
                    }

                    if let serverErrorMessage = rawTopicList.message?.description,
                       serverErrorMessage != "",
                       (rawTopicList.variables?.threadList ?? []).isEmpty {
                        completion(.failure(DiscuzError.serverError(message: serverErrorMessage)))
                        return
                    }

                    guard let rawTopics = rawTopicList.variables?.threadList else {
                        completion(.failure(DiscuzError.noThreadListReturned(jsonString: String(response.bodyText.prefix(200)))))
                        return
                    }

                    let forum: Forum
                    if let rawForum = rawTopicList.variables?.forum, let parsedForum = Forum(rawForum: rawForum) {
                        forum = parsedForum
                    } else {
                        forum = Forum(id: forumID, name: "", threadCount: rawTopics.count, postCount: 0, rules: nil)
                    }

                    let topics = rawTopics
                        .map { S1Topic(rawTopic: $0, forumID: forum.id) }
                        .compactMap { $0 }

                    let username = rawTopicList.variables?.memberUsername
                    let formhash = rawTopicList.variables?.formhash
                    let notice = rawTopicList.variables?.notice

                    let parsedTopics = ParsedTopics(
                        forum: forum,
                        topics: topics,
                        username: username,
                        formhash: formhash,
                        noticeCount: notice
                    )

                    completion(.success(parsedTopics))
                } catch {
                    S1LogWarn("[Topics] Decode failed: \(error), body prefix: \(response.bodyText.prefix(240))")
                    completion(.failure(error))
                }
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    struct SessionUserInfo {
        let uid: String?
        let username: String?
        let formhash: String?
    }

    @discardableResult
    func fetchCurrentSessionUser(
        completion: @escaping (Result<SessionUserInfo, Error>) -> Void
    ) -> CancellableRequest {
        let parameters: Parameters = [
            "module": "forumindex",
            "version": 1,
        ]
        let urlString = generateURLString(baseURL() + "/api/mobile/index.php", parameters: parameters)

        struct RawForumIndex: Decodable {
            struct Variables: Decodable {
                let memberUid: String?
                let memberUsername: String?
                let formhash: String?

                private enum CodingKeys: String, CodingKey {
                    case memberUid = "member_uid"
                    case memberUsername = "member_username"
                    case formhash
                }

                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    self.memberUid = container.s1FlexStringOptional(.memberUid)
                    self.memberUsername = container.s1FlexStringOptional(.memberUsername)
                    self.formhash = container.s1FlexStringOptional(.formhash)
                }
            }
            let variables: Variables?
            let message: RawMessage?
            let error: String?

            private enum CodingKeys: String, CodingKey {
                case variables = "Variables"
                case message = "Message"
                case error
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.variables = try? container.decode(Variables.self, forKey: .variables)
                self.message = try? container.decode(RawMessage.self, forKey: .message)
                self.error = container.s1FlexStringOptional(.error)
            }
        }

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                do {
                    let decoded = try JSONDecoder().decode(RawForumIndex.self, from: response.data)
                    if let err = decoded.error, !err.isEmpty {
                        completion(.failure(DiscuzError.serverError(message: err)))
                        return
                    }
                    if let msg = decoded.message?.description, !msg.isEmpty, decoded.variables == nil {
                        completion(.failure(DiscuzError.serverError(message: msg)))
                        return
                    }
                    let info = SessionUserInfo(
                        uid: decoded.variables?.memberUid,
                        username: decoded.variables?.memberUsername,
                        formhash: decoded.variables?.formhash
                    )
                    completion(.success(info))
                } catch {
                    S1LogWarn("[ForumIndex] Decode failed: \(error), body prefix: \(response.bodyText.prefix(240))")
                    completion(.failure(error))
                }
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }
}

// MARK: - Content

public extension DiscuzClient {

    @discardableResult
    func floors(
        in topicID: Int,
        page: Int,
        postPerPage: Int? = nil,
        completion: @escaping (Result<RawFloorList, Error>) -> Void
    ) -> CancellableRequest {
        let ppp = postPerPage ?? AppEnvironment.current.settings.postPerPage.value
        return fetchFloors(in: topicID, page: page, postPerPage: ppp, apiVersion: 4, allowFallbackToV1: true, completion: completion)
    }

    private func fetchFloors(
        in topicID: Int,
        page: Int,
        postPerPage: Int,
        apiVersion: Int,
        allowFallbackToV1: Bool,
        completion: @escaping (Result<RawFloorList, Error>) -> Void
    ) -> CancellableRequest {
        let parameters: Parameters = [
            "module": "viewthread",
            "version": apiVersion,
            "ppp": postPerPage,
            "tid": topicID,
            "page": page,
        ]

        let urlString = generateURLString(baseURL() + "/api/mobile/index.php", parameters: parameters)

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { [weak self] result in
            switch result {
            case let .success(response):
                do {
                    let rawFloorList = try JSONDecoder().decode(RawFloorList.self, from: response.data)
                    if let serverErrorMessage = rawFloorList.error, serverErrorMessage != "" {
                        completion(.failure(DiscuzError.serverError(message: serverErrorMessage)))
                        return
                    }

                    let postCount = rawFloorList.variables?.postList?.count ?? 0
                    if let serverErrorMessage = rawFloorList.message?.description, serverErrorMessage != "", postCount == 0 {
                        completion(.failure(DiscuzError.serverError(message: serverErrorMessage)))
                        return
                    }

                    if postCount == 0, allowFallbackToV1, let self = self {
                        S1LogInfo("[Floors] version=4 returned 0 posts for tid=\(topicID); retrying with version=1")
                        _ = self.fetchFloors(in: topicID, page: page, postPerPage: postPerPage, apiVersion: 1, allowFallbackToV1: false, completion: completion)
                        return
                    }

                    completion(.success(rawFloorList))
                } catch {
                    S1LogWarn("[Floors] Decode failed (v\(apiVersion)): \(error), body prefix: \(response.bodyText.prefix(240))")
                    if allowFallbackToV1, let self = self {
                        _ = self.fetchFloors(in: topicID, page: page, postPerPage: postPerPage, apiVersion: 1, allowFallbackToV1: false, completion: completion)
                        return
                    }
                    completion(.failure(error))
                }
            case let .failure(error):
                if allowFallbackToV1, let self = self,
                   case DiscuzError.serverError(_) = error {
                    S1LogInfo("[Floors] version=4 failed (\(error)) for tid=\(topicID); retrying with version=1")
                    _ = self.fetchFloors(in: topicID, page: page, postPerPage: postPerPage, apiVersion: 1, allowFallbackToV1: false, completion: completion)
                    return
                }
                completion(.failure(error))
            }
        }
    }

    func floors(in topicID: Int, page: Int, postPerPage: Int? = nil) async throws -> RawFloorList {
        return try await withCheckedThrowingContinuation { continuation in
            floors(in: topicID, page: page, postPerPage: postPerPage) { result in continuation.resume(with: result) }
        }
    }
}
