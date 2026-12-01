//
//  DiscuzClient.swift
//  Stage1st
//
//  Created by Zheng Li on 5/8/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import Alamofire
import SwiftUI

public final class DiscuzClient: NSObject {
    public let baseURL: () -> String

    let session: Session

    public init(baseURL: @escaping () -> String, configuration: URLSessionConfiguration) {
        self.baseURL = baseURL
        self.session = Session(
            configuration: configuration,
            interceptor: WAFRequestInterceptor(),
            redirectHandler: Redirector(behavior: Redirector.Behavior.modify({ (task, request, response) -> URLRequest? in
                if task.originalRequest?.url?.absoluteString == request.url?.absoluteString {
                    S1LogWarn("Redirect to self detected! request \(String(describing: task.originalRequest?.url?.absoluteString)) will redirect to \(String(describing: request.url?.absoluteString))")
                    
                    if #available(iOS 14.0, *) {
                        @AppStorage("redirectIssueReportedDate") var redirectIssueReportedDate: Double = 0

                        if Date().timeIntervalSince1970 - redirectIssueReportedDate > 24 * 3600.0 {
                            redirectIssueReportedDate = Date().timeIntervalSince1970
                        }
                        AppEnvironment.current.eventTracker.recordError(NSError(
                            domain: "S1RedirectIssue",
                            code: 0,
                            userInfo: [
                                "originalRequest": task.originalRequest?.url?.absoluteString ?? "",
                                "currentRequest": task.currentRequest?.url?.absoluteString ?? "",
                                "redirectedTo": request.url?.absoluteString ?? ""
                            ]
                        ))
                    }

                    return request
                } else {
                    S1LogDebug("request \(String(describing: task.originalRequest?.url?.absoluteString)) will redirect to \(String(describing: request.url?.absoluteString))")
                    return request
                }
            }))
        )
        super.init()
    }

    func validatedRequest(
        _ convertible: URLConvertible,
        method: HTTPMethod = .get,
        parameters: Parameters? = nil,
        encoding: ParameterEncoding = URLEncoding.default,
        headers: HTTPHeaders? = nil
    ) -> DataRequest {
        return session.request(convertible, method: method, parameters: parameters, encoding: encoding, headers: headers)
            .validateNotWAF()
    }
}

extension DataRequest {
    @discardableResult
    func validateNotWAF() -> Self {
        return validate { request, response, data in
            if WAFDetector.isWAFChallenge(requestURL: request?.url, response: response, data: data) {
                return .failure(DiscuzError.wafChallengeRequired)
            }
            return .success(())
        }
    }
}

extension DiscuzClient {
    static let loginStatusDidChangeNotification = Notification.Name.init(rawValue: "DiscuzLoginStatusDidChangeNotification")
}

struct FailureURL: URLConvertible {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    func asURL() throws -> URL {
        throw message
    }
}
