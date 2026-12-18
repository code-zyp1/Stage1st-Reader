//
//  DiscuzClient+Profile.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/1/6.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Alamofire

public extension DiscuzClient {

    @discardableResult
    func profile(
        userID: Int,
        completion: @escaping (Result<User, Error>) -> Void
    ) -> CancellableRequest {

        let urlString = generateURLString(
            baseURL() + "/api/mobile/index.php",
            parameters: [
                "module": "profile",
                "version": 1,
                "uid": userID,
            ]
        )

        struct RawProfileResponse: Decodable {
            struct Variables: Decodable {
                struct Space: Decodable {
                    let uid: Int?
                    let username: String?

                    private enum CodingKeys: String, CodingKey {
                        case uid
                        case username
                    }

                    init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.uid = container.s1FlexStringOptional(.uid).flatMap(Int.init)
                        self.username = container.s1FlexStringOptional(.username)
                    }
                }
                let space: Space?
                let memberUid: Int?
                let memberUsername: String?

                private enum CodingKeys: String, CodingKey {
                    case space
                    case memberUid = "member_uid"
                    case memberUsername = "member_username"
                }

                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    self.space = try? container.decode(Space.self, forKey: .space)
                    self.memberUid = container.s1FlexStringOptional(.memberUid).flatMap(Int.init)
                    self.memberUsername = container.s1FlexStringOptional(.memberUsername)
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
                    let decoded = try JSONDecoder().decode(RawProfileResponse.self, from: response.data)
                    if let err = decoded.error, !err.isEmpty {
                        completion(.failure(DiscuzError.serverError(message: err)))
                        return
                    }
                    if let space = decoded.variables?.space {
                        let resolvedID = space.uid ?? userID
                        let resolvedName = space.username ?? ""
                        completion(.success(User(id: resolvedID, name: resolvedName)))
                        return
                    }
                    if let msg = decoded.message?.description, !msg.isEmpty {
                        completion(.failure(DiscuzError.serverError(message: msg)))
                        return
                    }
                    completion(.failure(DiscuzError.serverError(message: "无法获取用户资料")))
                } catch {
                    completion(.failure(error))
                }
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func notices(
        page: Int,
        completion: @escaping (Result<NoticeList, Error>) -> Void
    ) -> CancellableRequest {

        let urlString = generateURLString(
            baseURL() + "/api/mobile/index.php",
            parameters: [
                "module": "mynotelist",
                "version": 3,
                "view": "mypost",
                "type": "post",
                "page": page,
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                do {
                    let noticeList = try JSONDecoder().decode(NoticeList.self, from: response.data)
                    if let err = noticeList.serverError, !err.isEmpty {
                        S1LogWarn("[Notices] Server error: \(err)")
                        completion(.failure(DiscuzError.serverError(message: err)))
                        return
                    }
                    if let msg = noticeList.serverMessage, !msg.isEmpty, noticeList.list.isEmpty {
                        S1LogWarn("[Notices] Server message: \(msg)")
                        completion(.failure(DiscuzError.serverError(message: msg)))
                        return
                    }
                    if let username = noticeList.memberUsername, !username.isEmpty,
                       AppEnvironment.current.settings.currentUsername.value != username {
                        AppEnvironment.current.settings.currentUsername.value = username
                    }
                    S1LogInfo("[Notices] Decoded \(noticeList.list.count) notices (page=\(page))")
                    if noticeList.list.isEmpty {
                        S1LogDebug("[Notices] Empty list body prefix: \(response.bodyText.prefix(300))")
                    }
                    completion(.success(noticeList))
                } catch {
                    S1LogWarn("[Notices] Decode failed: \(error), body prefix: \(response.bodyText.prefix(300))")
                    completion(.failure(error))
                }
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func threadList(
        for userID: Int,
        page: Int,
        completion: @escaping (Result<Data, Error>) -> Void
    ) -> CancellableRequest {

        let urlString = generateURLString(
            baseURL() + "/home.php",
            parameters: [
                "mod": "space",
                "uid": userID,
                "do": "thread",
                "view": "me",
                "from": "space",
                "type": "thread",
                "page": page,
                "order": "dateline"
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            completion(result.map { $0.data })
        }
    }

    @discardableResult
    func replyList(
        for userID: Int,
        page: Int,
        completion: @escaping (Result<Data, Error>) -> Void
    ) -> CancellableRequest {

        let urlString = generateURLString(
            baseURL() + "/home.php",
            parameters: [
                "mod": "space",
                "uid": userID,
                "do": "thread",
                "view": "me",
                "from": "space",
                "type": "reply",
                "page": page,
                "order": "dateline"
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            completion(result.map { $0.data })
        }
    }
}
