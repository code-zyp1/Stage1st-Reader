//
//  WebViewEventDelegate.swift
//  Stage1st
//
//  Created by Zheng Li on 10/31/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import WebKit
import JTSImageViewController
import CocoaLumberjack
import Photos

class GeneralScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WebViewEventDelegate?

    init(delegate: WebViewEventDelegate) {
        self.delegate = delegate
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        S1LogVerbose("[ContentVC] message body: \(message.body)")
        guard let messageDictionary = message.body as? [String: Any],
            let type = messageDictionary["type"] as? String else {
            S1LogWarn("[ContentVC] unexpected message format")
            return
        }

        switch type {
        case "ready": // called when dom finish loading
            S1LogDebug("[WebView] ready")
            delegate?.generalScriptMessageHandler(self, readyWith: messageDictionary)
        case "load": // called when all the images finish loading
            S1LogDebug("[WebView] load")
            delegate?.generalScriptMessageHandler(self, loadWith: messageDictionary)
        case "touch":
            S1LogVerbose("[WebView] touch event")
            delegate?.generalScriptMessageHandlerTouchEvent(self)
        case "action":
            guard let floorID = messageDictionary["id"] as? Int else {
                S1LogError("unexpected message format: \(messageDictionary)")
                return
            }
            delegate?.generalScriptMessageHandler(self, actionButtonTappedFor: floorID)
        case "user":
            guard let userID = messageDictionary["id"] as? Int else {
                S1LogError("unexpected message format: \(messageDictionary)")
                return
            }
            delegate?.generalScriptMessageHandler(self, showUserProfileWith: userID)
        case "image":
            guard let imageID = messageDictionary["id"] as? String,
                let imageURLString = messageDictionary["src"] as? String else {
                S1LogError("unexpected message format: \(messageDictionary)")
                return
            }
            delegate?.generalScriptMessageHandler(self, showImageWith: imageID, imageURLString: imageURLString)
        case "vote":
            guard let rawOptionIDs = messageDictionary["optionIDs"] as? [Any] else {
                S1LogError("unexpected vote message format: \(messageDictionary)")
                return
            }
            let optionIDs = rawOptionIDs.map { "\($0)" }.filter { !$0.isEmpty }
            delegate?.generalScriptMessageHandler(self, votePollWith: optionIDs)
        default:
            S1LogWarn("[WebView] unexpected type: \(type)")
            delegate?.generalScriptMessageHandler(self, handleUnkonwnEventWith: messageDictionary)
        }
    }
}

// MARK: -
protocol WebViewEventDelegate: class {
    func generalScriptMessageHandler(_ scriptMessageHandler: GeneralScriptMessageHandler, readyWith messageDictionary: [String: Any])
    func generalScriptMessageHandler(_ scriptMessageHandler: GeneralScriptMessageHandler, loadWith messageDictionary: [String: Any])
    func generalScriptMessageHandlerTouchEvent(_ scriptMessageHandler: GeneralScriptMessageHandler)
    func generalScriptMessageHandler(_ scriptMessageHandler: GeneralScriptMessageHandler, actionButtonTappedFor floorID: Int)
    func generalScriptMessageHandler(_ scriptMessageHandler: GeneralScriptMessageHandler, showUserProfileWith userID: Int)
    func generalScriptMessageHandler(_ scriptMessageHandler: GeneralScriptMessageHandler, showImageWith imageID: String, imageURLString: String)
    func generalScriptMessageHandler(_ scriptMessageHandler: GeneralScriptMessageHandler, votePollWith optionIDs: [String])
    func generalScriptMessageHandler(_ scriptMessageHandler: GeneralScriptMessageHandler, handleUnkonwnEventWith messageDictionary: [String: Any])
}

extension WebViewEventDelegate {
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, readyWith _: [String: Any]) {}
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, loadWith _: [String: Any]) {}
    func generalScriptMessageHandlerTouchEvent(_: GeneralScriptMessageHandler) {}
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, actionButtonTappedFor _: Int) {}
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, showUserProfileWith _: Int) {}
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, showImageWith _: String, imageURLString _: String) {}
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, votePollWith _: [String]) {}
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, handleUnkonwnEventWith _: [String: Any]) {}
}

// MARK: - User
protocol UserViewModelMaker {
    func getUsername(for userID: Int) -> String?
    func userViewModel(userID: Int) -> UserViewModel
}

extension UserViewModelMaker {
    func getUsername(for userID: Int) -> String? { nil }
    func userViewModel(userID: Int) -> UserViewModel {
        let username = getUsername(for: userID)
        return UserViewModel(user: User(id: userID, name: username ?? ""))
    }
}

protocol UserPresenter: AnyObject {
    associatedtype ViewModel: UserViewModelMaker
    var presentType: PresentType { get set }
    var viewModel: ViewModel { get }

    func showUserViewController(userID: Int)
}

extension UserPresenter where Self: UIViewController {
    func showUserViewController(userID: Int) {
        self.presentType = .user

        let userViewModel = viewModel.userViewModel(userID: userID)
        let userViewController = UserViewController(viewModel: userViewModel)
        navigationController?.pushViewController(userViewController, animated: true)
    }
}

extension WebViewEventDelegate where Self: UserPresenter {
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, showUserProfileWith userID: Int) {
        AppEnvironment.current.eventTracker.logEvent("Click User", attributes: [
            "source": "UserPresenter",
        ])
        showUserViewController(userID: userID)
    }
}

// MARK: - Content
protocol ContentViewModelMaker {
    func contentViewModel(topic: S1Topic) -> ContentViewModel
}

extension ContentViewModelMaker {
    func contentViewModel(topic: S1Topic) -> ContentViewModel {
        return ContentViewModel(topic: topic)
    }
}

protocol ContentPresenter: AnyObject {
    associatedtype ViewModel: ContentViewModelMaker
    var presentType: PresentType { get set }
    var viewModel: ViewModel { get }

    func showContentViewController(topic: S1Topic)
}

extension ContentPresenter where Self: UIViewController {
    func showContentViewController(topic: S1Topic) {
        self.presentType = .content

        let contentViewModel = viewModel.contentViewModel(topic: topic)
        let contentViewController = ContentViewController(viewModel: contentViewModel)
        navigationController?.pushViewController(contentViewController, animated: true)
    }
}

// MARK: - Quote Floor
protocol QuoteFloorViewModelMaker {
    func quoteFloorViewModel(quoteLinkURL: String, centerFloorID: Int) -> QuoteFloorViewModel
}

protocol QuoteFloorPresenter: AnyObject {
    associatedtype ViewModel: QuoteFloorViewModelMaker
    var presentType: PresentType { get set }
    var viewModel: ViewModel { get }

    func showQuoteFloorViewController(quoteLinkURL: String, centerFloorID: Int)
}

extension QuoteFloorPresenter where Self: UIViewController {
    func showQuoteFloorViewController(quoteLinkURL: String, centerFloorID: Int) {
        self.presentType = .quote

        let quoteFloorViewModel = viewModel.quoteFloorViewModel(quoteLinkURL: quoteLinkURL, centerFloorID: centerFloorID)
        let quoteFloorViewController = QuoteFloorViewController(viewModel: quoteFloorViewModel)
        navigationController?.pushViewController(quoteFloorViewController, animated: true)
    }
}

// MARK: - Image
enum ImagePresenterTransitionSource {
    case offScreen
    case positionOfElementID(String)
    case position(CGRect)
}

protocol ImagePresenter: AnyObject {
    var presentType: PresentType { get set }
    var webView: WKWebView { get }

    func showImageViewController(transitionSource: ImagePresenterTransitionSource, imageURL: URL)
}

extension ImagePresenter where Self: UIViewController, Self: JTSImageViewControllerInteractionsDelegate, Self: JTSImageViewControllerOptionsDelegate {
    func showImageViewController(transitionSource: ImagePresenterTransitionSource, imageURL: URL) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.presentType = .image
            S1LogDebug("[ImagePresenter] JTS View Image: \(imageURL)")

            func decodeUIImage(from data: Data, mimeType: String) -> UIImage? {
                if mimeType.lowercased().contains("gif") {
                    let tempURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("s1_preview_\(UUID().uuidString).gif")
                    if (try? data.write(to: tempURL)) != nil,
                       let animated = JTSAnimatedGIFUtility.animatedImage(withAnimatedGIFURL: tempURL) {
                        try? FileManager.default.removeItem(at: tempURL)
                        return animated
                    }
                    try? FileManager.default.removeItem(at: tempURL)
                }
                return UIImage(data: data)
            }

            let resolvedURL = WebKitImageDownloader.normalizedHTTPURL(from: imageURL) ?? imageURL

            func configureImageInfo(preloadedImage: UIImage?, completion: @escaping (JTSImageInfo) -> Void) {
                let imageInfo = JTSImageInfo()
                if let preloadedImage = preloadedImage {
                    imageInfo.image = preloadedImage
                }
                imageInfo.imageURL = resolvedURL
                switch transitionSource {
                case .offScreen:
                    completion(imageInfo)
                case let .positionOfElementID(imageID):
                    self.webView.s1_positionOfElement(with: imageID, completion: { (rect) in
                        imageInfo.referenceRect = rect ?? CGRect(origin: self.webView.center, size: .zero)
                        imageInfo.referenceView = self.webView
                        completion(imageInfo)
                    })
                case let .position(positionRect):
                    imageInfo.referenceRect = positionRect
                    imageInfo.referenceView = self.view
                    completion(imageInfo)
                }
            }

            func presentViewer(preloadedImage: UIImage?) {
                configureImageInfo(preloadedImage: preloadedImage) { [weak self] (imageInfo) in
                    guard let self = self else { return }
                    let imageViewController = JTSImageViewController(imageInfo: imageInfo, mode: .image, backgroundStyle: .blurred)
                    imageViewController?.interactionsDelegate = self
                    imageViewController?.optionsDelegate = self
                    imageViewController?.modalPresentationStyle = .fullScreen
                    switch transitionSource {
                    case .offScreen:
                        imageViewController?.show(from: self, transition: .fromOffscreen)
                    default:
                        imageViewController?.show(from: self, transition: .fromOriginalPosition)
                    }
                }
            }

            let downloader = AppEnvironment.current.webKitImageDownloader
            if let cached = downloader.cachedImageData(for: resolvedURL),
               let img = decodeUIImage(from: cached.data, mimeType: cached.mimeType) {
                presentViewer(preloadedImage: img)
                return
            }

            Toast.shared.post(message: "正在加载原图…", duration: .forever)
            downloader.fetchImageData(for: resolvedURL) { result in
                DispatchQueue.main.async {
                    Toast.shared.hide()
                    switch result {
                    case let .success(payload):
                        presentViewer(preloadedImage: decodeUIImage(from: payload.data, mimeType: payload.mimeType))
                    case .failure:
                        presentViewer(preloadedImage: nil)
                    }
                }
            }
        }
    }

    func saveViewerImageToPhotoLibrary(_ imageViewer: JTSImageViewController) {
        let imageURL: URL? = imageViewer.imageInfo.imageURL
        let directData: Data? = imageViewer.imageData
        let cachedData: Data? = imageURL.flatMap { AppEnvironment.current.webKitImageDownloader.cachedImageData(for: $0)?.data }
        let fallbackImage: UIImage? = imageViewer.image

        func normalizedPhotoData(from rawData: Data) -> Data {
            // Photos rejects raw WebP bytes (RIFF....WEBP) with PHPhotosErrorDomain 3302; transcode to PNG while keeping GIF/JPEG/PNG/HEIC intact.
            if rawData.count >= 12 {
                let riff = String(data: rawData.prefix(4), encoding: .ascii)
                let webp = String(data: rawData[8..<12], encoding: .ascii)
                if riff == "RIFF" && webp == "WEBP",
                   let decoded = UIImage(data: rawData),
                   let png = decoded.pngData() {
                    return png
                }
            }
            return rawData
        }

        func performSave(with data: Data) {
            let safeData = normalizedPhotoData(from: data)
            let saveBlock: (PHAuthorizationStatus) -> Void = { status in
                let allowed: Bool
                if #available(iOS 14.0, *) {
                    allowed = (status == .authorized || status == .limited)
                } else {
                    allowed = (status == .authorized)
                }
                guard allowed else {
                    S1LogWarn("[ImageSave] Photo library permission denied: \(status.rawValue)")
                    DispatchQueue.main.async {
                        Toast.shared.post(message: "请在系统设置中开启相册写入权限", duration: .second(2.5))
                    }
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: safeData, options: nil)
                }, completionHandler: { success, error in
                    DispatchQueue.main.async {
                        if success {
                            Toast.shared.post(message: "已保存到相册", duration: .second(1.8))
                        } else {
                            let reason = error?.localizedDescription ?? "未知错误"
                            S1LogError("[ImageSave] Failed to save image: \(reason)")
                            Toast.shared.post(message: "保存失败：\(reason)", duration: .second(2.4))
                        }
                    }
                })
            }

            if #available(iOS 14.0, *) {
                PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: saveBlock)
            } else {
                PHPhotoLibrary.requestAuthorization(saveBlock)
            }
        }

        if let data = directData ?? cachedData {
            performSave(with: data)
            return
        }

        if let image = fallbackImage, let data = image.jpegData(compressionQuality: 0.95) ?? image.pngData() {
            performSave(with: data)
            return
        }

        if let url = imageURL {
            Toast.shared.post(message: "正在获取原图…", duration: .forever)
            AppEnvironment.current.webKitImageDownloader.fetchImageData(for: url) { result in
                switch result {
                case let .success(payload):
                    performSave(with: payload.data)
                case let .failure(error):
                    DispatchQueue.main.async {
                        Toast.shared.post(message: "保存失败：\(error.localizedDescription)", duration: .second(2.4))
                    }
                }
            }
        } else {
            Toast.shared.post(message: "无法获取图片数据", duration: .second(2.0))
        }
    }
}

extension WebViewEventDelegate where Self: ImagePresenter {
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, showImageWith imageID: String, imageURLString: String) {
        guard let url = URL(string: imageURLString) else {
            return
        }
        AppEnvironment.current.eventTracker.logEvent("Inspect Image", attributes: [
            "type": "Processed",
            "source": "ImagePresenter",
        ])
        showImageViewController(transitionSource: .positionOfElementID(imageID), imageURL: url)
    }
}
