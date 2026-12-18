//
//  URLSessionManager.swift
//  Stage1st
//
//  Created by Zheng Li on 24/08/2017.
//  Copyright © 2017 Renaissance. All rights reserved.
//

import WebKit
import UIKit

private final class CachedImagePayload: NSObject {
    let data: Data
    let mimeType: String

    init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

class WebKitImageDownloader: NSObject {

    let name: String

    private lazy var session: URLSession = {
        let config = NetworkSessionPolicy.makeDefaultSessionConfiguration()
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 25
        return URLSession(
            configuration: config,
            delegate: self,
            delegateQueue: self.delegateQueue
        )
    }()

    private let delegateQueue: OperationQueue = .main

    private let memoryCache: NSCache<NSString, CachedImagePayload> = {
        let cache = NSCache<NSString, CachedImagePayload>()
        cache.totalCostLimit = 50 * 1024 * 1024
        return cache
    }()

    private var activeSchemeTaskIDs = Set<ObjectIdentifier>()
    private var urlSessionTaskMap = [URLSessionDataTask: WKURLSchemeTask]()
    private var urlSessionBufferMap = [URLSessionDataTask: (url: URL, mimeType: String, statusCode: Int, data: Data)]()
    private var bridgeTaskMap = [ObjectIdentifier: WebKitBridgeTask]()

    public init(name: String) {
        self.name = name

        super.init()
    }

    static func normalizedHTTPURL(from rawURL: URL) -> URL? {
        let raw = rawURL.absoluteString
        let withHTTP: String
        if raw.lowercased().hasPrefix("images://") || raw.lowercased().hasPrefix("image://") {
            withHTTP = raw.s1_replace(pattern: "(?i)^image", with: "http")
        } else {
            withHTTP = raw
        }
        let rewritten = NetworkSessionPolicy.normalizeForumOriginURL(withHTTP)
        return URL(string: rewritten)
    }

    func cachedImageData(for url: URL) -> (data: Data, mimeType: String)? {
        let key = (Self.normalizedHTTPURL(from: url) ?? url).absoluteString as NSString
        guard let payload = memoryCache.object(forKey: key) else { return nil }
        return (payload.data, payload.mimeType)
    }

    func fetchImageData(for url: URL, completion: @escaping (Result<(data: Data, mimeType: String), Error>) -> Void) {
        guard let resolvedURL = Self.normalizedHTTPURL(from: url) else {
            completion(.failure(WebKitImageDownloaderError.invalidURL))
            return
        }
        if let cached = cachedImageData(for: resolvedURL) {
            completion(.success(cached))
            return
        }

        let cacheKey = resolvedURL.absoluteString as NSString
        if NetworkSessionPolicy.isSameOriginForumURL(resolvedURL) {
            WebKitBridgeTransport.shared.fetchBinary(urlString: resolvedURL.absoluteString) { [weak self] result in
                switch result {
                case let .success(response):
                    let mime = response.contentType.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "image/jpeg"
                    guard response.statusCode >= 200 && response.statusCode < 300,
                          !response.data.isEmpty,
                          !mime.lowercased().contains("text/html") else {
                        completion(.failure(WebKitImageDownloaderError.invalidImageResponse))
                        return
                    }
                    self?.memoryCache.setObject(CachedImagePayload(data: response.data, mimeType: mime), forKey: cacheKey, cost: response.data.count)
                    completion(.success((response.data, mime)))
                case let .failure(error):
                    completion(.failure(error))
                }
            }
            return
        }

        var request = URLRequest(url: resolvedURL)
        request.setValue(NetworkSessionPolicy.unifiedUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(NetworkSessionPolicy.defaultAcceptLanguage, forHTTPHeaderField: "Accept-Language")
        if let host = resolvedURL.host?.lowercased(),
           host.contains("stage1st.com") || host.contains("saraba1st.com") || host.contains("stage1.cc") {
            request.setValue(AppEnvironment.current.serverAddress.main + "/", forHTTPHeaderField: "Referer")
        }
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                if let error = error {
                    completion(.failure(error))
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                let mime = response?.mimeType ?? "image/jpeg"
                guard let data = data, !data.isEmpty, status >= 200 && status < 300, !mime.lowercased().contains("text/html") else {
                    completion(.failure(WebKitImageDownloaderError.invalidImageResponse))
                    return
                }
                self?.memoryCache.setObject(CachedImagePayload(data: data, mimeType: mime), forKey: cacheKey, cost: data.count)
                completion(.success((data, mime)))
            }
        }.resume()
    }
}

// MARK: - WKURLSchemeHandler

@available(iOS 11.0, *)
extension WebKitImageDownloader: WKURLSchemeHandler {

    @available(iOS 11.0, *)
    public func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let originalURL = urlSchemeTask.request.url,
              let resolvedURL = Self.normalizedHTTPURL(from: originalURL) else {
            urlSchemeTask.didFailWithError(WebKitImageDownloaderError.invalidURL)
            return
        }

        let taskID = ObjectIdentifier(urlSchemeTask)
        activeSchemeTaskIDs.insert(taskID)

        if let cached = cachedImageData(for: resolvedURL) {
            let response = URLResponse(
                url: originalURL,
                mimeType: cached.mimeType,
                expectedContentLength: cached.data.count,
                textEncodingName: nil
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(cached.data)
            urlSchemeTask.didFinish()
            activeSchemeTaskIDs.remove(taskID)
            return
        }

        // Route same-origin forum images (attachments, smilies, forum.php?mod=attachment) through
        // the shared WKWebView transport so they inherit native TLS fingerprint & Aliyun ESA WAF clearance.
        if NetworkSessionPolicy.isSameOriginForumURL(resolvedURL) {
            S1LogDebug("[ImageDownloader] Bridge fetch: \(resolvedURL.absoluteString)")
            let cacheKey = resolvedURL.absoluteString as NSString
            let bridgeTask = WebKitBridgeTransport.shared.fetchBinary(urlString: resolvedURL.absoluteString) { [weak self] result in
                guard let self = self else { return }
                self.bridgeTaskMap.removeValue(forKey: taskID)
                guard self.activeSchemeTaskIDs.remove(taskID) != nil else { return }

                switch result {
                case let .success(response):
                    let mime = response.contentType.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "image/jpeg"
                    if response.statusCode >= 200 && response.statusCode < 300,
                       !response.data.isEmpty,
                       !mime.lowercased().contains("text/html") {
                        self.memoryCache.setObject(CachedImagePayload(data: response.data, mimeType: mime), forKey: cacheKey, cost: response.data.count)
                        let urlResponse = URLResponse(
                            url: originalURL,
                            mimeType: mime,
                            expectedContentLength: response.data.count,
                            textEncodingName: nil
                        )
                        urlSchemeTask.didReceive(urlResponse)
                        urlSchemeTask.didReceive(response.data)
                        urlSchemeTask.didFinish()
                    } else {
                        S1LogWarn("[ImageDownloader] Bridge non-image response \(response.statusCode) ct=\(response.contentType) url=\(resolvedURL.absoluteString)")
                        urlSchemeTask.didFailWithError(WebKitImageDownloaderError.invalidImageResponse)
                    }
                case let .failure(error):
                    S1LogWarn("[ImageDownloader] Bridge fetch failed url=\(resolvedURL.absoluteString) err=\(error)")
                    urlSchemeTask.didFailWithError(error)
                }
            }
            bridgeTaskMap[taskID] = bridgeTask
            return
        }

        S1LogDebug("[ImageDownloader] Direct fetch: \(resolvedURL.absoluteString)")
        var request = URLRequest(url: resolvedURL)
        request.setValue(NetworkSessionPolicy.unifiedUserAgent, forHTTPHeaderField: "User-Agent")
        if let host = resolvedURL.host?.lowercased(),
           host.contains("stage1st.com") || host.contains("saraba1st.com") {
            request.setValue(AppEnvironment.current.serverAddress.main + "/", forHTTPHeaderField: "Referer")
        }

        let dataTask = self.session.dataTask(with: request)
        self.urlSessionTaskMap[dataTask] = urlSchemeTask
        self.urlSessionBufferMap[dataTask] = (url: resolvedURL, mimeType: "image/jpeg", statusCode: 200, data: Data())
        dataTask.resume()
    }

    @available(iOS 11.0, *)
    public func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeSchemeTaskIDs.remove(taskID)

        if let bridgeTask = bridgeTaskMap.removeValue(forKey: taskID) {
            bridgeTask.cancelRequest()
        }

        for (theDataTask, theSchemeTask) in self.urlSessionTaskMap where theSchemeTask === urlSchemeTask {
            self.urlSessionTaskMap.removeValue(forKey: theDataTask)
            self.urlSessionBufferMap.removeValue(forKey: theDataTask)
            theDataTask.cancel()
            break
        }
    }
}

// MARK: - URLSessionDataDelegate

extension WebKitImageDownloader: URLSessionDataDelegate {

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let schemeTask = self.urlSessionTaskMap[dataTask],
           activeSchemeTaskIDs.contains(ObjectIdentifier(schemeTask)) {
            if var entry = self.urlSessionBufferMap[dataTask] {
                entry.mimeType = response.mimeType ?? "image/jpeg"
                entry.statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
                self.urlSessionBufferMap[dataTask] = entry
            }
            schemeTask.didReceive(response)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if let schemeTask = self.urlSessionTaskMap[dataTask],
           activeSchemeTaskIDs.contains(ObjectIdentifier(schemeTask)) {
            if var entry = self.urlSessionBufferMap[dataTask] {
                entry.data.append(data)
                self.urlSessionBufferMap[dataTask] = entry
            }
            schemeTask.didReceive(data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let dataTask = task as? URLSessionDataTask else { return }
        let entry = self.urlSessionBufferMap.removeValue(forKey: dataTask)
        guard let schemeTask = self.urlSessionTaskMap.removeValue(forKey: dataTask) else { return }

        let taskID = ObjectIdentifier(schemeTask)
        guard activeSchemeTaskIDs.remove(taskID) != nil else { return }

        if let error = error {
            S1LogWarn("[ImageDownloader] Direct fetch failed \(entry?.url.absoluteString ?? "") err=\(error)")
            schemeTask.didFailWithError(error)
        } else {
            if let entry = entry,
               entry.statusCode >= 200 && entry.statusCode < 300,
               !entry.data.isEmpty,
               !entry.mimeType.lowercased().contains("text/html") {
                self.memoryCache.setObject(
                    CachedImagePayload(data: entry.data, mimeType: entry.mimeType),
                    forKey: entry.url.absoluteString as NSString,
                    cost: entry.data.count
                )
            }
            schemeTask.didFinish()
        }
    }
}

// MARK: -

enum WebKitImageDownloaderError: Error {
    case invalidURL
    case invalidImageResponse
}
