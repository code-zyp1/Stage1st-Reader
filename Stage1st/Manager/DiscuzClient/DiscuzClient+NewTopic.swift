//
//  DiscuzClient+NewTopic.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/6/10.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation
import Alamofire
import Fuzi

public struct ForumThreadType: Equatable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

public struct NewTopicContext {
    public let forumID: Int
    public let formhash: String
    public let threadTypes: [ForumThreadType]
    public let requiresTypeID: Bool
    public let uploadContext: ReplyUploadContext?
}

public extension DiscuzClient {

    static func extractNewTopicContext(from html: String, forumID: Int) -> Result<NewTopicContext, Error> {
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let document = try? HTMLDocument(string: html) else {
            return .failure(DiscuzError.serverError(message: "无法解析发帖页面，请稍后重试"))
        }

        let hasPostForm = document.xpath("//form[@id='postform']|//textarea[@name='message']|//input[@name='subject']").first != nil
        if !hasPostForm {
            let alertXPath = "//div[@id='messagetext']|//div[contains(@class,'alert_error')]|//div[contains(@class,'jump_c')]"
            if let alertNode = document.xpath(alertXPath).first {
                let alertText = alertNode.stringValue
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !alertText.isEmpty {
                    return .failure(DiscuzError.serverError(message: alertText))
                }
            }
            let summary = WAFDetector.plainTextSummary(from: html, maxLength: 120)
            if !summary.isEmpty {
                return .failure(DiscuzError.serverError(message: summary))
            }
            return .failure(DiscuzError.serverError(message: "当前账号可能未登录或无权在该版块发帖"))
        }

        let formhash = DiscuzClient.extractFormhash(from: html)
            ?? AppEnvironment.current.dataCenter.formhash.value
            ?? ""
        guard !formhash.isEmpty else {
            return .failure(DiscuzError.serverError(message: "缺少发帖校验码（formhash），请重新登录后再试"))
        }

        var types = [ForumThreadType]()
        var seenIDs = Set<Int>()
        for option in document.xpath("//select[@name='typeid' or @id='typeid']//option") {
            guard let rawValue = option.attributes["value"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let typeID = Int(rawValue),
                  typeID > 0,
                  !seenIDs.contains(typeID) else {
                continue
            }
            let name = option.stringValue
                .aibo_stringByUnescapingFromHTML()
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            seenIDs.insert(typeID)
            types.append(ForumThreadType(id: typeID, name: name))
        }

        let requiresTypeID = !types.isEmpty && (
            html.contains("请选择主题对应的分类")
                || html.contains("post_typeid_isnull")
                || html.contains("theform.typeid")
        )
        let uploadContext = DiscuzClient.extractUploadContext(from: html)

        return .success(NewTopicContext(
            forumID: forumID,
            formhash: formhash,
            threadTypes: types,
            requiresTypeID: requiresTypeID,
            uploadContext: uploadContext
        ))
    }

    @discardableResult
    func fetchNewTopicContext(
        forumID: Int,
        completion: @escaping (Result<NewTopicContext, Error>) -> Void
    ) -> CancellableRequest {
        let urlString = generateURLString(
            baseURL() + "/forum.php",
            parameters: [
                "mod": "post",
                "action": "newthread",
                "fid": forumID,
                "mobile": "no"
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                let parsed = Self.extractNewTopicContext(from: response.bodyText, forumID: forumID)
                if case let .success(ctx) = parsed {
                    S1LogInfo("[NewTopic] Loaded context fid=\(forumID) types=\(ctx.threadTypes.count) required=\(ctx.requiresTypeID) hasUpload=\(ctx.uploadContext != nil)")
                } else if case let .failure(err) = parsed {
                    S1LogWarn("[NewTopic] Context unavailable fid=\(forumID): \(err.localizedDescription)")
                }
                completion(parsed)
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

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
            "infloat": "yes",
            "handlekey": "newthread",
            "inajax": 1,
        ]

        let urlString = generateURLString(baseURL() + "/forum.php", parameters: urlParameters)

        var bodyParameters: [String: String] = [
            "posttime": "\(Int(Date().timeIntervalSince1970))",
            "formhash": formhash,
            "wysiwyg": "0",
            "usesig": "1",
            "typeid": "\(typeID)",
            "subject": subject,
            "message": message,
            "topicsubmit": "true",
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
                if let errMsg = DiscuzClient.extractDiscuzAjaxError(from: body) {
                    S1LogWarn("[NewTopic] Server rejected new thread fid=\(forumID): \(errMsg)")
                    completion(.failure(DiscuzError.serverError(message: errMsg)))
                    return
                }
                S1LogInfo("[NewTopic] Published new thread to fid=\(forumID) typeID=\(typeID)")
                completion(.success(body))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }
}
