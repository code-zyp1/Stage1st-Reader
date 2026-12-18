//
//  DiscuzClient+DailyTask.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/10/4.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Alamofire
import Combine

public extension DiscuzClient {

    enum DailyTaskError: LocalizedError {
        case serverMessage(String)

        public var errorDescription: String? {
            switch self {
            case let .serverMessage(msg):
                return msg
            }
        }
    }

    func dailyTask(formhash: String) -> Future<String, Error> {
        return Future { promise in
            let urlString = self.generateURLString(
                self.baseURL() + "/study_daily_attendance-daily_attendance.html",
                parameters: [
                    "inajax": 1,
                    "formhash": formhash
                ]
            )

            WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
                switch result {
                case let .success(response):
                    let content = response.bodyText
                    if content.contains("succeedhandle_") || content.contains("alert_right") {
                        if let regex = try? NSRegularExpression(pattern: #"succeedhandle_\w*\([^,]*,\s*'([^']+)'"#, options: []),
                           let match = regex.firstMatch(in: content, options: [], range: NSRange(content.startIndex..., in: content)),
                           let messageRange = Range(match.range(at: 1), in: content) {
                            promise(.success(String(content[messageRange])))
                        } else {
                            promise(.success("签到成功"))
                        }
                    } else if let regex = try? NSRegularExpression(pattern: #"errorhandle_\w*\('([^']+)'"#, options: []),
                              let match = regex.firstMatch(in: content, options: [], range: NSRange(content.startIndex..., in: content)),
                              let messageRange = Range(match.range(at: 1), in: content) {
                        promise(.failure(DailyTaskError.serverMessage(String(content[messageRange]))))
                    } else {
                        let summary = WAFDetector.plainTextSummary(from: content, maxLength: 100)
                        if summary.contains("签到成功") || summary.contains("已签到") || summary.contains("已经签到") {
                            promise(.success(summary))
                        } else {
                            promise(.failure(DailyTaskError.serverMessage(summary.isEmpty ? "签到失败" : summary)))
                        }
                    }
                case let .failure(error):
                    promise(.failure(error))
                }
            }
        }
    }
}
