//
//  DiscuzClient+NewTopic.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/6/10.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation
import Alamofire

public extension DiscuzClient {

    @discardableResult
    func newTopic(
        forumID: Int,
        typeID: Int,
        formhash: String,
        subject: String,
        message: String,
        saveAsDraft: Bool,
        noticeUser: Bool,
        completion: @escaping (Result<String, Error>) -> Void
    ) -> CancellableRequest {

        let urlParameters: Parameters = [
            "mod": "post",
            "action": "newthread",
            "fid": forumID,
            "extra": "",
            "topicsubmit": "yes",
            "inajax": 1,
        ]

        let urlString = generateURLString(baseURL() + "/forum.php", parameters: urlParameters)

        var bodyParameters: [String: String] = [
            "posttime": "\(Int(Date().timeIntervalSince1970))",
            "formhash": formhash,
            "usesig": "1",
            "typeid": "\(typeID)",
            "subject": subject,
            "message": message,
            "save": saveAsDraft ? "1" : ""
        ]

        if noticeUser {
            bodyParameters["allownoticeauthor"] = "1"
        }

        for aid in DiscuzClient.extractAttachedImageIDs(from: message) {
            bodyParameters["attachnew[\(aid)][description]"] = ""
            bodyParameters["attachnew[\(aid)][readperm]"] = ""
        }

        return WebKitBridgeTransport.shared.fetchText(
            urlString: urlString,
            method: "POST",
            formParameters: bodyParameters
        ) { result in
            switch result {
            case let .success(response):
                let body = response.bodyText
                if body.contains("succeedhandle_") || body.contains("post_newthread_succeed") {
                    completion(.success(body))
                    return
                }
                if let errMsg = DiscuzClient.extractDiscuzAjaxError(from: body) {
                    S1LogWarn("[NewTopic] Server rejected new thread fid=\(forumID): \(errMsg)")
                    completion(.failure(DiscuzError.serverError(message: errMsg)))
                    return
                }
                completion(.success(body))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }
}
