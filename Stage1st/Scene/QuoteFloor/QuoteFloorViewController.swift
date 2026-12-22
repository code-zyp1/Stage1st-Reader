//
//  QuoteFloorViewController.swift
//  Stage1st
//
//  Created by Zheng Li on 7/12/15.
//  Copyright (c) 2015 Renaissance. All rights reserved.
//

import WebKit
import CocoaLumberjack
import JTSImageViewController
import Photos

class QuoteFloorViewController: UIViewController, ImagePresenter, UserPresenter, ContentPresenter {

    let viewModel: QuoteFloorViewModel

    lazy var webView: WKWebView = {
        WKWebView(frame: .zero, configuration: self.sharedWKWebViewConfiguration())
    }()

    let refreshHUD = Hud(frame: .zero)

    var presentType: PresentType = .none {
        didSet {
            switch presentType {
            case .none:
                AppEnvironment.current.eventTracker.setObjectValue("QuoteViewController", forKey: "lastViewController")
            case .image:
                AppEnvironment.current.eventTracker.setObjectValue("ImageViewController", forKey: "lastViewController")
            default:
                break
            }
        }
    }

    init(viewModel: QuoteFloorViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)

        automaticallyAdjustsScrollViewInsets = false

        webView.navigationDelegate = self
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.decelerationRate = UIScrollView.DecelerationRate.normal
        webView.scrollView.delegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        #if DEBUG
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        #endif

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didReceivePaletteChangeNotification(_:)),
            name: .APPaletteDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didReceiveUserBlockStatusDidChangedNotification(_:)),
            name: UserViewModel.userBlockStatusDidChangeNotification,
            object: nil
        )
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        S1LogInfo("[QuoteFloorVC] Dealloc Begin")
        NotificationCenter.default.removeObserver(self)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "stage1st")
        webView.scrollView.delegate = nil
        webView.stopLoading()
        S1LogInfo("[QuoteFloorVC] Dealloced")
    }
}

// MARK: - Life Cycle

extension QuoteFloorViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(webView)
        view.addSubview(refreshHUD)

        webView.snp.makeConstraints({ (make) -> Void in
            make.top.equalTo(self.view.safeAreaLayoutGuide.snp.top)
            make.bottom.equalTo(self.view.safeAreaLayoutGuide.snp.bottom)
            make.leading.trailing.equalTo(self.view)
        })

        refreshHUD.snp.makeConstraints { make in
            make.center.equalTo(view)
            make.width.lessThanOrEqualTo(view).priority(250.0)
        }

        refreshHUD.showLoadingIndicator()

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let loadedFloors = await self.viewModel.loadMoreQuoteFloors()
            self.viewModel.floors = loadedFloors
            if loadedFloors.isEmpty {
                self.refreshHUD.show(message: "未能加载引用楼层（可能已被删除或无权限）")
                self.refreshHUD.hide(delay: 2.2)
            } else {
                self.reloadWebView()
                self.refreshHUD.hide(delay: 0.3)
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        presentType = .none

        // defer from initializer to here to make sure navigationController exist (i.e. self be added to navigation stack)
        // FIXME: find a way to make sure this only called once. Prefer this not work.
        if let colorPanRecognizer = (navigationController as? RootNavigationController)?.colorPanRecognizer {
            webView.scrollView.panGestureRecognizer.require(toFail: colorPanRecognizer)
        }

        didReceivePaletteChangeNotification(nil)

        tryToReloadWKWebViewIfPageIsBlankDueToWebKitProcessTerminated()
    }

    @objc func applicationWillEnterForeground() {
        S1LogDebug("[QuoteFloorVC] \(self) will enter foreground begin")
        tryToReloadWKWebViewIfPageIsBlankDueToWebKitProcessTerminated()
        S1LogDebug("[QuoteFloorVC] \(self) will enter foreground end")
    }
}

// MARK: - Actions

extension QuoteFloorViewController {
    override func didReceivePaletteChangeNotification(_ notification: Notification?) {
        view.backgroundColor = AppEnvironment.current.colorManager.colorForKey("content.background")
        webView.backgroundColor = AppEnvironment.current.colorManager.colorForKey("content.webview.background")

        setNeedsStatusBarAppearanceUpdate()

        if notification != nil {
            reloadWebView()
        }
    }

    @objc open func didReceiveUserBlockStatusDidChangedNotification(_: Notification?) {
        reloadWebView()
    }

    func reloadWebView() {
        webView.loadHTMLString(viewModel.generatePage(with: viewModel.floors), baseURL: viewModel.baseURL)
    }
}

// MARK:

extension QuoteFloorViewController {
    func sharedWKWebViewConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        let userContentController = WKUserContentController()
        userContentController.add(GeneralScriptMessageHandler(delegate: self), name: "stage1st")
        configuration.userContentController = userContentController
        configuration.setURLSchemeHandler(AppEnvironment.current.webKitImageDownloader, forURLScheme: "image")
        configuration.setURLSchemeHandler(AppEnvironment.current.webKitImageDownloader, forURLScheme: "images")
        return configuration
    }
}

// MARK: - WKScriptMessageHandler

extension QuoteFloorViewController: WebViewEventDelegate {
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, actionButtonTappedFor _: Int) {
        // Floor actions remain on the main thread view.
    }

    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, votePollWith optionIDs: [String]) {
        guard !optionIDs.isEmpty else { return }
        refreshHUD.showLoadingIndicator()
        AppEnvironment.current.dataCenter.votePoll(topic: viewModel.topic, optionIDs: optionIDs) { [weak self] result in
            guard let strongSelf = self else { return }
            DispatchQueue.main.async {
                switch result {
                case .success:
                    strongSelf.refreshHUD.show(message: "投票成功")
                    strongSelf.refreshHUD.hide(delay: 1.5)
                case let .failure(error):
                    strongSelf.refreshHUD.show(message: error.localizedDescription)
                    strongSelf.refreshHUD.hide(delay: 2.2)
                    let resetScript = "var btns = document.querySelectorAll('.s1-poll-submit'); for (var i = 0; i < btns.length; i++) { btns[i].classList.remove('disabled'); btns[i].textContent = '提交投票'; }"
                    strongSelf.webView.evaluateJavaScript(resetScript, completionHandler: nil)
                }
            }
        }
    }
}

// MARK: JTSImageViewControllerInteractionsDelegate

extension QuoteFloorViewController: JTSImageViewControllerInteractionsDelegate {
    func imageViewerDidLongPress(_ imageViewer: JTSImageViewController!, at rect: CGRect) {
        let imageActionSheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)

        imageActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ImageViewController.ActionSheet.Save", comment: "Save"), style: .default, handler: { [weak self] _ in
            guard let self = self, let viewer = imageViewer else { return }
            self.saveViewerImageToPhotoLibrary(viewer)
        }))

        imageActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ImageViewController.ActionSheet.CopyURL", comment: "Copy URL"), style: .default, handler: { _ in
            if let urlString = imageViewer?.imageInfo.imageURL?.absoluteString {
                UIPasteboard.general.string = urlString
                Toast.shared.post(message: "已复制图片链接", duration: .second(1.5))
            }
        }))

        imageActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.ActionSheet.Cancel", comment: "Cancel"), style: .cancel, handler: nil))

        imageActionSheet.popoverPresentationController?.sourceView = imageViewer.view
        imageActionSheet.popoverPresentationController?.sourceRect = rect
        imageViewer.present(imageActionSheet, animated: true, completion: nil)
    }
}

// MARK: JTSImageViewControllerOptionsDelegate

extension QuoteFloorViewController: JTSImageViewControllerOptionsDelegate {
    func alphaForBackgroundDimmingOverlay(inImageViewer _: JTSImageViewController!) -> CGFloat {
        return 0.3
    }
}

// MARK: WKNavigationDelegate

extension QuoteFloorViewController: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            handleTappedURL(url)
        }
        return nil
    }
}

extension QuoteFloorViewController: WKNavigationDelegate {

    func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        if url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }

        if url.absoluteString.hasPrefix("file://") && url.path.hasSuffix("html") && FileManager.default.fileExists(atPath: url.path) {
            decisionHandler(.allow)
            return
        }

        handleTappedURL(url)
        decisionHandler(.cancel)
    }

    private func handleTappedURL(_ url: URL) {
        let pathExt = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "gif", "png", "webp"].contains(pathExt) {
            AppEnvironment.current.eventTracker.logEvent("Inspect Image", attributes: [
                "type": "hijack",
                "source": "QuoteFloor",
            ])
            showImageViewController(transitionSource: .offScreen, imageURL: url)
            return
        }

        if let forumURL = AppEnvironment.current.serverAddress.resolveForumURL(from: url) {
            let queries = Parser.extractQuerys(from: forumURL.absoluteString)
            let isFindPost = queries["mod"] == "redirect" || queries["goto"] == "findpost"

            if isFindPost {
                if let pidString = queries["pid"], let pid = Int(pidString),
                   let targetTIDString = queries["ptid"] ?? queries["tid"],
                   let targetTID = Int(targetTIDString),
                   targetTID == viewModel.topic.topicID.intValue {
                    let nextVM = QuoteFloorViewModel(
                        initialLink: forumURL.absoluteString,
                        topic: viewModel.topic,
                        centerFloorID: pid,
                        baseURL: viewModel.baseURL
                    )
                    navigationController?.pushViewController(QuoteFloorViewController(viewModel: nextVM), animated: true)
                    return
                }

                refreshHUD.showLoadingIndicator()
                AppEnvironment.current.apiService.findPost(with: forumURL.absoluteString) { [weak self] result in
                    guard let strongSelf = self else { return }
                    DispatchQueue.main.async {
                        switch result {
                        case let .success(resolvedTopic):
                            strongSelf.refreshHUD.hide(delay: 0.0)
                            let merged = S1Topic.mergedWithTraced(resolvedTopic, convertWebPageToAppPage: true)
                            strongSelf.showContentViewController(topic: merged)
                        case let .failure(error):
                            strongSelf.refreshHUD.show(message: "无法打开引用帖子：\(error.localizedDescription)")
                            strongSelf.refreshHUD.hide(delay: 2.0)
                        }
                    }
                }
                return
            }

            if let topic = Parser.extractTopic(from: forumURL.absoluteString) {
                let merged = S1Topic.mergedWithTraced(topic, convertWebPageToAppPage: false)
                AppEnvironment.current.eventTracker.logEvent("Open Topic Link", attributes: [
                    "source": "QuoteFloor",
                ])
                showContentViewController(topic: merged)
                return
            }
        }

        let openActionHandler: (UIAlertAction) -> Void = { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.presentType = .background
            S1LogDebug("[QuoteFloorVC] Open in Safari: \(url)")

            UIApplication.shared.open(url, options: [:], completionHandler: { (success) in
                if !success {
                    S1LogWarn("Failed to open url: \(url)")
                }
            })
        }

        let alertViewController = UIAlertController(
            title: NSLocalizedString("ContentViewController.WebView.OpenLinkAlert.Title", comment: ""),
            message: url.absoluteString,
            preferredStyle: .alert
        )
        alertViewController.addAction(UIAlertAction(
            title: NSLocalizedString("ContentViewController.WebView.OpenLinkAlert.Cancel", comment: ""),
            style: .cancel,
            handler: nil
        ))
        alertViewController.addAction(UIAlertAction(
            title: NSLocalizedString("ContentViewController.WebView.OpenLinkAlert.Open", comment: ""),
            style: .default,
            handler: openActionHandler
        ))
        present(alertViewController, animated: true, completion: nil)
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        S1LogError("[QuoteFloor] \(#function)")
        if !viewModel.floors.isEmpty {
            reloadWebView()
        }
    }

    func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
        DispatchQueue.main.async { [weak self] in
            guard let strongSelf = self else { return }
            strongSelf.topPositionOfMessageWithId(strongSelf.viewModel.centerFloorID, completion: { (topPosition) in
                let computedOffset: CGFloat = topPosition - 32.0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    webView.evaluateJavaScript("$('html, body').animate({ scrollTop: \(computedOffset)}, 0);", completionHandler: nil)
                }
            })
        }
    }
}

// MARK: UIScrollViewDelegate

extension QuoteFloorViewController: UIScrollViewDelegate {
    // To fix bug in WKWebView
    open func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollView.decelerationRate = UIScrollView.DecelerationRate.normal
    }
}

// MARK: - Helper

extension QuoteFloorViewController {
    func topPositionOfMessageWithId(_ elementID: Int, completion: @escaping (CGFloat) -> Void) {
        webView.s1_positionOfElement(with: "postmessage_\(elementID)") {
            if let rect = $0 {
                completion(rect.minY)
            } else {
                S1LogError("[QuoteFloorVC] Touch element ID: \(elementID) not found.")
                completion(0.0)
            }
        }
    }

    fileprivate func tryToReloadWKWebViewIfPageIsBlankDueToWebKitProcessTerminated() {
        guard !viewModel.floors.isEmpty else { return }
        guard let title = webView.title, title != "" else {
            webView.loadHTMLString(viewModel.generatePage(with: viewModel.floors), baseURL: viewModel.baseURL)
            return
        }
    }
}

// MARK: - Style

extension QuoteFloorViewController {
    override var preferredStatusBarStyle: UIStatusBarStyle {
        return AppEnvironment.current.colorManager.isDarkTheme() ? .lightContent : .default
    }
}
