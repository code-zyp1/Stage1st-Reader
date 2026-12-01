//
//  DiscuzClient+Login.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/1/1.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Alamofire
import WebKit

public extension DiscuzClient {
    /**
     A check request should be sent to a discuz! server to make sure whether a seccode is necessary for login.

     - parameter noSechashBlock:  Executed if seccode is disabled on this server.
     - parameter hasSeccodeBlock: Executed if seccode is enabled on this server.
     - parameter failureBlock:    Executed if this request failed.

     - returns: Request object.
     */
    @discardableResult
    func checkLoginType(
        noSechashBlock: @escaping () -> Void,
        hasSeccodeBlock: @escaping (_ sechash: String) -> Void,
        failureBlock: @escaping (_ error: Error) -> Void
    ) -> CancellableRequest {

        let urlString = generateURLString(
            baseURL() + "/api/mobile/index.php",
            parameters: [
                "module": "secure",
                "version": 1,
                "mobile": "no",
                "type": "login",
            ]
        )

        struct CheckLoginTypeResult: Decodable {
            let variables: Variables

            private enum CodingKeys: String, CodingKey {
                case variables = "Variables"
            }

            struct Variables: Decodable {
                let sechash: String
            }
        }

        return WebKitBridgeTransport.shared.fetchText(urlString: urlString) { result in
            switch result {
            case let .success(response):
                if let decoded = try? JSONDecoder().decode(CheckLoginTypeResult.self, from: response.data) {
                    hasSeccodeBlock(decoded.variables.sechash)
                } else {
                    noSechashBlock()
                }
            case let .failure(error):
                failureBlock(error)
            }
        }
    }

    enum AuthMode {
        case basic
        case secure(hash: String, code: String)
    }

    @discardableResult
    func logIn(
        username: String,
        password: String,
        secureQuestionNumber: Int,
        secureQuestionAnswer: String,
        authMode: AuthMode,
        completion: @escaping (Result<String?, Error>) -> Void
    ) -> CancellableRequest {
        var URLParameters: Parameters = [
            "module": "login",
            "version": 1,
            "loginsubmit": "yes",
            "loginfield": "auto",
            "cookietime": 2_592_000,
            "mobile": "no",
        ]

        if case let .secure(hash, code) = authMode {
            URLParameters["sechash"] = hash
            URLParameters["seccodeverify"] = code
        }
        let URLString = generateURLString(baseURL() + "/api/mobile/index.php", parameters: URLParameters)

        let bodyParameters: [String: String] = [
            "username": username,
            "password": password,
            "questionid": "\(secureQuestionNumber)",
            "answer": secureQuestionAnswer,
        ]

        struct LoginOperationResult: Decodable {
            let message: RawMessage
            private enum CodingKeys: String, CodingKey {
                case message = "Message"
            }
        }

        return WebKitBridgeTransport.shared.fetchText(urlString: URLString, method: "POST", formParameters: bodyParameters) { result in
            switch result {
            case let .success(response):
                do {
                    let operationResult = try JSONDecoder().decode(LoginOperationResult.self, from: response.data)
                    guard operationResult.message.key.contains("login_succeed") else {
                        completion(.failure(DiscuzError.loginFailed(message: operationResult.message)))
                        return
                    }

                    CookieSyncManager.shared.syncWebKitToSharedStorage()
                    AppEnvironment.current.settings.currentUsername.value = username
                    NotificationCenter.default.post(name: DiscuzClient.loginStatusDidChangeNotification, object: nil)
                    completion(.success(operationResult.message.description))
                } catch {
                    let recoredError = DiscuzError.loginSerializationFailed(
                        code: response.statusCode,
                        mime: response.contentType,
                        body: String(response.bodyText.prefix(200))
                    )
                    completion(.failure(recoredError))
                }
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    @discardableResult
    func getSeccodeImage(sechash: String, completion: @escaping (Result<UIImage, Error>) -> Void) -> Request {
        let parameters: Parameters = [
            "module": "seccode",
            "version": 1,
            "mobile": "no",
            "sechash": sechash
        ]
        return validatedRequest(baseURL() + "/api/mobile/index.php", parameters: parameters).responseData { response in
            switch response.result {
            case let .success(imageData):
                guard let image = UIImage(data: imageData) else {
                    completion(.failure(DiscuzError.loginFetchSeccodeImageFailed))
                    return
                }
                completion(.success(image))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    func clearAuthCookiesOnly() {
        let cookieStorage = AppEnvironment.current.cookieStorage
        if let cookies = cookieStorage.cookies {
            for cookie in cookies where NetworkSessionPolicy.isDiscuzAuthCookie(cookie) {
                cookieStorage.deleteCookie(cookie)
            }
        }
        DispatchQueue.main.async {
            let store = WKWebsiteDataStore.default().httpCookieStore
            store.getAllCookies { cookies in
                for cookie in cookies where NetworkSessionPolicy.isDiscuzAuthCookie(cookie) {
                    store.delete(cookie, completionHandler: nil)
                }
            }
        }
        CookieSyncManager.shared.persistSharedCookies()
    }

    func logOut(_ completionHandler: () -> Void = {}) {
        clearAuthCookiesOnly()
        AppEnvironment.current.settings.removeValue(for: .currentUsername) // TODO: move this to finish block.
        NotificationCenter.default.post(name: DiscuzClient.loginStatusDidChangeNotification, object: nil)
        completionHandler()
    }

    func isInLogin() -> Bool { // TODO: check cookies rather than a global state.
        return AppEnvironment.current.settings.currentUsername.value != nil
    }
}
