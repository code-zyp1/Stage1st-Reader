//
//  ContentViewController.swift
//  Stage1st
//
//  Created by Zheng Li on 4/10/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import WebKit
import SnapKit
import Ainoaibo
import ActionSheetPicker_3_0
import JTSImageViewController
import ReactiveSwift
import Photos
import Alamofire

private let topOffset: CGFloat = -80.0
private let bottomOffset: CGFloat = 60.0
private let blankPageHTMLString = """
    <!DOCTYPE html>
    <html>
      <head>
        <meta http-equiv="Content-Type" content="text/html;">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
      </head>
      <body style="height: 1px; width: 1px">
      </body>
    </html>
    """

final class ContentViewController: UIViewController, ImagePresenter, UserPresenter, ContentPresenter, QuoteFloorPresenter {
    let viewModel: ContentViewModel

    lazy var webView: WKWebView = {
        WKWebView(frame: .zero, configuration: self.sharedWKWebViewConfiguration())
    }()
    lazy var pullToActionController: PullToActionController = {
        PullToActionController(scrollView: self.webView.scrollView)
    }()

    let refreshHUD = Hud(frame: .zero)
    let hintHUD = Hud(frame: .zero)

    let toolBar = UIToolbar(frame: .zero)
    let backButton = UIButton(type: .system)
    let forwardButton = UIButton(type: .system)
    let pageButton = UIButton(frame: .zero)
    let favoriteButton = UIButton(type: .system)
    lazy var actionBarButtonItem: UIBarButtonItem = {
        if #available(iOS 13.0, *) {
            let configuration = UIImage.SymbolConfiguration(weight: .light)
            let image = UIImage(systemName: "square.and.arrow.up", withConfiguration: configuration)
            return UIBarButtonItem(image: image, style: .plain, target: self, action: #selector(action(sender:)))
        } else {
            return UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(action(sender:)))
        }

    }()

    var basicToolBarItems = [UIBarButtonItem]()
    var optionalToolBarItems = [UIBarButtonItem]()
    private var pageButtonWidthConstraint: NSLayoutConstraint?
    private var isShowingOptionalToolBarItems: Bool?

    let titleLabel = UILabel(frame: .zero)
    let topDecorateLine = UIView(frame: .zero)
    let bottomDecorateLine = UIView(frame: .zero)

    var scrollType: ScrollType = .restorePosition {
        didSet { S1LogInfo("[ContentVC] scroll type changed: \(oldValue.rawValue) -> \(scrollType.rawValue)") }
    }

    var backButtonState: BackButtonState = .back(rotateAngle: 0.0) {
        didSet { updateBackButtonAppearance(oldValue) }
    }

    var forwardButtonState: ForwardButtonState = .forward(rotateAngle: 0.0) {
        didSet { updateForwardButtonAppearance(oldValue) }
    }

    /// No automatic scrolling should happen before first loading.
    let finishFirstLoading = MutableProperty(false)
    /// No automatic scrolling should happen before content ready. ready signal will trigger first automatic scrolling.
    let webPageReadyForAutomaticScrolling = MutableProperty(false)
    /// Every content height change will trying to trigger automatic scrolling.
    let webPageCurrentContentHeight = MutableProperty(0.0 as CGFloat)

    /// Note: User interaction will disable automatic scrolling.
    var webPageAutomaticScrollingEnabled = true
    /// Note: Only first automatic scrolling has animation.
    var webPageDidFinishFirstAutomaticScrolling = false

    var presentType: PresentType = .none {
        didSet { logCurrentPresentingViewController() }
    }

    var replyDraft: NSAttributedString?

    // MARK: -
    convenience init(topic: S1Topic) {
        self.init(viewModel: ContentViewModel(topic: topic))
    }

    init(viewModel: ContentViewModel) {
        self.viewModel = viewModel

        super.init(nibName: nil, bundle: nil)

        // Toolbar
        toolBar.isTranslucent = false

        // Back button
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        backButton.imageView?.clipsToBounds = false
        backButton.imageView?.contentMode = .center
        NSLayoutConstraint.activate([
            backButton.widthAnchor.constraint(equalToConstant: 36.0),
            backButton.heightAnchor.constraint(equalToConstant: 36.0),
        ])
        backButton.addTarget(self, action: #selector(back(sender:)), for: .touchUpInside)
        let backLongPressGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(backLongPressed(gestureRecognizer:)))
        backLongPressGestureRecognizer.minimumPressDuration = 0.5
        backButton.addGestureRecognizer(backLongPressGestureRecognizer)

        // Forward button
        let image = viewModel.isInLastPage() ? UIImage(systemName: "arrow.clockwise") : UIImage(systemName: "chevron.right")
        forwardButton.translatesAutoresizingMaskIntoConstraints = false
        forwardButton.setImage(image, for: .normal)
        forwardButton.imageView?.clipsToBounds = false
        forwardButton.imageView?.contentMode = .center
        NSLayoutConstraint.activate([
            forwardButton.widthAnchor.constraint(equalToConstant: 36.0),
            forwardButton.heightAnchor.constraint(equalToConstant: 36.0),
        ])
        forwardButton.addTarget(self, action: #selector(forward(sender:)), for: .touchUpInside)
        let forwardLongPressGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(forwardLongPressed(gestureRecognizer:)))
        forwardLongPressGestureRecognizer.minimumPressDuration = 0.5
        forwardButton.addGestureRecognizer(forwardLongPressGestureRecognizer)

        // Page button
        pageButton.translatesAutoresizingMaskIntoConstraints = false
        pageButton.titleLabel?.font = UIFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .medium)
        pageButton.backgroundColor = .clear
        pageButton.titleLabel?.textAlignment = .center
        pageButton.titleLabel?.numberOfLines = 1
        pageButton.titleLabel?.lineBreakMode = .byClipping
        pageButton.titleLabel?.adjustsFontSizeToFitWidth = true
        pageButton.titleLabel?.minimumScaleFactor = 0.7
        pageButton.contentHorizontalAlignment = .center
        pageButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        pageButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let pageWidthConstraint = pageButton.widthAnchor.constraint(equalToConstant: 80.0)
        pageWidthConstraint.priority = UILayoutPriority(999)
        self.pageButtonWidthConstraint = pageWidthConstraint
        NSLayoutConstraint.activate([
            pageWidthConstraint,
            pageButton.heightAnchor.constraint(equalToConstant: 36.0),
        ])
        pageButton.addTarget(self, action: #selector(pickPage(sender:)), for: .touchUpInside)
        let forceRefreshGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(forceRefreshPressed(gestureRecognizer:)))
        forceRefreshGestureRecognizer.minimumPressDuration = 0.5
        pageButton.addGestureRecognizer(forceRefreshGestureRecognizer)

        // WebView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.decelerationRate = UIScrollView.DecelerationRate.normal
        webView.isOpaque = false
        #if DEBUG
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        #endif
        webView.loadHTMLString(blankPageHTMLString, baseURL: URL(string: "about:blank"))

        // Decoration line
        topDecorateLine.isHidden = true
        bottomDecorateLine.isHidden = true

        // Pull to action
        pullToActionController.addObservation(withName: "top", baseLine: .top, beginPosition: 0.0, endPosition: Double(topOffset))
        pullToActionController.addObservation(withName: "bottom", baseLine: .bottom, beginPosition: 0.0, endPosition: Double(bottomOffset))
        pullToActionController.delegate = self

        // Title label
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.textAlignment = .center

        // Toolbar items
        let forwardItem = UIBarButtonItem(customView: forwardButton)
        let backwardItem = UIBarButtonItem(customView: backButton)
        favoriteButton.translatesAutoresizingMaskIntoConstraints = false
        favoriteButton.imageView?.clipsToBounds = false
        favoriteButton.imageView?.contentMode = .center
        NSLayoutConstraint.activate([
            favoriteButton.widthAnchor.constraint(equalToConstant: 36.0),
            favoriteButton.heightAnchor.constraint(equalToConstant: 36.0),
        ])
        let favoriteItem = UIBarButtonItem(customView: favoriteButton)

        updateToolBar()

        let labelItem = UIBarButtonItem(customView: pageButton)

        let leftGroupSpace = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
        leftGroupSpace.width = 12.0

        let rightGroupSpace = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
        rightGroupSpace.width = 12.0

        let leftFlexSpace = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let rightFlexSpace = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)

        self.basicToolBarItems = [
            backwardItem,
            leftGroupSpace,
            forwardItem,
            leftFlexSpace,
            labelItem,
            rightFlexSpace
        ]

        self.optionalToolBarItems = [
            favoriteItem,
            rightGroupSpace
        ]

        toolBar.setItems(basicToolBarItems + [actionBarButtonItem], animated: false)
        isShowingOptionalToolBarItems = false

        // Binding
        viewModel.currentPage.producer
            .combineLatest(with: viewModel.totalPages.producer)
            .startWithValues { [weak self] (currentPage, totalPage) in
                S1LogVerbose("[ContentVM] Current page or totoal page changed: \(currentPage)/\(totalPage)")
                guard let strongSelf = self else { return }
                strongSelf.updatePageButtonTitle()
            }

        SignalProducer
            .combineLatest(webPageReadyForAutomaticScrolling.producer, webPageCurrentContentHeight.producer)
            .startWithValues { [weak self] (webPageReady, currentHeight) in
                guard let strongSelf = self else { return }
                let finishFirstLoading = strongSelf.finishFirstLoading.value
                S1LogVerbose("[ContentVC] document ready: \(webPageReady), finish first loading: \(finishFirstLoading), current height: \(currentHeight), scrolling enable: \(strongSelf.webPageAutomaticScrollingEnabled)")

                if webPageReady && finishFirstLoading && strongSelf.webPageAutomaticScrollingEnabled {
                    strongSelf.pullToActionController.filterDuplicatedSizeEvent = true
                    DispatchQueue.main.async { [weak self] in
                        guard let strongSelf = self else { return }
                        strongSelf._hook_didFinishBasicPageLoad(for: strongSelf.webView)
                    }
                }
            }

        favoriteButton.reactive.controlEvents(.touchUpInside).observeValues { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.viewModel.toggleFavorite()
        }

        viewModel.favorite.producer
            .take(during: reactive.lifetime)
            .map { $0?.boolValue ?? false }
            .startWithValues { [weak self] _ in
                guard let strongSelf = self else { return }
                strongSelf.favoriteButton.setImage(strongSelf.viewModel.favoriteButtonImage(), for: .normal)
            }

        viewModel.title.producer
            .take(during: reactive.lifetime)
            .startWithValues { [weak self] title in
                guard let strongSelf = self else { return }
                if let title = title, title != "" {
                    strongSelf.title = title as String
                    strongSelf.titleLabel.text = title as String
                    strongSelf.titleLabel.textColor = AppEnvironment.current.colorManager.colorForKey("content.titlelabel.text.normal")
                } else {
                    strongSelf.title = "\(strongSelf.viewModel.topic.topicID) 载入中..."
                    strongSelf.titleLabel.text = "\(strongSelf.viewModel.topic.topicID) 载入中..."
                    strongSelf.titleLabel.textColor = AppEnvironment.current.colorManager.colorForKey("content.titlelabel.text.disable")
                }
            }

        // Activity
        _setupActivity()

        // Notification
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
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
            selector: #selector(didReceiveFloorCachedNotification(_:)),
            name: .S1FloorsDidCachedNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didReceiveUserBlockStatusDidChangedNotification(_:)),
            name: UserViewModel.userBlockStatusDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didReceiveReplyDidPostedNotification(_:)),
            name: .ReplyDidPosted,
            object: nil
        )
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        S1LogInfo("[ContentVC] Dealloc Begin")
        NotificationCenter.default.removeObserver(self)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "stage1st")
        pullToActionController.stop()
        webView.stopLoading()
        S1LogInfo("[ContentVC] Dealloced")
    }
}

// MARK: - Life Cycle

extension ContentViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(toolBar)
        toolBar.snp.makeConstraints { make in
            make.leading.trailing.equalTo(self.view)
            make.bottom.equalTo(self.view.safeAreaLayoutGuide.snp.bottom)
        }

        view.addSubview(webView)
        webView.snp.makeConstraints { make in
            make.leading.trailing.equalTo(self.view)
            make.top.equalTo(self.view.safeAreaLayoutGuide.snp.top)
            make.bottom.equalTo(self.toolBar.snp.top)
        }

        view.layoutIfNeeded()
        updateToolBarItems()

        if let wkContentClass = NSClassFromString("WKContentView"),
           let contentView = self.webView.scrollView.s1_firstSubview(with: wkContentClass) {
            webView.scrollView.addSubview(topDecorateLine)
            topDecorateLine.snp.makeConstraints { make in
                make.leading.trailing.equalTo(self.webView)
                make.height.equalTo(1.0)
                make.bottom.equalTo(contentView.snp.top).offset(topOffset)
            }

            webView.scrollView.addSubview(bottomDecorateLine)
            bottomDecorateLine.snp.makeConstraints { make in
                make.leading.trailing.equalTo(self.webView)
                make.height.equalTo(1.0)
                make.top.equalTo(contentView.snp.bottom).offset(bottomOffset)
            }

            webView.scrollView.insertSubview(titleLabel, at: 0)
            titleLabel.snp.makeConstraints { make in
                make.bottom.equalTo(contentView.snp.top)
                make.centerX.equalTo(contentView.snp.centerX)
                make.width.equalTo(self.webView.scrollView.snp.width).offset(-24.0)
            }
        } else {
            assert(false, "titleLabel can not layout correctly if WKContentView missing.")
        }

        view.addSubview(refreshHUD)
        refreshHUD.snp.makeConstraints { make in
            make.center.equalTo(self.view)
            make.width.lessThanOrEqualTo(self.view).priority(250.0)
        }

        view.addSubview(hintHUD)
        hintHUD.snp.makeConstraints { make in
            make.centerX.equalTo(self.view.snp.centerX)
            make.bottom.equalTo(self.toolBar.snp.top).offset(-10.0)
            make.width.lessThanOrEqualTo(self.view.snp.width)
        }

        view.layoutIfNeeded()

        refreshCurrentPage(forceUpdate: !finishFirstLoading.value && viewModel.isInLastPage(), scrollType: .restorePosition)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateToolBarItems()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        presentType = .none

        // defer from initializer to here to make sure navigationController exist (i.e. self be added to navigation stack)
        // FIXME: find a way to make sure this only called once. Prefer this not work.
        if let colorPanRecognizer = (self.navigationController as? RootNavigationController)?.colorPanRecognizer {
            webView.scrollView.panGestureRecognizer.require(toFail: colorPanRecognizer)
        }

        didReceivePaletteChangeNotification(nil)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        guard case .none = presentType else {
            return
        }

        saveTopicViewedState(sender: nil)
        S1LogDebug("[ContentVC] View did disappear end")
    }

    @objc func applicationDidEnterBackground() {
        S1LogDebug("[ContentVC] \(self) did enter background begin")
        saveTopicViewedState(sender: nil)
        S1LogDebug("[ContentVC] \(self) did enter background end")
    }
}

// MARK: - Actions
extension ContentViewController {
    private func animateToolbarControl(_ view: UIView?) {
        guard let target = view else { return }
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        UIView.animate(withDuration: 0.08, animations: {
            target.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        }, completion: { _ in
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                usingSpringWithDamping: 0.68,
                initialSpringVelocity: 0.4,
                options: [.allowUserInteraction],
                animations: {
                    target.transform = .identity
                },
                completion: nil
            )
        })
    }

    @objc func back(sender: Any?) {
        if let button = sender as? UIButton {
            animateToolbarControl(button)
        }
        if viewModel.isInFirstPage() {
            _ = navigationController?.popViewController(animated: true)
        } else {
            if sender as? WKWebView != nil {
                scrollType = .pullDownForPrevious
            } else {
                scrollType = .restorePosition
            }
            _hook_preChangeCurrentPage()
            viewModel.currentPage.value -= 1
            fetchContentForCurrentPage(forceUpdate: false)
        }
    }

    @objc func forward(sender: Any?) {
        if let button = sender as? UIButton {
            animateToolbarControl(button)
        }
        switch (viewModel.isInLastPage(), webView.s1_atBottom()) {
        case (true, false):
            webView.s1_scrollToBottom(animated: true)
        case (true, true):
            refreshCurrentPage(forceUpdate: true, scrollType: .restorePosition)
        case (false, _):
            if sender is WKWebView {
                scrollType = .pullUpForNext
            } else {
                scrollType = .restorePosition
            }
            _hook_preChangeCurrentPage()
            viewModel.currentPage.value += 1
            fetchContentForCurrentPage(forceUpdate: false)
        }
    }

    @objc func backLongPressed(gestureRecognizer: UIGestureRecognizer) {
        guard
            gestureRecognizer.state == UIGestureRecognizer.State.began,
            !viewModel.isInFirstPage() else {
            return
        }

        animateToolbarControl(backButton)
        scrollType = .restorePosition
        _hook_preChangeCurrentPage()
        viewModel.currentPage.value = 1
        fetchContentForCurrentPage(forceUpdate: false)
    }

    @objc func forwardLongPressed(gestureRecognizer: UIGestureRecognizer) {
        guard
            gestureRecognizer.state == UIGestureRecognizer.State.began,
            !viewModel.isInLastPage() else {
            return
        }

        animateToolbarControl(forwardButton)
        scrollType = .restorePosition
        _hook_preChangeCurrentPage()
        viewModel.currentPage.value = max(viewModel.totalPages.value, 1)
        fetchContentForCurrentPage(forceUpdate: false)
    }

    @objc func pickPage(sender _: Any?) {
        func generatePageList() -> [String] {
            var pageList = [String]()

            for page in 1 ... max(viewModel.currentPage.value, viewModel.totalPages.value) {
                if viewModel.dataCenter.hasPrecachedFloors(for: Int(truncating: viewModel.topic.topicID), page: page) {
                    pageList.append("✓第 \(page) 页✓")
                } else {
                    pageList.append("第 \(page) 页")
                }
            }

            return pageList
        }

        let pageList = generatePageList()
        let initialSelection = max(0, min(pageList.count - 1, viewModel.currentPage.value - 1))

        let picker = ActionSheetStringPicker(title: "", rows: pageList, initialSelection: initialSelection, doneBlock: { [weak self] _, selectedIndex, _ in
            guard let strongSelf = self else { return }

            if strongSelf.viewModel.currentPage.value == selectedIndex + 1 {
                strongSelf.refreshCurrentPage(forceUpdate: true, scrollType: .restorePosition)
            } else {
                strongSelf.scrollType = .restorePosition
                strongSelf._hook_preChangeCurrentPage()
                strongSelf.viewModel.currentPage.value = selectedIndex + 1
                strongSelf.fetchContentForCurrentPage(forceUpdate: false)
            }
        }, cancel: nil, origin: pageButton)

        picker?.pickerBackgroundColor = AppEnvironment.current.colorManager.colorForKey("content.picker.background")
        picker?.toolbarBackgroundColor = AppEnvironment.current.colorManager.colorForKey("appearance.toolbar.bartint")
        picker?.toolbarButtonsColor = AppEnvironment.current.colorManager.colorForKey("appearance.toolbar.tint")

        let labelParagraphStyle = NSMutableParagraphStyle()
        labelParagraphStyle.alignment = .center
        picker?.pickerTextAttributes = [
            NSAttributedString.Key.paragraphStyle: labelParagraphStyle,
            NSAttributedString.Key.font: UIFont.systemFont(ofSize: 19.0),
            NSAttributedString.Key.foregroundColor: AppEnvironment.current.colorManager.colorForKey("content.picker.text"),
        ]
        picker?.show()
    }

    @objc func forceRefreshPressed(gestureRecognizer: UIGestureRecognizer) {
        guard gestureRecognizer.state == .began else {
            return
        }

        S1LogDebug("[ContentVC] Force refresh pressed")
        refreshCurrentPage(forceUpdate: true, scrollType: .restorePosition)
    }

    @objc func action(sender _: Any?) {
        let moreActionSheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)

        // Reply Action
        moreActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.ActionSheet.Reply", comment: "Reply"), style: .default, handler: { [weak self] _ in
            guard let strongSelf = self else { return }

            guard AppEnvironment.current.settings.currentUsername.value != nil else {
                AppEnvironment.current.eventTracker.logEvent("Click Reply", attributes: [
                    "type": "ReplyTopic",
                    "source": "Content",
                    "result": "Failed",
                ])

                let loginViewController = LoginViewController(nibName: nil, bundle: nil)
                strongSelf.present(loginViewController, animated: true, completion: nil)
                return
            }

            guard strongSelf.viewModel.topic.fID != nil, strongSelf.viewModel.topic.formhash != nil else {
                AppEnvironment.current.eventTracker.logEvent("Click Reply", attributes: [
                    "type": "ReplyTopic",
                    "source": "Content",
                    "result": "Failed",
                ])
                strongSelf._alertRefresh()
                return
            }

            AppEnvironment.current.eventTracker.logEvent("Click Reply", attributes: [
                "type": "ReplyTopic",
                "source": "Content",
                "result": "Succeeded",
            ])

            strongSelf._presentReplyView(toFloor: nil)
        }))

        if let currentUsername = AppEnvironment.current.settings.currentUsername.value,
           !currentUsername.isEmpty,
           viewModel.topic.authorUserName == currentUsername,
           let firstFloor = viewModel.dataCenter.cachedFloors(for: viewModel.topic.topicID.intValue, page: 1)?.first {
            moreActionSheet.addAction(UIAlertAction(title: "编辑主楼", style: .default, handler: { [weak self] _ in
                self?._presentEditPostView(for: firstFloor)
            }))
        }

        if !shouldPresentingFavoriteButtonOnToolBar() {
            // Favorite Action
            let isFavorite = viewModel.topic.favorite?.boolValue ?? false
            let title = isFavorite ? NSLocalizedString("ContentViewController.ActionSheet.CancelFavorite", comment: "Cancel Favorite") : NSLocalizedString("ContentViewController.ActionSheet.Favorite", comment: "Favorite")
            moreActionSheet.addAction(UIAlertAction(title: title, style: .default, handler: { [weak self] _ in
                guard let strongSelf = self else { return }
                strongSelf.viewModel.toggleFavorite()
                let message = strongSelf.viewModel.topic.favorite?.boolValue ?? false ? NSLocalizedString("ContentViewController.ActionSheet.Favorite", comment: "Favorite") : NSLocalizedString("ContentViewController.ActionSheet.CancelFavorite", comment: "Cancel Favorite")
                strongSelf.hintHUD.show(message: message)
                strongSelf.hintHUD.hide(delay: 0.5)
            }))
        }

        // Share Action
        moreActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.ActionSheet.Share", comment: "Share"), style: .default, handler: { [weak self] _ in
            guard let strongSelf = self else { return }

            let rect = mutate(strongSelf.view.bounds) { (value: inout CGRect) in
                value.origin.y += 20.0
                value.size.height -= 20.0
            }

            var items: [Any] = [
                ContentTextActivityItemProvider(
                    title: strongSelf.viewModel.topic.title ?? "",
                    urlString: strongSelf.viewModel.correspondingWebPageURL()?.absoluteString ?? ""
                )
            ]

            if !AppEnvironment.current.settings.shareWithoutImage.value {
                items.append(ContentImageActivityItemProvider(
                    view: strongSelf.view,
                    cropTo: rect
                ))
            }

            let activityController = UIActivityViewController(activityItems: items, applicationActivities: nil)
            activityController.popoverPresentationController?.barButtonItem = strongSelf.actionBarButtonItem

            AppEnvironment.current.eventTracker.logEvent("Share", attributes: [
                "object": "Topic",
                "source": "Content",
            ])
            strongSelf.present(activityController, animated: true, completion: nil)
        }))

        // Copy Link
        moreActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.ActionSheet.CopyLink", comment: "Copy Link"), style: .default, handler: { [weak self] _ in
            guard let strongSelf = self else { return }
            if let urlString = strongSelf.viewModel.correspondingWebPageURL()?.absoluteString {
                UIPasteboard.general.string = urlString
                strongSelf.hintHUD.show(message: NSLocalizedString("ContentViewController.ActionSheet.CopyLink", comment: "Copy Link"))
                strongSelf.hintHUD.hide(delay: 0.3)
            } else {
                S1LogWarn("[ContentVC] can not generate corresponding web page url.")
            }
        }))

        // Origin Page Action
        moreActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.ActionSheet.OriginPage", comment: "Origin"), style: .default, handler: { [weak self] _ in
            guard let strongSelf = self else { return }
            if let urlToOpen = strongSelf.viewModel.correspondingWebPageURL() {
                let webViewController = WebViewController(URL: urlToOpen)
                strongSelf.present(webViewController, animated: true, completion: nil)
            } else {
                S1LogWarn("[ContentVC] can not generate corresponding web page url.")
            }
        }))

        // Cancel Action
        moreActionSheet.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.ActionSheet.Cancel", comment: "Cancel"), style: .cancel, handler: nil))

        moreActionSheet.popoverPresentationController?.barButtonItem = actionBarButtonItem
        present(moreActionSheet, animated: true, completion: nil)
    }

    private func actionButtonTapped(for floorID: Int) {
        guard let floor = viewModel.searchFloorInCache(floorID) else {
            return
        }

        let settings = AppEnvironment.current.settings

        let replyFloorBlock = { [weak self] in
            guard let strongSelf = self else { return }
            guard strongSelf.viewModel.topic.formhash != nil && strongSelf.viewModel.topic.fID != nil else {
                AppEnvironment.current.eventTracker.logEvent("Click Reply", attributes: [
                    "type": "ReplyFloor",
                    "source": "Content",
                    "result": "Failed",
                ])
                strongSelf._alertRefresh()
                return
            }

            guard settings.currentUsername.value != nil else {
                AppEnvironment.current.eventTracker.logEvent("Click Reply", attributes: [
                    "type": "ReplyFloor",
                    "source": "Content",
                    "result": "Failed",
                ])
                let loginViewController = LoginViewController(nibName: nil, bundle: nil)
                strongSelf.present(loginViewController, animated: true, completion: nil)
                return
            }

            AppEnvironment.current.eventTracker.logEvent("Click Reply", attributes: [
                "type": "ReplyFloor",
                "source": "Content",
                "result": "Succeeded",
            ])
            strongSelf._presentReplyView(toFloor: floor)
        }

        if settings.reverseAction.value {
            replyFloorBlock()
            return
        }

        S1LogDebug("[ContentVC] Action for \(floor)")
        let floorActionController = UIAlertController(
            title: nil,
            message: nil,
            preferredStyle: .actionSheet
        )

        floorActionController.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.FloorActionSheet.Report", comment: ""), style: .destructive, handler: { [weak self] _ in
            guard let strongSelf = self else { return }
            guard strongSelf.viewModel.topic.formhash != nil && strongSelf.viewModel.topic.fID != nil else {
                AppEnvironment.current.eventTracker.logEvent("Click Report", attributes: [
                    "source": "Content",
                    "result": "Failed",
                ])
                strongSelf._alertRefresh()
                return
            }

            guard AppEnvironment.current.settings.currentUsername.value != nil else {
                AppEnvironment.current.eventTracker.logEvent("Click Report", attributes: [
                    "source": "Content",
                    "result": "Failed",
                ])
                let loginViewController = LoginViewController(nibName: nil, bundle: nil)
                strongSelf.present(loginViewController, animated: true, completion: nil)
                return
            }

            AppEnvironment.current.eventTracker.logEvent("Click Report", attributes: [
                "source": "Content",
                "result": "Succeeded",
            ])
            strongSelf.presentType = .report
            let reportViewModel = strongSelf.viewModel.reportComposeViewModel(floor: floor)
            let reportComposeViewController = ReportComposeViewController(viewModel: reportViewModel)
            strongSelf.present(UINavigationController(rootViewController: reportComposeViewController), animated: true, completion: nil)
        }))

        floorActionController.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.FloorActionSheet.Reply", comment: ""), style: .default, handler: { _ in
            replyFloorBlock()
        }))

        if let currentUsername = settings.currentUsername.value,
           !currentUsername.isEmpty,
           floor.author.name == currentUsername {
            floorActionController.addAction(UIAlertAction(title: floor.isMainPost ? "编辑主楼" : "编辑", style: .default, handler: { [weak self] _ in
                guard let strongSelf = self else { return }
                guard strongSelf.viewModel.topic.fID != nil else {
                    strongSelf._alertRefresh()
                    return
                }
                strongSelf._presentEditPostView(for: floor)
            }))
        }

        #if DEBUG
        floorActionController.addAction(UIAlertAction(title: "Inspect Raw Content", style: .default, handler: { _ in
            S1LogDebug("Raw Content: \n\(floor.content)")
        }))
        #endif

        floorActionController.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.FloorActionSheet.Cancel", comment: ""), style: .cancel, handler: nil))

        if let popover = floorActionController.popoverPresentationController {
            popover.delegate = self
            DispatchQueue.main.async { [weak self] in
                guard let strongSelf = self else { return }
                popover.sourceView = strongSelf.webView
                strongSelf.webView.s1_positionOfElement(with: "\(floorID)-action") { [weak self] (rect) in
                    guard let strongSelf = self else { return }
                    popover.sourceRect = rect ?? CGRect(origin: strongSelf.webView.center, size: .zero)
                    strongSelf.present(floorActionController, animated: true, completion: nil)
                }
            }
        } else {
            present(floorActionController, animated: true, completion: nil)
        }
    }

    func _alertRefresh() {
        let refreshAlertController = UIAlertController(
            title: "缺少必要的信息",
            message: "请长按页码刷新当前页面",
            preferredStyle: .alert
        )

        refreshAlertController.addAction(UIAlertAction(
            title: "好",
            style: .cancel,
            handler: nil
        ))

        present(refreshAlertController, animated: true, completion: nil)
    }

    func saveTopicViewedState(sender _: Any?) {
        if finishFirstLoading.value {
            viewModel.saveTopicViewedState(lastViewedPosition: Double(webView.scrollView.contentOffset.y))
        } else {
            viewModel.saveTopicViewedState(lastViewedPosition: nil)
        }
    }

    override func didReceivePaletteChangeNotification(_ notification: Notification?) {
        // Color
        view.backgroundColor = AppEnvironment.current.colorManager.colorForKey("content.background")
        webView.backgroundColor = AppEnvironment.current.colorManager.colorForKey("content.webview.background")
        webView.scrollView.indicatorStyle = AppEnvironment.current.colorManager.isDarkTheme() ? .white : .default
        topDecorateLine.backgroundColor = AppEnvironment.current.colorManager.colorForKey("content.decoration.line")
        bottomDecorateLine.backgroundColor = AppEnvironment.current.colorManager.colorForKey("content.decoration.line")
        if let title = self.viewModel.topic.title, title != "" {
            titleLabel.textColor = AppEnvironment.current.colorManager.colorForKey("content.titlelabel.text.normal")
        } else {
            titleLabel.textColor = AppEnvironment.current.colorManager.colorForKey("content.titlelabel.text.disable")
        }
        pageButton.setTitleColor(AppEnvironment.current.colorManager.colorForKey("content.pagebutton.text"), for: .normal)
        toolBar.barTintColor = AppEnvironment.current.colorManager.colorForKey("appearance.toolbar.bartint")
        toolBar.tintColor = AppEnvironment.current.colorManager.colorForKey("appearance.toolbar.tint")

        setNeedsStatusBarAppearanceUpdate()

        if notification != nil {
            saveViewPositionForCurrentPage()
            refreshCurrentPage(forceUpdate: false, scrollType: .restorePosition)
        }
    }

    @objc func didReceiveFloorCachedNotification(_ notification: Notification?) {
        guard
            let topicID = notification?.userInfo?["topicID"] as? NSNumber,
            let page = notification?.userInfo?["page"] as? NSNumber,
            viewModel.topic.topicID.intValue == topicID.intValue,
            page.intValue - Int(viewModel.currentPage.value) == 1 else {
            return
        }

        updateToolBar()
    }

    @objc func didReceiveUserBlockStatusDidChangedNotification(_: Notification?) {
        refreshCurrentPage(forceUpdate: false, scrollType: .restorePosition)
    }

    @objc func didReceiveReplyDidPostedNotification(_ notification: Notification) {
        guard
            let topicID = notification.userInfo?["topicID"] as? NSNumber,
            viewModel.topic.topicID.isEqual(to: topicID)
        else {
            return
        }

        self.replyDraft = nil

        if viewModel.isInLastPage() {
            refreshCurrentPage(forceUpdate: true, scrollType: .toBottom)
        }
    }
}

// MARK: -
// MARK: WKNavigationDelegate
extension ContentViewController: WKNavigationDelegate {
    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        S1LogInfo("[ContentVC] webViewDidFinishLoad")
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) {
        S1LogWarn("[ContentVC] webview failed to load with error: \(error)")
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        S1LogError("[ContentVC] webViewWebContentProcessDidTerminate")
        refreshCurrentPage(forceUpdate: !finishFirstLoading.value && viewModel.isInLastPage(), scrollType: .restorePosition)
    }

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

        S1LogDebug("[ContentVC] Intercepted link tap: \(url.absoluteString)")
        handleTappedURL(url)
        decisionHandler(.cancel)
    }
}

extension ContentViewController: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Discuz quote links carry target="_blank", which triggers createWebViewWith when targetFrame == nil.
        if let url = navigationAction.request.url {
            S1LogDebug("[ContentVC] Intercepted target=_blank link: \(url.absoluteString)")
            handleTappedURL(url)
        }
        return nil
    }
}

private extension ContentViewController {
    func handleTappedURL(_ url: URL) {
        // Image URL opened in image Viewer
        let pathExt = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "gif", "png", "webp"].contains(pathExt) {
            AppEnvironment.current.eventTracker.logEvent("Inspect Image", attributes: [
                "type": "Hijack",
                "source": "Content",
            ])
            showImageViewController(transitionSource: .offScreen, imageURL: url)
            return
        }

        if let forumURL = AppEnvironment.current.serverAddress.resolveForumURL(from: url) {
            let queries = Parser.extractQuerys(from: forumURL.absoluteString)
            let isFindPost = queries["mod"] == "redirect" || queries["goto"] == "findpost"

            if isFindPost, let pidString = queries["pid"], let pid = Int(pidString) {
                let targetTIDString = queries["ptid"] ?? queries["tid"]
                if let targetTIDString = targetTIDString,
                   let targetTID = Int(targetTIDString),
                   targetTID == viewModel.topic.topicID.intValue {
                    AppEnvironment.current.eventTracker.logEvent("Open Quote Link", attributes: [
                        "source": "Content",
                    ])
                    showQuoteFloorViewController(quoteLinkURL: forumURL.absoluteString, centerFloorID: pid)
                    return
                }

                // Cross-thread findpost link: resolve in-app instead of opening Safari.
                hintHUD.showLoadingIndicator()
                AppEnvironment.current.apiService.findPost(with: forumURL.absoluteString) { [weak self] result in
                    guard let strongSelf = self else { return }
                    DispatchQueue.main.async {
                        switch result {
                        case let .success(resolvedTopic):
                            strongSelf.hintHUD.hide(delay: 0.0)
                            if resolvedTopic.topicID.intValue == strongSelf.viewModel.topic.topicID.intValue {
                                strongSelf.showQuoteFloorViewController(quoteLinkURL: forumURL.absoluteString, centerFloorID: pid)
                            } else {
                                let merged = S1Topic.mergedWithTraced(resolvedTopic, convertWebPageToAppPage: true)
                                strongSelf.showContentViewController(topic: merged)
                            }
                        case let .failure(error):
                            strongSelf.hintHUD.show(message: "无法打开引用帖子：\(error.localizedDescription)")
                            strongSelf.hintHUD.hide(delay: 2.0)
                        }
                    }
                }
                return
            }

            // Open as S1 topic
            if let topic = Parser.extractTopic(from: forumURL.absoluteString) {
                // TODO: Make this logic easy to understand.
                var topic = topic
                if let tracedTopic = viewModel.dataCenter.traced(topicID: topic.topicID.intValue) {
                    let lastViewedPage = topic.lastViewedPage
                    topic = tracedTopic.copy() as! S1Topic
                    if lastViewedPage != nil {
                        topic.lastViewedPage = lastViewedPage
                    }
                }

                AppEnvironment.current.eventTracker.logEvent("Open Topic Link", attributes: [
                    "source": "Content",
                ])
                showContentViewController(topic: topic)
                return
            }
        }

        // Fallback Open link
        let alertViewController = UIAlertController(title: NSLocalizedString("ContentViewController.WebView.OpenLinkAlert.Title", comment: ""), message: url.absoluteString, preferredStyle: .alert)
        alertViewController.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.WebView.OpenLinkAlert.Cancel", comment: ""), style: .cancel, handler: nil))
        alertViewController.addAction(UIAlertAction(title: NSLocalizedString("ContentViewController.WebView.OpenLinkAlert.Open", comment: ""), style: .default, handler: { _ in
            S1LogInfo("[ContentVC] Open in Safari: \(url)")

            UIApplication.shared.open(url, options: [:], completionHandler: { (success) in
                if !success {
                    S1LogWarn("Failed to open url: \(url)")
                }
            })
        }))

        present(alertViewController, animated: true, completion: nil)

        S1LogWarn("No case match for url: \(url), fallback to asking for open link.")
    }
}

// MARK: - WebViewEventDelegate
extension ContentViewController: WebViewEventDelegate {
    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, readyWith _: [String: Any]) {
        webPageReadyForAutomaticScrolling.value = true
    }

    func generalScriptMessageHandlerTouchEvent(_: GeneralScriptMessageHandler) {
        let appDelegate = UIApplication.shared.delegate as! AppDelegate
        let currentColorPanGestureState = appDelegate.rootNavigationController?.colorPanRecognizer.state ?? .possible

        let shouldIgnoreTouchEvent = currentColorPanGestureState == .began || currentColorPanGestureState == .changed
        if webPageDidFinishFirstAutomaticScrolling && webPageAutomaticScrollingEnabled && !shouldIgnoreTouchEvent {
            S1LogInfo("[ContentVC] User Touch detected. Stop tracking scroll type: \(scrollType)")
            webPageAutomaticScrollingEnabled = false
            webView.scrollView.s1_ignoringContentOffsetChangedToZero = false
            webView.scrollView.alpha = 1.0
        }
    }

    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, actionButtonTappedFor floorID: Int) {
        actionButtonTapped(for: floorID)
    }

    func generalScriptMessageHandler(_: GeneralScriptMessageHandler, votePollWith optionIDs: [String]) {
        guard !optionIDs.isEmpty else {
            hintHUD.show(message: "请先选择至少一个投票选项")
            hintHUD.hide(delay: 1.5)
            return
        }

        hintHUD.showLoadingIndicator()
        viewModel.votePoll(optionIDs: optionIDs) { [weak self] result in
            guard let strongSelf = self else { return }
            DispatchQueue.main.async {
                switch result {
                case .success:
                    strongSelf.hintHUD.show(message: "投票成功")
                    strongSelf.hintHUD.hide(delay: 1.5)
                    strongSelf.viewModel.dataCenter.removePrecachedFloors(for: strongSelf.viewModel.topic, with: 1)
                    strongSelf.refreshCurrentPage(forceUpdate: true, scrollType: .restorePosition)
                case let .failure(error):
                    strongSelf.hintHUD.show(message: error.localizedDescription)
                    strongSelf.hintHUD.hide(delay: 2.2)
                    let resetScript = "var btns = document.querySelectorAll('.s1-poll-submit'); for (var i = 0; i < btns.length; i++) { btns[i].classList.remove('disabled'); btns[i].textContent = '提交投票'; }"
                    strongSelf.webView.evaluateJavaScript(resetScript, completionHandler: nil)
                }
            }
        }
    }
}

extension ContentViewController {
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

// MARK: - JTSImageViewControllerInteractionsDelegate
extension ContentViewController: JTSImageViewControllerInteractionsDelegate {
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
extension ContentViewController: JTSImageViewControllerOptionsDelegate {
    func alphaForBackgroundDimmingOverlay(inImageViewer _: JTSImageViewController!) -> CGFloat {
        return 0.3
    }
}

// MARK: - PullToActionDelagete
extension ContentViewController: PullToActionDelagete {

    // To fix bug in WKWebView
    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollView.decelerationRate = UIScrollView.DecelerationRate.normal
    }

    public func scrollViewDidEndDraggingOutsideTopBound(with offset: CGFloat) {
        guard
            offset < topOffset,
            finishFirstLoading.value,
            !viewModel.isInFirstPage() else {
            return
        }

        var currentContentOffset = webView.scrollView.contentOffset
        //        currentContentOffset.y = -self.webView.bounds.height
        currentContentOffset.y -= webView.bounds.height / 2

        // DIRTYHACK: delay 0.01 second to avoid animation to overrided by other animation setted by iOS
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            UIView.animate(withDuration: 0.15, delay: 0.0, options: .curveEaseIn, animations: { [weak self] in
                guard let strongSelf = self else { return }
                strongSelf.webView.scrollView.setContentOffset(currentContentOffset, animated: false)
                strongSelf.webView.scrollView.alpha = 0.0
            }, completion: { [weak self] _ in
                guard let strongSelf = self else { return }
                strongSelf.back(sender: strongSelf.webView)
            })
        }
    }

    public func scrollViewDidEndDraggingOutsideBottomBound(with offset: CGFloat) {
        guard
            offset > bottomOffset,
            finishFirstLoading.value else {
            return
        }

        guard !viewModel.isInLastPage() else {
            // Only refresh triggered in last page
            forward(sender: nil)
            return
        }

        var currentContentOffset = webView.scrollView.contentOffset
        //        currentContentOffset.y = self.webView.scrollView.contentSize.height
        currentContentOffset.y += webView.bounds.height / 2

        // DIRTYHACK: delay 0.01 second to avoid animation to overrided by other animation setted by iOS
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            UIView.animate(withDuration: 0.15, delay: 0.0, options: .curveEaseIn, animations: { [weak self] in
                guard let strongSelf = self else { return }
                strongSelf.webView.scrollView.setContentOffset(currentContentOffset, animated: false)
                strongSelf.webView.scrollView.alpha = 0.0
            }, completion: { [weak self] _ in
                guard let strongSelf = self else { return }
                strongSelf.forward(sender: strongSelf.webView)
            })
        }
    }

    public func scrollViewContentSizeDidChange(_ contentSize: CGSize) {
        _updateDecorationLines(contentSize: contentSize)
        webPageCurrentContentHeight.value = CGFloat(contentSize.height)
    }

    public func scrollViewContentOffsetProgress(_ progress: [String: Double]) {
        guard finishFirstLoading.value else {
            if viewModel.isInLastPage() {
                forwardButtonState = .refresh(rotateAngle: 0.0)
            }
            // back state set depend on cache info
            return
        }

        // Process for bottom offset
        if let bottomProgress = progress["bottom"] {
            if viewModel.isInLastPage() {
                if bottomProgress >= 0 {
                    forwardButtonState = .refresh(rotateAngle: bottomProgress)
                } else {
                    forwardButtonState = .forward(rotateAngle: 1.0)
                }
            } else {
                forwardButtonState = .forward(rotateAngle: bottomProgress.aibo_clamped(to: 0.0...1.0))
            }
        }

        // Process for top offset
        if let topProgress = progress["top"] {
            if viewModel.isInFirstPage() {
                backButtonState = .back(rotateAngle: 0.0)
            } else {
                backButtonState = .back(rotateAngle: topProgress.aibo_clamped(to: 0.0...1.0))
            }
        }
    }
}

// MARK: - UIPopoverPresentationControllerDelegate
extension ContentViewController: UIPopoverPresentationControllerDelegate {
    func popoverPresentationController(_: UIPopoverPresentationController, willRepositionPopoverTo _: UnsafeMutablePointer<CGRect>, in _: AutoreleasingUnsafeMutablePointer<UIView>) {
        // TODO: find a solution.
        //        guard case .action(let floorID) = presentType else { return }
        //        DispatchQueue.global(qos: .default).async { [weak self] in
        //            guard let strongSelf = self else { return }
        //            rect.pointee = strongSelf.webView.s1_positionOfElement(with: "\(floorID)-action")
        //        }
    }
}

// MARK: - ReplyViewControllerDraftDelegate
extension ContentViewController: ReplyViewControllerDraftDelegate {
    func replyViewController(_ replyViewController: ReplyViewController, didCancelledWith draft: NSAttributedString) {
        self.replyDraft = draft
    }

    func replyViewControllerDidFailed(with draft: NSAttributedString) {
        self.replyDraft = draft
    }
}

// MARK: - Layout & Style
extension ContentViewController {
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        S1LogDebug("viewWillTransitionToSize: \(size)")

        var frame = view.frame
        frame.size = size
        view.frame = frame

        // Update Toolbar Layout
        updateToolBarItems(forWidth: size.width)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return AppEnvironment.current.colorManager.isDarkTheme() ? .lightContent : .default
    }
}

// MARK: - NSUserActivity (aspect)
extension ContentViewController {
    private func _setupActivity() {
        DispatchQueue.global().async { [weak self] in
            guard let strongSelf = self else { return }
            let activity = NSUserActivity(activityType: "Stage1st.view-topic")
            activity.title = strongSelf.viewModel.activityTitle()
            activity.userInfo = strongSelf.viewModel.activityUserInfo()
            activity.webpageURL = strongSelf.viewModel.correspondingWebPageURL()
            activity.isEligibleForSearch = true
            activity.requiredUserInfoKeys = Set(["topicID"])

            DispatchQueue.main.async(execute: {
                guard let strongSelf = self else { return }
                strongSelf.userActivity = activity
            })
        }
    }

    public override func updateUserActivityState(_ activity: NSUserActivity) {
        S1LogDebug("[ContentVC] Hand Off Activity Updated")
        activity.userInfo = viewModel.activityUserInfo()
        activity.webpageURL = viewModel.correspondingWebPageURL() as URL?
    }
}

// MARK: - Main Function
private extension ContentViewController {
    func fetchContentForCurrentPage(forceUpdate: Bool) {
        func _showHud() {
            refreshHUD.showLoadingIndicator()
        }

        updateToolBar()

        userActivity?.needsSave = true

        // remove cache for last page
        if forceUpdate {
            viewModel.dataCenter.removePrecachedFloors(for: viewModel.topic, with: Int(viewModel.currentPage.value))
        }

        // Set up HUD
        if !viewModel.hasValidPrecachedCurrentPage() {
            // only show hud when no cached floors
            S1LogVerbose("[ContentVC] check precache: not hit. shows HUD")
            _showHud()
        } else {
            S1LogVerbose("[ContentVC] check precache: hit.")
        }

        viewModel.currentContentPage { [weak self] result in
            guard let strongSelf = self else { return }

            switch result {
            case let .success(contents):
                S1LogInfo("[ContentVC] page finish fetching.")
                strongSelf.updateToolBar() /// TODO: Is it still necessary?

                if strongSelf.finishFirstLoading.value {
                    strongSelf.saveViewPositionForPreviousPage()
                }
                strongSelf.finishFirstLoading.value = true
                strongSelf.webView.loadHTMLString(contents, baseURL: strongSelf.viewModel.pageBaseURL())

                // Prepare next page
                if (!strongSelf.viewModel.isInLastPage()) && AppEnvironment.current.settings.precacheNextPage.value {
                    strongSelf.viewModel.dataCenter.precacheFloors(for: strongSelf.viewModel.topic, with: Int(strongSelf.viewModel.currentPage.value) + 1, shouldUpdate: false)
                }

                // Dismiss HUD if exist
                DispatchQueue.main.async { [weak self] in
                    guard let strongSelf = self else { return }
                    strongSelf.refreshHUD.hide(delay: 0.3)
                }

            case let .failure(error):
                strongSelf.webView.scrollView.alpha = 1.0
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    S1LogDebug("[ContentVC] request cancelled.")
                    // TODO:
                    //            if (strongSelf.refreshHUD != nil) {
                    //                [strongSelf.refreshHUD hideWithDelay:0.3];
                    //            }
                } else if case let DiscuzError.serverError(message) = error {
                    S1LogInfo("Permission denied with message: \(error)")
                    strongSelf.refreshHUD.show(message: message)
                    strongSelf.refreshHUD.hide(delay: 3.0)
                } else if case AFError.responseSerializationFailed(.decodingFailed(let decodingError)) = error {
                    S1LogWarn("Decoding Error: \(error)")
                    strongSelf.recordDecodeError(decodingError: decodingError)
                    strongSelf.refreshHUD.showRefresh { [weak self] in
                        guard let strongSelf = self else { return }
                        strongSelf.refreshCurrentPage(forceUpdate: true, scrollType: strongSelf.scrollType)
                    }
                } else {
                    S1LogWarn("Fetch failed with error: \(error)")
                    strongSelf.refreshHUD.showRefresh { [weak self] in
                        guard let strongSelf = self else { return }
                        strongSelf.refreshCurrentPage(forceUpdate: true, scrollType: strongSelf.scrollType)
                    }
                }
            }
        }
    }

    func recordDecodeError(decodingError: Error) {
        if
            let cocoaError = decodingError as? CocoaError,
            cocoaError.code == .coderValueNotFound,
            let description = cocoaError.userInfo["NSDebugDescription"] as? String,
            description.hasPrefix(#"No value associated with key CodingKeys(stringValue: "tid""#)
        {
            return
        }
        AppEnvironment.current.eventTracker.recordError(decodingError, withAdditionalUserInfo: [
            "topicID": viewModel.topic.topicID,
            "page": viewModel.currentPage.value
        ])
    }

    func _presentReplyView(toFloor floor: Floor?) {
        func target(for floor: Floor?) -> ReplyViewModel.ReplyTarget {
            if let floor = floor {
                return .floor(floor, page: viewModel.currentPage.value)
            } else {
                return .topic
            }
        }

        let replyViewModel = ReplyViewModel(
            topic: viewModel.topic,
            target: target(for: floor)
        )

        let replyViewController = ReplyViewController(viewModel: replyViewModel)
        replyViewController.draftDelegate = self
        replyViewController.textView.attributedText = self.replyDraft ?? NSAttributedString()

        present(replyViewController, animated: true, completion: nil)
    }

    func _presentEditPostView(for floor: Floor) {
        let editVC = EditPostViewController(topic: viewModel.topic, floor: floor) { [weak self] in
            guard let self = self else { return }
            if floor.isMainPost {
                self.viewModel.dataCenter.removePrecachedFloors(for: self.viewModel.topic, with: 1)
            }
            self.refreshCurrentPage(forceUpdate: true, scrollType: .restorePosition)
        }
        let nav = UINavigationController(rootViewController: editVC)
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true, completion: nil)
    }
}

// MARK: Helper
private extension ContentViewController {

    func _hook_preChangeCurrentPage() {
        S1LogDebug("[webView] pre change current page")

        viewModel.cancelRequest()

        webPageReadyForAutomaticScrolling.value = false
        webPageDidFinishFirstAutomaticScrolling = false
        webPageAutomaticScrollingEnabled = true
        webView.scrollView.s1_ignoringContentOffsetChangedToZero = false
        pullToActionController.filterDuplicatedSizeEvent = false
    }

    func _hook_didFinishBasicPageLoad(for webView: WKWebView) {
        func changeOffsetIfNeeded(to offset: CGFloat) {
            if abs(webView.scrollView.contentOffset.y - offset) > 0.01 {
                let originalOption = webView.scrollView.s1_ignoringContentOffsetChangedToZero
                webView.scrollView.s1_ignoringContentOffsetChangedToZero = false
                webView.scrollView.setContentOffset(CGPoint(x: webView.scrollView.contentOffset.x, y: offset), animated: false)
                webView.scrollView.s1_ignoringContentOffsetChangedToZero = originalOption
                webView.scrollView.flashScrollIndicators()
            }
        }

        S1LogDebug("[webView] basic page loaded with scrollType \(scrollType) firstAnimationSkipped: \(webPageDidFinishFirstAutomaticScrolling)")
        let maxOffset = max(0.0, webView.scrollView.contentSize.height - webView.scrollView.bounds.height)

        switch scrollType {
        case .pullUpForNext:
            if webPageDidFinishFirstAutomaticScrolling {
                changeOffsetIfNeeded(to: 0.0)
                return
            }

            // Set position
            webView.scrollView.setContentOffset(CGPoint(x: webView.scrollView.contentOffset.x, y: -webView.bounds.height), animated: false)
            // Animated scroll
            UIView.animate(withDuration: 0.15, delay: 0.0, options: .curveEaseOut, animations: {
                webView.scrollView.setContentOffset(CGPoint(x: webView.scrollView.contentOffset.x, y: 0.0), animated: false)
                webView.scrollView.s1_ignoringContentOffsetChangedToZero = true
                webView.scrollView.alpha = 1.0
            }, completion: { _ in
                webView.scrollView.s1_ignoringContentOffsetChangedToZero = false
                webView.scrollView.flashScrollIndicators()
            })
        case .pullDownForPrevious:
            if webPageDidFinishFirstAutomaticScrolling {
                changeOffsetIfNeeded(to: maxOffset)
                return
            }

            // Set position
            webView.scrollView.setContentOffset(CGPoint(x: webView.scrollView.contentOffset.x, y: webView.scrollView.contentSize.height), animated: false)
            // Animated scroll
            UIView.animate(withDuration: 0.15, delay: 0.0, options: .curveEaseOut, animations: {
                webView.scrollView.setContentOffset(CGPoint(x: webView.scrollView.contentOffset.x, y: maxOffset), animated: false)
                webView.scrollView.s1_ignoringContentOffsetChangedToZero = true
                webView.scrollView.alpha = 1.0
            }, completion: { _ in
                webView.scrollView.s1_ignoringContentOffsetChangedToZero = false
                webView.scrollView.flashScrollIndicators()
            })
        case .toBottom:
            webView.scrollView.alpha = 1.0
            if webPageDidFinishFirstAutomaticScrolling {
                changeOffsetIfNeeded(to: maxOffset)
                return
            }

            webView.evaluateJavaScript("$('html, body').animate({ scrollTop: $(document).height()}, 300);", completionHandler: nil)
        case .restorePosition:
            webView.scrollView.alpha = 1.0
            if let tag = viewModel.topic.locateFloorIDTag, !tag.isEmpty {
                viewModel.topic.locateFloorIDTag = nil
                let safeTag = tag.replacingOccurrences(of: "'", with: "")
                let js = """
                (function() {
                    var el = document.getElementById('\(safeTag)');
                    if (el) {
                        el.scrollIntoView({ behavior: 'auto', block: 'start' });
                        el.style.outline = '2px solid #d48806';
                    } else {
                        window.location.hash = '#\(safeTag)';
                    }
                })();
                """
                webView.evaluateJavaScript(js, completionHandler: nil)
            } else {
                // Restore last view position from cached position in this view controller.
                webView.scrollView.s1_ignoringContentOffsetChangedToZero = true
                if let positionForPage = viewModel.cachedOffsetForCurrentPage()?.aibo_clamped(to: 0.0...maxOffset) {
                    S1LogInfo("[ContentVC] Trying to restore position of \(positionForPage)")

                    changeOffsetIfNeeded(to: positionForPage)
                } else {
                    changeOffsetIfNeeded(to: 0.0)
                }
            }
        }

        webPageDidFinishFirstAutomaticScrolling = true
        // FIXME: scroll type should turn back to restore position when other event occured.
    }

    // MARK: Helper (Misc)
    func updateToolBar() {
        forwardButton.setImage(viewModel.forwardButtonImage(), for: .normal)
        backButton.setImage(viewModel.backwardButtonImage(), for: .normal)
    }

    func updateToolBarItems(forWidth width: CGFloat? = nil) {
        let shouldShowFavorite = (width ?? view.bounds.width) > 320.0 + 1.0
        guard isShowingOptionalToolBarItems != shouldShowFavorite else {
            return
        }
        isShowingOptionalToolBarItems = shouldShowFavorite
        if shouldShowFavorite {
            toolBar.setItems(basicToolBarItems + optionalToolBarItems + [actionBarButtonItem], animated: false)
        } else {
            toolBar.setItems(basicToolBarItems + [actionBarButtonItem], animated: false)
        }
        updatePageButtonTitle()
    }

    func updatePageButtonTitle() {
        let applyUpdate = { [weak self] in
            guard let self = self else { return }
            let title = self.viewModel.pageButtonString()
            let font = self.pageButton.titleLabel?.font ?? UIFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .medium)
            let measuredWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
            let targetWidth = max(68.0, measuredWidth + 16.0)
            self.pageButtonWidthConstraint?.constant = targetWidth
            UIView.performWithoutAnimation {
                self.pageButton.setTitle(title, for: .normal)
                self.pageButton.invalidateIntrinsicContentSize()
                self.pageButton.layoutIfNeeded()
                self.toolBar.setNeedsLayout()
                if self.toolBar.window != nil {
                    self.toolBar.layoutIfNeeded()
                }
            }
        }
        if Thread.isMainThread {
            applyUpdate()
        } else {
            DispatchQueue.main.async(execute: applyUpdate)
        }
    }

    func _updateDecorationLines(contentSize _: CGSize) {
        topDecorateLine.isHidden = viewModel.isInFirstPage() || !finishFirstLoading.value
        bottomDecorateLine.isHidden = !finishFirstLoading.value
    }

    func saveViewPositionForCurrentPage() {
        let currentOffsetY = webView.scrollView.contentOffset.y

        viewModel.cacheOffsetForCurrentPage(currentOffsetY)
    }

    func saveViewPositionForPreviousPage() {
        let currentOffsetY = webView.scrollView.contentOffset.y

        viewModel.cacheOffsetForPreviousPage(currentOffsetY)
    }

    func shouldPresentingFavoriteButtonOnToolBar() -> Bool {
        return view.bounds.width > 320.0 + 1.0
    }

    func refreshCurrentPage(forceUpdate: Bool, scrollType: ScrollType) {
        viewModel.cancelRequest() // ???: Maybe remove this?
        self.scrollType = scrollType
        _hook_preChangeCurrentPage()
        viewModel.currentPage.value = viewModel.currentPage.value
        fetchContentForCurrentPage(forceUpdate: forceUpdate)
    }

    func updateBackButtonAppearance(_ oldValue: BackButtonState) {
        switch (backButtonState, oldValue) {
        case let (.back(rotateAngle), .back(oldRotateAngle)) where rotateAngle != oldRotateAngle:
            backButton.imageView?.layer.transform = transform(with: rotateAngle)

        case let (.back(rotateAngle), _):
            backButton.setImage(viewModel.backwardButtonImage(), for: .normal)
            backButton.imageView?.layer.transform = transform(with: rotateAngle)
        }
    }

    func updateForwardButtonAppearance(_ oldValue: ForwardButtonState) {
        switch (forwardButtonState, oldValue) {
        case let (.forward(rotateAngle), .forward(oldRotateAngle)) where rotateAngle != oldRotateAngle:
            forwardButton.imageView?.layer.transform = transform(with: rotateAngle)
        case let (.forward(rotateAngle), _):
            forwardButton.setImage(viewModel.forwardButtonImage(), for: .normal)
            forwardButton.imageView?.layer.transform = transform(with: rotateAngle)
        case let (.refresh(rotateAngle), .refresh(oldRotateAngle)) where rotateAngle != oldRotateAngle:
            forwardButton.imageView?.layer.transform = transform(with: rotateAngle)
        case let (.refresh(rotateAngle), _):
            forwardButton.setImage(UIImage(systemName: "arrow.clockwise"), for: .normal)
            forwardButton.imageView?.layer.transform = transform(with: rotateAngle)
        }
    }

    func transform(with rotateAngle: Double) -> CATransform3D {
        return CATransform3DRotate(CATransform3DIdentity, CGFloat(Double.pi / 2 * rotateAngle), 0.0, 0.0, 1.0)
    }

    func logCurrentPresentingViewController() {
        switch presentType {
        case .none:
            AppEnvironment.current.eventTracker.setObjectValue("ContentViewController", forKey: "lastViewController")
        case .image:
            AppEnvironment.current.eventTracker.setObjectValue("ImageViewController", forKey: "lastViewController")
        case .web:
            AppEnvironment.current.eventTracker.setObjectValue("WebViewer", forKey: "lastViewController")
        default:
            break
        }
    }
}

// MARK: - State
extension ContentViewController {
    enum ScrollType: String {
        case restorePosition
        case pullUpForNext
        case pullDownForPrevious
        case toBottom
    }

    enum BackButtonState {
        case back(rotateAngle: Double)
    }

    enum ForwardButtonState {
        case forward(rotateAngle: Double)
        case refresh(rotateAngle: Double)
    }
}

enum PresentType {
    case none
    case image // Note: partly tracked in protocol extension
    case content
    case user // Note: tracked in protocol extension
    case quote
    case report
    case background

    // Note: not tracked for now
    case web // Note: WebViewController do not hide view controller under it
    case actionSheet // Note: UIAlertController do not hide view controller under it
    case alert // Note: UIAlertController do not hide view controller under it
    case reply // Note: REComposeViewController do not hide view controller under it
}
