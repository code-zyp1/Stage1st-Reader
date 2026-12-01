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
                "mobile": "no",
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                do {
                    let user = try JSONDecoder().decode(User.self, from: response.data)
                    completion(.success(user))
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
                "version": 2,
                "view": "mypost",
                "page": page,
                "mobile": "no",
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                if let rawNoticeList = try? JSONDecoder().decode(RawNoticeList.self, from: response.data) {
                    completion(.success(NoticeList(from: rawNoticeList)))
                } else {
                    do {
                        let noticeList = try JSONDecoder().decode(NoticeList.self, from: response.data)
                        completion(.success(noticeList))
                    } catch {
                        completion(.failure(error))
                    }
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
        completion: @escaping (AFDataResponse<Data>) -> Void
    ) -> DataRequest {

        let parameters: Parameters = [
            "mod": "space",
            "uid": userID,
            "do": "thread",
            "view": "me",
            "from": "space",
            "type": "thread",
            "page": page,
            "order": "dateline"
        ]

        return validatedRequest(baseURL() + "/home.php", parameters: parameters)
            .responseData(completionHandler: completion)
    }

    @discardableResult
    func replyList(
        for userID: Int,
        page: Int,
        completion: @escaping (AFDataResponse<Data>) -> Void
    ) -> DataRequest {

        let parameters: Parameters = [
            "mod": "space",
            "uid": userID,
            "do": "thread",
            "view": "me",
            "from": "space",
            "type": "reply",
            "page": page,
            "order": "dateline"
        ]

        return validatedRequest(baseURL() + "/home.php", parameters: parameters)
            .responseData(completionHandler: completion)
    }
}
