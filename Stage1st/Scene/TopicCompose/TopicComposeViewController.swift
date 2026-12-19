//
//  TopicComposeViewController.swift
//  Stage1st
//
//  Native in-app new-topic composer with explicit forum & thread-type (typeid)
//  selection to prevent posting to the wrong subforum, reusing Mahjong faces
//  and forum image attachment upload.
//

import UIKit
import SnapKit
import PhotosUI

final class TopicComposeViewController: UIViewController {
    private let onPostSuccess: ((Int) -> Void)?

    private var activeForums: [ForumInfo] = []
    private var otherForums: [ForumInfo] = []
    private var selectedForum: ForumInfo?
    private var topicContext: NewTopicContext?
    private var selectedThreadType: ForumThreadType?
    private var cachedUploadContext: ReplyUploadContext?
    private var uploadedImageCounter = 0

    private var isLoadingContext = false
    private var isSubmitting = false
    private var hasPresentedInitialForumPicker = false
    private var activeContextRequest: CancellableRequest?
    private var contextRequestGeneration = 0

    private let metaBar = UIView()
    private let forumButton = UIButton(type: .system)
    private let typeButton = UIButton(type: .system)
    private let metaSeparator = UIView()

    private let statusBanner = UIView()
    private let statusLabel = UILabel()
    private let statusRetryButton = UIButton(type: .system)
    private var statusBannerHeightConstraint: Constraint?

    private let subjectField = UITextField()
    private let subjectSeparator = UIView()
    private let textView = UITextView()
    private let placeholderLabel = UILabel()

    private let replyAccessoryView = ReplyAccessoryView()
    private let mahjongFaceInputView = MahjongFaceInputView()
    private var submitBarButtonItem: UIBarButtonItem!

    init(initialForumID: Int?, onPostSuccess: ((Int) -> Void)? = nil) {
        self.onPostSuccess = onPostSuccess
        super.init(nibName: nil, bundle: nil)
        loadAvailableForums(selecting: initialForumID)
    }

    convenience init(forumID: Int) {
        self.init(initialForumID: forumID > 0 ? forumID : nil, onPostSuccess: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        activeContextRequest?.cancelRequest()
        NotificationCenter.default.removeObserver(self)
        if replyAccessoryView.isUploadingImage {
            Toast.shared.hide(animated: false)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupNavigationBar()
        setupViews()
        applyTheme()
        observeNotifications()
        updateMetaBarUI()

        if let forum = selectedForum {
            fetchContext(for: forum)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if selectedForum == nil && !hasPresentedInitialForumPicker {
            hasPresentedInitialForumPicker = true
            presentForumPicker()
        }
    }

    private func loadAvailableForums(selecting initialForumID: Int?) {
        let settings = AppEnvironment.current.settings
        let allForums = (try? JSONDecoder().decode(ForumBundle.self, from: settings.forumBundle.value))?.forums ?? []
        let order = settings.forumOrderV2.value
        let orderSet = Set(order)

        activeForums = order.compactMap { id in allForums.first { $0.id == id } }
        otherForums = allForums.filter { !orderSet.contains($0.id) }

        if let targetID = initialForumID, targetID > 0 {
            selectedForum = allForums.first(where: { $0.id == targetID })
                ?? ForumInfo(id: targetID, name: "版块 \(targetID)")
        } else {
            selectedForum = nil
        }
    }

    private func setupNavigationBar() {
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(cancelTapped)
        )
        submitBarButtonItem = UIBarButtonItem(
            title: "发布",
            style: .done,
            target: self,
            action: #selector(submitTapped)
        )
        navigationItem.rightBarButtonItem = submitBarButtonItem
        updateNavigationTitle()
    }

    private func setupViews() {
        forumButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        forumButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        forumButton.layer.cornerRadius = 7.0
        forumButton.layer.cornerCurve = .continuous
        forumButton.addTarget(self, action: #selector(presentForumPicker), for: .touchUpInside)

        typeButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        typeButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        typeButton.layer.cornerRadius = 7.0
        typeButton.layer.cornerCurve = .continuous
        typeButton.addTarget(self, action: #selector(presentTypePicker), for: .touchUpInside)

        metaBar.addSubview(forumButton)
        metaBar.addSubview(typeButton)
        metaBar.addSubview(metaSeparator)

        forumButton.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(14)
            make.centerY.equalToSuperview()
            make.trailing.lessThanOrEqualTo(typeButton.snp.leading).offset(-8)
        }
        typeButton.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-14)
            make.centerY.equalToSuperview()
        }
        typeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        metaSeparator.snp.makeConstraints { make in
            make.leading.trailing.bottom.equalToSuperview()
            make.height.equalTo(1.0 / UIScreen.main.scale)
        }

        view.addSubview(metaBar)
        metaBar.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(44)
        }

        statusBanner.clipsToBounds = true
        statusLabel.font = UIFont.systemFont(ofSize: 12.5)
        statusLabel.numberOfLines = 2
        statusRetryButton.setTitle("重试", for: .normal)
        statusRetryButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        statusRetryButton.addTarget(self, action: #selector(retryContextTapped), for: .touchUpInside)

        statusBanner.addSubview(statusLabel)
        statusBanner.addSubview(statusRetryButton)
        statusRetryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusRetryButton.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-14)
            make.centerY.equalToSuperview()
        }
        statusLabel.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(14)
            make.trailing.lessThanOrEqualTo(statusRetryButton.snp.leading).offset(-10)
            make.centerY.equalToSuperview()
        }

        view.addSubview(statusBanner)
        statusBanner.snp.makeConstraints { make in
            make.top.equalTo(metaBar.snp.bottom)
            make.leading.trailing.equalToSuperview()
            self.statusBannerHeightConstraint = make.height.equalTo(0).constraint
        }

        subjectField.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        subjectField.placeholder = "请输入帖子标题"
        subjectField.clearButtonMode = .whileEditing
        subjectField.returnKeyType = .next
        subjectField.delegate = self

        view.addSubview(subjectField)
        view.addSubview(subjectSeparator)
        subjectField.snp.makeConstraints { make in
            make.top.equalTo(statusBanner.snp.bottom).offset(6)
            make.leading.equalToSuperview().offset(16)
            make.trailing.equalToSuperview().offset(-16)
            make.height.equalTo(40)
        }
        subjectSeparator.snp.makeConstraints { make in
            make.top.equalTo(subjectField.snp.bottom).offset(4)
            make.leading.equalToSuperview().offset(16)
            make.trailing.equalToSuperview().offset(-16)
            make.height.equalTo(1.0 / UIScreen.main.scale)
        }

        textView.font = UIFont.systemFont(ofSize: 16.5)
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 20, right: 12)
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.delegate = self
        replyAccessoryView.delegate = self
        mahjongFaceInputView.delegate = self
        textView.inputAccessoryView = replyAccessoryView

        view.addSubview(textView)
        textView.snp.makeConstraints { make in
            make.top.equalTo(subjectSeparator.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }

        placeholderLabel.text = "输入正文内容，支持麻将脸、反白与上传图片…"
        placeholderLabel.font = UIFont.systemFont(ofSize: 16.0)
        placeholderLabel.numberOfLines = 0
        textView.addSubview(placeholderLabel)
        placeholderLabel.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(12)
            make.leading.equalToSuperview().offset(17)
            make.width.lessThanOrEqualTo(view.snp.width).offset(-34)
        }
    }

    @objc private func applyTheme() {
        let colorManager = AppEnvironment.current.colorManager
        let isDark = colorManager.isDarkTheme()

        let bgColor = colorManager.colorForKey("reply.background")
        let textColor = colorManager.colorForKey("reply.text")
        let tintColor = colorManager.colorForKey("reply.tint")
        let barColor = colorManager.colorForKey("appearance.navigationbar.bartint")

        overrideUserInterfaceStyle = isDark ? .dark : .light
        view.backgroundColor = bgColor

        metaBar.backgroundColor = barColor.withAlphaComponent(isDark ? 0.55 : 0.45)
        metaSeparator.backgroundColor = UIColor.separator
        forumButton.backgroundColor = barColor
        forumButton.setTitleColor(tintColor, for: .normal)
        typeButton.backgroundColor = isDark ? UIColor.tertiarySystemBackground : UIColor.white.withAlphaComponent(0.75)
        typeButton.setTitleColor(tintColor, for: .normal)

        statusBanner.backgroundColor = UIColor.systemOrange.withAlphaComponent(isDark ? 0.24 : 0.16)
        statusLabel.textColor = isDark ? UIColor.systemOrange : UIColor.systemRed
        statusRetryButton.tintColor = tintColor

        subjectField.backgroundColor = bgColor
        subjectField.textColor = textColor
        subjectField.tintColor = tintColor
        subjectField.keyboardAppearance = isDark ? .dark : .default
        subjectSeparator.backgroundColor = UIColor.separator

        textView.backgroundColor = bgColor
        textView.textColor = textColor
        textView.tintColor = tintColor
        textView.keyboardAppearance = isDark ? .dark : .default
        placeholderLabel.textColor = UIColor.placeholderText

        replyAccessoryView.backgroundColor = colorManager.colorForKey("appearance.toolbar.bartint")
        replyAccessoryView.toolBar.barTintColor = colorManager.colorForKey("appearance.toolbar.bartint")
        replyAccessoryView.toolBar.tintColor = colorManager.colorForKey("appearance.toolbar.tint")
        mahjongFaceInputView.collectionView.backgroundColor = bgColor
        mahjongFaceInputView.collectionView.reloadData()
        mahjongFaceInputView.decorationView.backgroundColor = colorManager.colorForKey("tabbar.button.background.normal")

        let navTint = colorManager.colorForKey("appearance.navigationbar.tint")
        let navTitleColor = colorManager.colorForKey("appearance.navigationbar.title")
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: navTitleColor,
            .font: UIFont.boldSystemFont(ofSize: 17.0)
        ]

        if let navBar = navigationController?.navigationBar {
            navBar.barStyle = isDark ? .black : .default
            navBar.barTintColor = barColor
            navBar.tintColor = navTint
            navBar.titleTextAttributes = titleAttrs
            let appearance = UINavigationBarAppearance()
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = barColor
            appearance.titleTextAttributes = titleAttrs
            navBar.standardAppearance = appearance
            navBar.scrollEdgeAppearance = appearance
            navBar.compactAppearance = appearance
        }
    }
}

// MARK: - Forum / Category Selection & Submitting

private extension TopicComposeViewController {
    func observeNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardFrameChange(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyTheme),
            name: .APPaletteDidChange,
            object: nil
        )
    }

    func updateNavigationTitle() {
        if let forum = selectedForum {
            title = "发帖 · \(forum.name)"
        } else {
            title = "发布新主题"
        }
    }

    func updateMetaBarUI() {
        updateNavigationTitle()
        if let forum = selectedForum {
            forumButton.setTitle("版块：\(forum.name) ▾", for: .normal)
        } else {
            forumButton.setTitle("请选择版块 ▾", for: .normal)
        }

        if selectedForum == nil {
            typeButton.setTitle("先选版块", for: .normal)
            typeButton.isEnabled = false
            typeButton.alpha = 0.55
        } else if isLoadingContext {
            typeButton.setTitle("分类加载中…", for: .normal)
            typeButton.isEnabled = false
            typeButton.alpha = 0.65
        } else if let ctx = topicContext, !ctx.threadTypes.isEmpty {
            if let chosen = selectedThreadType {
                typeButton.setTitle("分类：\(chosen.name) ▾", for: .normal)
            } else {
                let label = ctx.requiresTypeID ? "分类：必选 ▾" : "分类：可选 ▾"
                typeButton.setTitle(label, for: .normal)
            }
            typeButton.isEnabled = true
            typeButton.alpha = 1.0
        } else {
            typeButton.setTitle("无需分类", for: .normal)
            typeButton.isEnabled = false
            typeButton.alpha = 0.55
        }

        submitBarButtonItem.isEnabled = (selectedForum != nil && !isSubmitting && !replyAccessoryView.isUploadingImage)
    }

    func setStatusBanner(message: String?) {
        if let message = message, !message.isEmpty {
            statusLabel.text = message
            statusBannerHeightConstraint?.update(offset: 40)
        } else {
            statusLabel.text = nil
            statusBannerHeightConstraint?.update(offset: 0)
        }
        UIView.animate(withDuration: 0.18) {
            self.view.layoutIfNeeded()
        }
    }

    func fetchContext(for forum: ForumInfo) {
        activeContextRequest?.cancelRequest()
        contextRequestGeneration += 1
        let generation = contextRequestGeneration

        isLoadingContext = true
        topicContext = nil
        selectedThreadType = nil
        cachedUploadContext = nil
        setStatusBanner(message: nil)
        updateMetaBarUI()

        activeContextRequest = AppEnvironment.current.apiService.fetchNewTopicContext(forumID: forum.id) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard self.contextRequestGeneration == generation else { return }
                self.isLoadingContext = false
                switch result {
                case let .success(ctx):
                    self.topicContext = ctx
                    self.cachedUploadContext = ctx.uploadContext
                    AppEnvironment.current.dataCenter.formhash.send(ctx.formhash)
                    self.setStatusBanner(message: nil)
                case let .failure(error):
                    self.setStatusBanner(message: "「\(forum.name)」暂不可发帖：\(error.localizedDescription)")
                }
                self.updateMetaBarUI()
            }
        }
    }

    @objc func retryContextTapped() {
        guard let forum = selectedForum else {
            presentForumPicker()
            return
        }
        fetchContext(for: forum)
    }

    @objc func presentForumPicker() {
        view.endEditing(true)
        let picker = ComposeForumPickerViewController(
            activeForums: activeForums,
            otherForums: otherForums,
            selectedForumID: selectedForum?.id
        ) { [weak self] chosen in
            guard let self = self else { return }
            let changed = self.selectedForum?.id != chosen.id
            self.selectedForum = chosen
            if changed {
                self.fetchContext(for: chosen)
            } else {
                self.updateMetaBarUI()
            }
        }
        let nav = UINavigationController(rootViewController: picker)
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true, completion: nil)
    }

    @objc func presentTypePicker() {
        guard let ctx = topicContext, !ctx.threadTypes.isEmpty else { return }
        view.endEditing(true)
        let sheet = UIAlertController(
            title: "选择主题分类（\(selectedForum?.name ?? "")）",
            message: ctx.requiresTypeID ? "当前版块要求选择主题分类" : "可选分类",
            preferredStyle: .actionSheet
        )
        if !ctx.requiresTypeID {
            let noneLabel = selectedThreadType == nil ? "✓ 不选择分类" : "不选择分类"
            sheet.addAction(UIAlertAction(title: noneLabel, style: .default) { [weak self] _ in
                self?.selectedThreadType = nil
                self?.updateMetaBarUI()
            })
        }
        for item in ctx.threadTypes {
            let label = (selectedThreadType?.id == item.id) ? "✓ \(item.name)" : item.name
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                self?.selectedThreadType = item
                self?.updateMetaBarUI()
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = typeButton
            popover.sourceRect = typeButton.bounds
        }
        present(sheet, animated: true, completion: nil)
    }

    @objc func cancelTapped() {
        if replyAccessoryView.isUploadingImage {
            Toast.shared.hide()
        }
        view.endEditing(true)
        dismiss(animated: true, completion: nil)
    }

    @objc func submitTapped() {
        guard !isSubmitting, !replyAccessoryView.isUploadingImage else { return }
        guard let forum = selectedForum else {
            Toast.shared.post(message: "请先选择要发布的版块", duration: .second(1.8))
            presentForumPicker()
            return
        }

        if let ctx = topicContext, ctx.requiresTypeID, selectedThreadType == nil {
            Toast.shared.post(message: "请先选择「\(forum.name)」的主题分类", duration: .second(2.0))
            presentTypePicker()
            return
        }

        let subject = (subjectField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty else {
            Toast.shared.post(message: "请输入帖子标题", duration: .second(1.8))
            subjectField.becomeFirstResponder()
            return
        }

        let rawMessage = textView.text ?? ""
        guard !rawMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            Toast.shared.post(message: "请输入正文内容", duration: .second(1.8))
            textView.becomeFirstResponder()
            return
        }

        let effectiveFormhash = topicContext?.formhash ?? AppEnvironment.current.dataCenter.formhash.value ?? ""
        guard !effectiveFormhash.isEmpty else {
            Toast.shared.post(message: "缺少校验码（formhash），请确认已登录并重试", duration: .second(2.2))
            fetchContext(for: forum)
            return
        }

        isSubmitting = true
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        navigationItem.leftBarButtonItem?.isEnabled = false
        view.endEditing(true)

        let processedMessage = ReplyViewController.processReplyContent(rawMessage)
        let typeID = selectedThreadType?.id ?? 0

        AppEnvironment.current.apiService.newTopic(
            forumID: forum.id,
            typeID: typeID,
            formhash: effectiveFormhash,
            subject: subject,
            message: processedMessage,
            saveAsDraft: false,
            noticeUser: true
        ) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.isSubmitting = false
                switch result {
                case .success:
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.success)
                    Toast.shared.post(message: "已发布到「\(forum.name)」", duration: .second(2.2))
                    self.dismiss(animated: true) {
                        self.onPostSuccess?(forum.id)
                    }
                case let .failure(error):
                    self.navigationItem.rightBarButtonItem = self.submitBarButtonItem
                    self.navigationItem.leftBarButtonItem?.isEnabled = true
                    self.updateMetaBarUI()
                    Toast.shared.post(message: "发帖失败：\(error.localizedDescription)", duration: .second(3.0))
                }
            }
        }
    }

    @objc func handleKeyboardFrameChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let endFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let converted = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - converted.origin.y)
        textView.contentInset.bottom = overlap + 16
        textView.verticalScrollIndicatorInsets.bottom = overlap
    }

    func insertTextAtCursor(_ text: String) {
        let range = textView.selectedRange
        let current = NSMutableString(string: textView.text ?? "")
        let safeLocation = min(max(0, range.location), current.length)
        let safeLength = min(max(0, range.length), current.length - safeLocation)
        current.replaceCharacters(in: NSRange(location: safeLocation, length: safeLength), with: text)
        textView.text = current as String
        textView.selectedRange = NSRange(location: safeLocation + (text as NSString).length, length: 0)
        placeholderLabel.isHidden = !textView.text.isEmpty
    }
}

// MARK: - UITextFieldDelegate & UITextViewDelegate

extension TopicComposeViewController: UITextFieldDelegate, UITextViewDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === subjectField {
            textView.becomeFirstResponder()
        }
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholderLabel.isHidden = !textView.text.isEmpty
    }
}

// MARK: - ReplyAccessoryViewDelegate & MahjongFaceInputViewDelegate

extension TopicComposeViewController: ReplyAccessoryViewDelegate, MahjongFaceInputViewDelegate {
    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedMahjongFaceButton button: UIButton) {
        UIView.transition(with: button, duration: 0.18, options: [.transitionCrossDissolve], animations: {
            if self.textView.inputView != nil {
                button.setImage(UIImage(named: "MahjongFaceButton"), for: .normal)
                self.textView.inputView = nil
            } else {
                button.setImage(UIImage(named: "KeyboardButton"), for: .normal)
                self.textView.inputView = self.mahjongFaceInputView
            }
        }, completion: nil)
        textView.reloadInputViews()
        textView.becomeFirstResponder()
    }

    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedMarkSpoilerButton button: UIButton) {
        let fullText = textView.text as NSString? ?? ""
        let rawRange = textView.selectedRange
        let safeLocation = min(max(0, rawRange.location), fullText.length)
        let safeLength = min(max(0, rawRange.length), fullText.length - safeLocation)
        let selectedRange = NSRange(location: safeLocation, length: safeLength)
        let selectedText = selectedRange.length > 0 ? fullText.substring(with: selectedRange) : ""
        insertTextAtCursor("[color=LemonChiffon]\(selectedText)[/color]")
        if selectedRange.length == 0 {
            let newPos = max(0, textView.selectedRange.location - 8)
            textView.selectedRange = NSRange(location: newPos, length: 0)
        }
    }

    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedUploadImageButton button: UIButton) {
        guard !replyAccessoryView.isUploadingImage else { return }
        guard selectedForum != nil else {
            Toast.shared.post(message: "请先选择发帖版块", duration: .second(1.8))
            presentForumPicker()
            return
        }
        if textView.inputView != nil {
            textView.inputView = nil
            replyAccessoryView.resetFaceButton()
            textView.reloadInputViews()
        }

        let sheet = UIAlertController(title: "插入图片", message: "图片将上传至论坛附件", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "从相册选择（支持多选）", style: .default) { [weak self] _ in
            self?.presentPhotoLibraryPicker()
        })
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            sheet.addAction(UIAlertAction(title: "拍照", style: .default) { [weak self] _ in
                let picker = UIImagePickerController()
                picker.sourceType = .camera
                picker.delegate = self
                self?.present(picker, animated: true, completion: nil)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = button
            popover.sourceRect = button.bounds
        }
        present(sheet, animated: true, completion: nil)
    }

    func mahjongFaceInputView(_ inputView: MahjongFaceInputView, didTapItem item: MahjongFaceInputView.Category.Item) {
        insertTextAtCursor(item.id)
    }

    func mahjongFaceInputViewDidTapDeleteButton(_ inputView: MahjongFaceInputView) {
        textView.deleteBackward()
        placeholderLabel.isHidden = !textView.text.isEmpty
    }
}

// MARK: - Image Upload

extension TopicComposeViewController: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private func presentPhotoLibraryPicker() {
        if #available(iOS 14.0, *) {
            var config = PHPickerConfiguration()
            config.filter = .images
            config.selectionLimit = 4
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            present(picker, animated: true, completion: nil)
        } else {
            let picker = UIImagePickerController()
            picker.sourceType = .photoLibrary
            picker.delegate = self
            present(picker, animated: true, completion: nil)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true, completion: nil)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true) { [weak self] in
            if let image = info[.originalImage] as? UIImage {
                self?.uploadSelectedImages([image])
            }
        }
    }

    private func uploadSelectedImages(_ images: [UIImage]) {
        guard !images.isEmpty else {
            Toast.shared.post(message: "无法读取所选图片，请重试", duration: .second(2.2))
            return
        }
        guard let forumID = selectedForum?.id else {
            Toast.shared.post(message: "请先选择发帖版块", duration: .second(1.8))
            return
        }

        replyAccessoryView.isUploadingImage = true
        updateMetaBarUI()
        Toast.shared.post(message: "正在准备上传…", duration: .forever)

        let proceed: (ReplyUploadContext) -> Void = { [weak self] context in
            self?.uploadImagesSequentially(
                images,
                index: 0,
                forumID: forumID,
                context: context,
                uploadedCount: 0,
                lastErrorMessage: nil,
                didRefreshContext: false
            )
        }

        if let context = cachedUploadContext {
            proceed(context)
        } else {
            AppEnvironment.current.apiService.fetchNewTopicContext(forumID: forumID) { [weak self] result in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    switch result {
                    case let .success(ctx):
                        self.topicContext = ctx
                        if let uploadCtx = ctx.uploadContext {
                            self.cachedUploadContext = uploadCtx
                            proceed(uploadCtx)
                        } else {
                            self.replyAccessoryView.isUploadingImage = false
                            self.updateMetaBarUI()
                            Toast.shared.post(message: "当前版块暂不支持或无权限上传图片", duration: .second(2.5))
                        }
                    case let .failure(error):
                        self.replyAccessoryView.isUploadingImage = false
                        self.updateMetaBarUI()
                        Toast.shared.post(message: error.localizedDescription, duration: .second(2.8))
                    }
                }
            }
        }
    }

    private func uploadImagesSequentially(
        _ images: [UIImage],
        index: Int,
        forumID: Int,
        context: ReplyUploadContext,
        uploadedCount: Int,
        lastErrorMessage: String?,
        didRefreshContext: Bool
    ) {
        guard index < images.count else {
            replyAccessoryView.isUploadingImage = false
            updateMetaBarUI()
            textView.becomeFirstResponder()
            if uploadedCount > 0 {
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(.success)
                let msg = uploadedCount == images.count ? "已上传 \(uploadedCount) 张图片" : "已上传 \(uploadedCount)/\(images.count) 张图片"
                Toast.shared.post(message: msg, duration: .second(2.2))
            } else {
                Toast.shared.post(message: lastErrorMessage ?? "未能成功上传图片", duration: .second(3.0))
            }
            return
        }

        let currentStep = index + 1
        Toast.shared.post(message: "正在上传图片 (\(currentStep)/\(images.count))…", duration: .forever)
        let maxBytes = min(max(384 * 1024, context.sizeLimitBytes - 128 * 1024), 1_800_000)
        let image = images[index]

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard let jpegData = ReplyViewController.compressImageForUpload(image, maxBytes: maxBytes) else {
                DispatchQueue.main.async {
                    self.uploadImagesSequentially(
                        images,
                        index: index + 1,
                        forumID: forumID,
                        context: context,
                        uploadedCount: uploadedCount,
                        lastErrorMessage: "第 \(currentStep) 张图片压缩失败",
                        didRefreshContext: didRefreshContext
                    )
                }
                return
            }

            DispatchQueue.main.async {
                let fileIndex = self.uploadedImageCounter
                self.uploadedImageCounter += 1
                let fileName = "s1_topic_\(Int(Date().timeIntervalSince1970))_\(fileIndex).jpg"

                AppEnvironment.current.apiService.uploadReplyImage(
                    forumID: forumID,
                    context: context,
                    imageData: jpegData,
                    fileName: fileName,
                    mimeType: "image/jpeg",
                    fileIndex: fileIndex
                ) { [weak self] result in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        switch result {
                        case let .success(aid):
                            let prefix = self.textView.text.isEmpty || self.textView.text.hasSuffix("\n") ? "" : "\n"
                            self.insertTextAtCursor("\(prefix)[attachimg]\(aid)[/attachimg]\n")
                            self.uploadImagesSequentially(
                                images,
                                index: index + 1,
                                forumID: forumID,
                                context: context,
                                uploadedCount: uploadedCount + 1,
                                lastErrorMessage: lastErrorMessage,
                                didRefreshContext: didRefreshContext
                            )
                        case let .failure(error):
                            S1LogWarn("[NewTopicUpload] Image \(currentStep) failed: \(error.localizedDescription)")
                            if !didRefreshContext && error.localizedDescription.contains("hash") {
                                self.cachedUploadContext = nil
                                AppEnvironment.current.apiService.fetchNewTopicContext(forumID: forumID) { [weak self] refreshResult in
                                    guard let self = self else { return }
                                    DispatchQueue.main.async {
                                        if case let .success(freshCtx) = refreshResult, let freshUpload = freshCtx.uploadContext {
                                            self.cachedUploadContext = freshUpload
                                            self.uploadImagesSequentially(
                                                images,
                                                index: index,
                                                forumID: forumID,
                                                context: freshUpload,
                                                uploadedCount: uploadedCount,
                                                lastErrorMessage: lastErrorMessage,
                                                didRefreshContext: true
                                            )
                                        } else {
                                            self.uploadImagesSequentially(
                                                images,
                                                index: index + 1,
                                                forumID: forumID,
                                                context: context,
                                                uploadedCount: uploadedCount,
                                                lastErrorMessage: "第 \(currentStep) 张上传失败：\(error.localizedDescription)",
                                                didRefreshContext: true
                                            )
                                        }
                                    }
                                }
                                return
                            }
                            self.uploadImagesSequentially(
                                images,
                                index: index + 1,
                                forumID: forumID,
                                context: context,
                                uploadedCount: uploadedCount,
                                lastErrorMessage: "第 \(currentStep) 张上传失败：\(error.localizedDescription)",
                                didRefreshContext: didRefreshContext
                            )
                        }
                    }
                }
            }
        }
    }
}

@available(iOS 14.0, *)
extension TopicComposeViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self, !results.isEmpty else { return }
            ReplyViewController.loadImages(from: results) { [weak self] images in
                self?.uploadSelectedImages(images)
            }
        }
    }
}

// MARK: - Forum Picker

private final class ComposeForumPickerViewController: UITableViewController {
    private let sections: [(title: String, forums: [ForumInfo])]
    private let selectedForumID: Int?
    private let onSelect: (ForumInfo) -> Void

    init(activeForums: [ForumInfo], otherForums: [ForumInfo], selectedForumID: Int?, onSelect: @escaping (ForumInfo) -> Void) {
        var built: [(String, [ForumInfo])] = []
        if !activeForums.isEmpty {
            built.append(("常用版块", activeForums))
        }
        if !otherForums.isEmpty {
            built.append(("其他版块", otherForums))
        }
        self.sections = built
        self.selectedForumID = selectedForumID
        self.onSelect = onSelect
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "选择发帖版块"
        let isDark = AppEnvironment.current.colorManager.isDarkTheme()
        overrideUserInterfaceStyle = isDark ? .dark : .light
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(closeTapped)
        )
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "ForumCell")
    }

    @objc private func closeTapped() {
        dismiss(animated: true, completion: nil)
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return sections[section].title
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return sections[section].forums.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "ForumCell", for: indexPath)
        let forum = sections[indexPath.section].forums[indexPath.row]
        cell.textLabel?.text = forum.name
        cell.accessoryType = (forum.id == selectedForumID) ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let chosen = sections[indexPath.section].forums[indexPath.row]
        dismiss(animated: true) {
            self.onSelect(chosen)
        }
    }
}
