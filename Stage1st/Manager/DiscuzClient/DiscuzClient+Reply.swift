//
//  DiscuzClient+Reply.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/1/6.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Alamofire

public struct ReplyUploadContext {
    public let uid: String
    public let hash: String
    public let sizeLimitMB: Int
}

public struct PostEditInfo {
    public let forumID: Int
    public let topicID: Int
    public let floorID: Int
    public let isMainPost: Bool
    public let formhash: String
    public let posttime: String
    public let subject: String?
    public let content: String
    public let typeID: String?
    public let readPerm: String?
    public let uploadContext: ReplyUploadContext?
}

public extension DiscuzClient {

    static func extractAttachedImageIDs(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\[attachimg\](\d+)\[/attachimg\]"#, options: []) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        var ids = [String]()
        for match in regex.matches(in: text, options: [], range: range) {
            if let idRange = Range(match.range(at: 1), in: text) {
                let id = String(text[idRange])
                if !seen.contains(id) {
                    seen.insert(id)
                    ids.append(id)
                }
            }
        }
        return ids
    }

    @discardableResult
    func fetchReplyUploadContext(
        forumID: Int,
        topicID: Int,
        completion: @escaping (Result<ReplyUploadContext, Error>) -> Void
    ) -> CancellableRequest {
        let urlString = generateURLString(
            baseURL() + "/forum.php",
            parameters: [
                "mod": "post",
                "action": "reply",
                "fid": forumID,
                "tid": topicID,
                "inajax": "yes"
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                let html = response.bodyText
                func firstCapture(_ pattern: String) -> String? {
                    guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
                          let match = regex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)),
                          let range = Range(match.range(at: 1), in: html) else {
                        return nil
                    }
                    return String(html[range])
                }

                guard let uid = firstCapture(#"name="uid"\s+value="(\d+)""#),
                      let hash = firstCapture(#"name="hash"\s+value="([a-fA-F0-9]+)""#) else {
                    let serverMsg = firstCapture(#"errorhandle_\('([^']+)'"#)
                        ?? "无法获取上传权限（请确认已登录且当前版块允许发图）"
                    completion(.failure(DiscuzError.uploadContextUnavailable(message: serverMsg)))
                    return
                }

                let limitMB = firstCapture(#"小于\s*(\d+)\s*MB"#).flatMap { Int($0) } ?? 4
                completion(.success(ReplyUploadContext(uid: uid, hash: hash, sizeLimitMB: max(1, limitMB))))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func uploadReplyImage(
        forumID: Int,
        context: ReplyUploadContext,
        imageData: Data,
        fileName: String,
        mimeType: String,
        fileIndex: Int,
        completion: @escaping (Result<String, Error>) -> Void
    ) -> CancellableRequest {
        let urlString = generateURLString(
            baseURL() + "/misc.php",
            parameters: [
                "mod": "swfupload",
                "action": "swfupload",
                "operation": "upload",
                "fid": forumID
            ]
        )

        let ext = (fileName as NSString).pathExtension.lowercased()
        let fileTypeField = ext.isEmpty ? ".jpg" : ".\(ext)"

        let fields: [String: String] = [
            "uid": context.uid,
            "hash": context.hash,
            "type": "image",
            "filetype": fileTypeField,
            "size": "\(imageData.count)",
            "id": "WU_FILE_\(fileIndex)"
        ]

        return WebKitBridgeTransport.shared.uploadMultipart(
            urlString: urlString,
            fields: fields,
            fileFieldName: "Filedata",
            fileName: fileName,
            mimeType: mimeType,
            fileData: imageData
        ) { result in
            switch result {
            case let .success(response):
                let trimmed = response.bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber }), let aidNum = Int(trimmed), aidNum > 0 {
                    completion(.success(trimmed))
                    return
                }
                let parts = trimmed.split(separator: "|")
                if parts.count >= 3, parts[0].uppercased().contains("DISCUZUPLOAD"),
                   parts[1] == "0",
                   let aidNum = Int(parts[2]), aidNum > 0 {
                    completion(.success(String(parts[2])))
                    return
                }
                S1LogWarn("[Upload] Unexpected swfupload response: \(trimmed.prefix(200))")
                completion(.failure(DiscuzError.uploadImageFailed(message: "图片上传失败（返回：\(trimmed.prefix(40))）")))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func replyReferenceContent(
        topicID: Int,
        page: Int,
        floorID: Int,
        forumID: Int,
        completion: @escaping (Result<Data, Error>) -> Void
    ) -> CancellableRequest {

        let urlString = generateURLString(
            baseURL() + "/forum.php",
            parameters: [
                "mod": "post",
                "action": "reply",
                "fid": forumID,
                "tid": topicID,
                "repquote": floorID,
                "extra": "",
                "page": page,
                "infloat": "yes",
                "handlekey": "reply",
                "inajax": 1,
                "ajaxtarget": "fwin_content_reply"
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            completion(result.map { $0.data })
        }
    }

    @discardableResult
    func reply(
        topicID: Int,
        page: Int,
        forumID: Int,
        parameters: [String: Any],
        completion: @escaping (Result<Void, Error>) -> Void
    ) -> CancellableRequest {

        let urlParameters: Parameters = [
            "mod": "post",
            "infloat": "yes",
            "action": "reply",
            "fid": forumID,
            "extra": "page=\(page)",
            "tid": topicID,
            "replysubmit": "yes",
            "inajax": 1
        ]

        let urlString = generateURLString(baseURL() + "/forum.php", parameters: urlParameters)

        var stringParams = [String: String]()
        for (key, value) in parameters {
            stringParams[key] = "\(value)"
        }
        if let message = parameters["message"] as? String {
            for aid in DiscuzClient.extractAttachedImageIDs(from: message) {
                stringParams["attachnew[\(aid)][description]"] = ""
            }
        }

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString, method: "POST", formParameters: stringParams) { result in
            switch result {
            case let .success(response):
                if let errorMsg = DiscuzClient.extractDiscuzAjaxError(from: response.bodyText) {
                    S1LogWarn("[Reply] Server rejected reply: \(errorMsg)")
                    completion(.failure(DiscuzError.serverError(message: errorMsg)))
                    return
                }
                completion(.success(()))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func quickReply(
        topicID: Int,
        forumID: Int,
        formhash: String,
        text: String,
        completion: @escaping (Result<Void, Error>) -> Void
    ) -> CancellableRequest {

        let urlParameters: Parameters = [
            "mod": "post",
            "action": "reply",
            "fid": forumID,
            "tid": topicID,
            "extra": "page=1",
            "replysubmit": "yes",
            "infloat": "yes",
            "handlekey": "fastpost",
            "inajax": 1
        ]

        let urlString = generateURLString(baseURL() + "/forum.php", parameters: urlParameters)

        var bodyParameters: [String: String] = [
            "posttime": "\(Int(Date().timeIntervalSince1970))",
            "formhash": formhash,
            "usesig": "1",
            "subject": "",
            "message": text,
        ]

        for aid in DiscuzClient.extractAttachedImageIDs(from: text) {
            bodyParameters["attachnew[\(aid)][description]"] = ""
        }

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString, method: "POST", formParameters: bodyParameters) { result in
            switch result {
            case let .success(response):
                if let errorMsg = DiscuzClient.extractDiscuzAjaxError(from: response.bodyText) {
                    S1LogWarn("[QuickReply] Server rejected reply: \(errorMsg)")
                    completion(.failure(DiscuzError.serverError(message: errorMsg)))
                    return
                }
                completion(.success(()))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    static func extractDiscuzAjaxError(from body: String) -> String? {
        if body.contains("succeedhandle_") || body.contains("post_reply_succeed") {
            return nil
        }
        if let regex = try? NSRegularExpression(pattern: #"errorhandle_\w*\('([^']+)'"#, options: []),
           let match = regex.firstMatch(in: body, options: [], range: NSRange(body.startIndex..., in: body)),
           let range = Range(match.range(at: 1), in: body) {
            return String(body[range])
        }
        if body.contains("alert_error") || body.contains("messagetext") {
            let summary = WAFDetector.plainTextSummary(from: body, maxLength: 120)
            if !summary.isEmpty {
                return summary
            }
        }
        return nil
    }

    @discardableResult
    func votePoll(
        topicID: Int,
        forumID: Int?,
        formhash: String,
        optionIDs: [String],
        completion: @escaping (Result<Void, Error>) -> Void
    ) -> CancellableRequest {
        var urlParameters: Parameters = [
            "mod": "misc",
            "action": "votepoll",
            "pollsubmit": "yes",
            "quickforward": "yes",
            "inajax": 1,
            "tid": topicID,
        ]
        if let forumID = forumID, forumID > 0 {
            urlParameters["fid"] = forumID
        }

        let urlString = generateURLString(baseURL() + "/forum.php", parameters: urlParameters)
        var pairs: [(String, String)] = [
            ("formhash", formhash),
            ("tid", "\(topicID)"),
        ]
        if let forumID = forumID, forumID > 0 {
            pairs.append(("fid", "\(forumID)"))
        }
        for optionID in optionIDs {
            pairs.append(("pollanswers[]", optionID))
        }

        return WebKitBridgeTransport.shared.fetchText(
            urlString: urlString,
            method: "POST",
            formPairs: pairs
        ) { result in
            switch result {
            case let .success(response):
                if let errMsg = DiscuzClient.extractVoteAjaxError(from: response.bodyText) {
                    S1LogWarn("[Poll] Server rejected vote tid=\(topicID): \(errMsg)")
                    completion(.failure(DiscuzError.serverError(message: errMsg)))
                    return
                }
                S1LogInfo("[Poll] Vote succeeded tid=\(topicID) options=\(optionIDs)")
                completion(.success(()))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    static func extractVoteAjaxError(from body: String) -> String? {
        if body.contains("succeedhandle_") ||
            body.contains("alert_right") ||
            body.contains("投票已经提交") ||
            body.contains("感谢您的参与") ||
            body.contains("location.href") {
            return nil
        }
        if let regex = try? NSRegularExpression(pattern: #"errorhandle_\w*\('([^']+)'"#, options: []),
           let match = regex.firstMatch(in: body, options: [], range: NSRange(body.startIndex..., in: body)),
           let range = Range(match.range(at: 1), in: body) {
            return String(body[range])
        }
        if body.contains("alert_error") || body.contains("抱歉") {
            let summary = WAFDetector.plainTextSummary(from: body, maxLength: 120)
            if !summary.isEmpty {
                return summary
            }
            return "投票失败，请确认登录状态后重试"
        }
        return nil
    }

    @discardableResult
    func fetchEditPostInfo(
        forumID: Int,
        topicID: Int,
        floorID: Int,
        isMainPost: Bool,
        completion: @escaping (Result<PostEditInfo, Error>) -> Void
    ) -> CancellableRequest {
        let urlString = generateURLString(
            baseURL() + "/forum.php",
            parameters: [
                "mod": "post",
                "action": "edit",
                "fid": forumID,
                "tid": topicID,
                "pid": floorID
            ]
        )

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                let html = response.bodyText
                func firstCapture(_ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> String? {
                    guard let regex = try? NSRegularExpression(pattern: pattern, options: options),
                          let match = regex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)),
                          let range = Range(match.range(at: 1), in: html) else {
                        return nil
                    }
                    return String(html[range])
                }

                let rawContent = firstCapture(#"<textarea[^>]*id=["']e_textarea["'][^>]*>([\s\S]*?)</textarea>"#)
                    ?? firstCapture(#"<textarea[^>]*name=["']message["'][^>]*>([\s\S]*?)</textarea>"#)
                    ?? firstCapture(#"<textarea[^>]*>([\s\S]*?)</textarea>"#)

                guard let encodedContent = rawContent else {
                    let messageBlock = firstCapture(#"<div[^>]*id=["']messagetext["'][^>]*>([\s\S]*?)</div>"#)
                        ?? firstCapture(#"errorhandle_\('([^']+)'"#)
                    let reason = messageBlock.map { WAFDetector.plainTextSummary(from: $0, maxLength: 140) }
                        ?? "无法获取编辑内容（可能没有编辑权限、未登录或已超过编辑时限）"
                    S1LogWarn("[EditPost] Missing textarea for pid=\(floorID): \(reason)")
                    completion(.failure(DiscuzError.serverError(message: reason)))
                    return
                }

                let formhash = firstCapture(#"name=["']formhash["'][^>]*value=["']([^"']+)["']"#)
                    ?? firstCapture(#"value=["']([^"']+)["'][^>]*name=["']formhash["']"#)
                    ?? AppEnvironment.current.dataCenter.formhash.value
                    ?? ""

                guard !formhash.isEmpty else {
                    completion(.failure(DiscuzError.serverError(message: "无法获取编辑校验码（formhash），请重新登录后再试")))
                    return
                }

                let posttime = firstCapture(#"name=["']posttime["'][^>]*value=["']([^"']+)["']"#)
                    ?? "\(Int(Date().timeIntervalSince1970))"

                let rawSubject = firstCapture(#"<input[^>]*name=["']subject["'][^>]*value=["']([^"']*)["']"#)
                    ?? firstCapture(#"<input[^>]*value=["']([^"']*)["'][^>]*name=["']subject["']"#)
                let subject = isMainPost ? (rawSubject?.aibo_stringByUnescapingFromHTML() ?? "") : nil

                var selectedTypeID: String?
                if isMainPost, let typeSelect = firstCapture(#"<select[^>]*name=["']typeid["'][^>]*>([\s\S]*?)</select>"#) {
                    if let regex = try? NSRegularExpression(pattern: #"<option[^>]*value=["']([^"']+)["'][^>]*selected"#, options: [.caseInsensitive]),
                       let match = regex.firstMatch(in: typeSelect, options: [], range: NSRange(typeSelect.startIndex..., in: typeSelect)),
                       let range = Range(match.range(at: 1), in: typeSelect) {
                        selectedTypeID = String(typeSelect[range])
                    } else if let regex = try? NSRegularExpression(pattern: #"<option[^>]*selected[^>]*value=["']([^"']+)["']"#, options: [.caseInsensitive]),
                              let match = regex.firstMatch(in: typeSelect, options: [], range: NSRange(typeSelect.startIndex..., in: typeSelect)),
                              let range = Range(match.range(at: 1), in: typeSelect) {
                        selectedTypeID = String(typeSelect[range])
                    }
                }

                var selectedReadPerm: String?
                if isMainPost {
                    if let permSelect = firstCapture(#"<select[^>]*name=["']readperm["'][^>]*>([\s\S]*?)</select>"#) {
                        if let regex = try? NSRegularExpression(pattern: #"<option[^>]*value=["']([^"']+)["'][^>]*selected"#, options: [.caseInsensitive]),
                           let match = regex.firstMatch(in: permSelect, options: [], range: NSRange(permSelect.startIndex..., in: permSelect)),
                           let range = Range(match.range(at: 1), in: permSelect) {
                            selectedReadPerm = String(permSelect[range])
                        }
                    } else {
                        selectedReadPerm = firstCapture(#"<input[^>]*name=["']readperm["'][^>]*value=["']([^"']*)["']"#)
                    }
                }

                var uploadContext: ReplyUploadContext?
                if let uid = firstCapture(#"name=["']uid["']\s+value=["'](\d+)["']"#),
                   let hash = firstCapture(#"name=["']hash["']\s+value=["']([a-fA-F0-9]+)["']"#) {
                    let limitMB = firstCapture(#"小于\s*(\d+)\s*MB"#).flatMap { Int($0) } ?? 4
                    uploadContext = ReplyUploadContext(uid: uid, hash: hash, sizeLimitMB: max(1, limitMB))
                }

                let editInfo = PostEditInfo(
                    forumID: forumID,
                    topicID: topicID,
                    floorID: floorID,
                    isMainPost: isMainPost,
                    formhash: formhash,
                    posttime: posttime,
                    subject: subject,
                    content: encodedContent.aibo_stringByUnescapingFromHTML(),
                    typeID: selectedTypeID,
                    readPerm: selectedReadPerm,
                    uploadContext: uploadContext
                )
                completion(.success(editInfo))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func submitPostEdit(
        info: PostEditInfo,
        editedSubject: String?,
        editedContent: String,
        completion: @escaping (Result<Void, Error>) -> Void
    ) -> CancellableRequest {
        let urlString = generateURLString(
            baseURL() + "/forum.php",
            parameters: [
                "mod": "post",
                "action": "edit",
                "editsubmit": "yes",
                "inajax": "yes",
                "wysiwyg": 1,
                "delete": 0
            ]
        )

        var bodyParameters: [String: String] = [
            "fid": "\(info.forumID)",
            "tid": "\(info.topicID)",
            "pid": "\(info.floorID)",
            "formhash": info.formhash,
            "posttime": info.posttime,
            "usesig": "1",
            "allownoticeauthor": "1",
            "message": editedContent
        ]

        if info.isMainPost {
            if let subject = editedSubject ?? info.subject {
                bodyParameters["subject"] = subject
            }
            if let typeID = info.typeID, !typeID.isEmpty {
                bodyParameters["typeid"] = typeID
            }
            if let readPerm = info.readPerm, !readPerm.isEmpty {
                bodyParameters["readperm"] = readPerm
            }
        }

        let initialAttachIDs = Set(DiscuzClient.extractAttachedImageIDs(from: info.content))
        for aid in initialAttachIDs {
            bodyParameters["attachupdate[\(aid)]"] = ""
        }
        for aid in DiscuzClient.extractAttachedImageIDs(from: editedContent) where !initialAttachIDs.contains(aid) {
            bodyParameters["attachnew[\(aid)][description]"] = ""
            bodyParameters["attachnew[\(aid)][readperm]"] = ""
        }

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString, method: "POST", formParameters: bodyParameters) { result in
            switch result {
            case let .success(response):
                let body = response.bodyText
                if body.contains("succeedhandle_") || body.contains("post_edit_succeed") {
                    S1LogInfo("[EditPost] Successfully edited pid=\(info.floorID)")
                    completion(.success(()))
                    return
                }
                if let regex = try? NSRegularExpression(pattern: #"errorhandle_\('([^']+)'"#, options: []),
                   let match = regex.firstMatch(in: body, options: [], range: NSRange(body.startIndex..., in: body)),
                   let range = Range(match.range(at: 1), in: body) {
                    let msg = String(body[range])
                    S1LogWarn("[EditPost] Server rejected edit: \(msg)")
                    completion(.failure(DiscuzError.serverError(message: msg)))
                    return
                }
                let summary = WAFDetector.plainTextSummary(from: body, maxLength: 140)
                S1LogWarn("[EditPost] Unexpected edit response: \(summary)")
                completion(.failure(DiscuzError.serverError(message: summary.isEmpty ? "编辑失败，请稍后重试" : summary)))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }
}
