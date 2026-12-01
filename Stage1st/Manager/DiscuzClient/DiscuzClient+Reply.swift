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
            completion(result.map { _ in () })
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
            completion(result.map { _ in () })
        }
    }
}
