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
    ) -> Request {
        let parameters: Parameters = [
            "mod": "post",
            "action": "reply",
            "fid": forumID,
            "tid": topicID,
            "inajax": "yes"
        ]

        return validatedRequest(baseURL() + "/forum.php", parameters: parameters)
            .responseString { response in
                switch response.result {
                case let .success(html):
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
                    completion(.failure(error.underlyingError ?? error))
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
    ) -> Request {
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

        return session.upload(
            multipartFormData: { formData in
                formData.append(Data(context.uid.utf8), withName: "uid")
                formData.append(Data(context.hash.utf8), withName: "hash")
                formData.append(Data("image".utf8), withName: "type")
                formData.append(Data(fileTypeField.utf8), withName: "filetype")
                formData.append(Data("\(imageData.count)".utf8), withName: "size")
                formData.append(Data("WU_FILE_\(fileIndex)".utf8), withName: "id")
                formData.append(imageData, withName: "Filedata", fileName: fileName, mimeType: mimeType)
            },
            to: urlString
        )
        .validateNotWAF()
        .responseString { response in
            switch response.result {
            case let .success(rawBody):
                let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
                // Case 1: Pure numeric attachment ID (standard on S1)
                if !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber }), let aidNum = Int(trimmed), aidNum > 0 {
                    completion(.success(trimmed))
                    return
                }
                // Case 2: Pipe-delimited Discuz upload response (e.g. DISCUZUPLOAD|0|<aid>|...)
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
                completion(.failure(error.underlyingError ?? error))
            }
        }
    }

    @discardableResult
    func replyReferenceContent(
        topicID: Int,
        page: Int,
        floorID: Int,
        forumID: Int,
        completion: @escaping (Result<Data, AFError>) -> Void
    ) -> Request {

        let parameters: Parameters = [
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

        return validatedRequest(baseURL() + "/forum.php", parameters: parameters)
            .responseData { response in
                completion(response.result)
            }
    }

    @discardableResult
    func reply(
        topicID: Int,
        page: Int,
        forumID: Int,
        parameters: [String: Any],
        completion: @escaping (Result<Void, AFError>) -> Void
    ) -> Request {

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

        var bodyParameters: Parameters = parameters
        if let message = parameters["message"] as? String {
            for aid in DiscuzClient.extractAttachedImageIDs(from: message) {
                bodyParameters["attachnew[\(aid)][description]"] = ""
            }
        }

        return validatedRequest(urlString, method: .post, parameters: bodyParameters)
            .responseData { response in
                completion(response.result.map({ _ in () }))
        }
    }

    @discardableResult
    func quickReply(
        topicID: Int,
        forumID: Int,
        formhash: String,
        text: String,
        completion: @escaping (Result<Void, AFError>) -> Void
    ) -> Request {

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

        var bodyParameters: Parameters = [
            "posttime": "\(Int(Date().timeIntervalSince1970))",
            "formhash": formhash,
            "usesig": "1",
            "subject": "",
            "message": text,
        ]

        for aid in DiscuzClient.extractAttachedImageIDs(from: text) {
            bodyParameters["attachnew[\(aid)][description]"] = ""
        }

        return validatedRequest(urlString, method: .post, parameters: bodyParameters)
            .responseData { response in
                completion(response.result.map({ _ in () }))
        }
    }
}
