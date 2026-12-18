//
//  DiscuzClient+Report.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/1/6.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Alamofire

public extension DiscuzClient {

    @discardableResult
    func report(
        topicID: String,
        floorID: String,
        forumID: String,
        reason: String,
        formhash: String,
        completion: @escaping (Error?) -> Void
    ) -> CancellableRequest {

        let URLParameters: Parameters = [
            "mod": "report",
            "inajax": 1,
        ]

        let URLString = generateURLString(baseURL() + "/misc.php", parameters: URLParameters)

        let bodyParameters: [String: String] = [
            "report_select": "其他",
            "message": reason,
            "referer": baseURL() + "/forum.php?mod=viewthread&tid=\(topicID)",
            "reportsubmit": "true",
            "rtype": "post",
            "rid": floorID,
            "fid": forumID,
            "url": "",
            "inajax": "1",
            "handlekey": "miscreport1",
            "formhash": formhash,
        ]

        return WebKitBridgeTransport.shared.fetchText(
            urlString: URLString,
            method: "POST",
            formParameters: bodyParameters
        ) { result in
            switch result {
            case let .success(response):
                if let errMsg = DiscuzClient.extractDiscuzAjaxError(from: response.bodyText) {
                    S1LogWarn("[Report] Server rejected report pid=\(floorID): \(errMsg)")
                    completion(DiscuzError.serverError(message: errMsg))
                    return
                }
                S1LogInfo("[Report] Reported pid=\(floorID) in tid=\(topicID)")
                completion(nil)
            case let .failure(error):
                completion(error)
            }
        }
    }
}
