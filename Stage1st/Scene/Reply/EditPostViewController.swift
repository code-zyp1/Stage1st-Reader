//
//  EditPostViewController.swift
//  Stage1st
//
//  Native in-app editor for editing existing Stage1st main posts and replies,
//  reusing the Mahjong face picker and forum image attachment uploader.
//

import UIKit
import SnapKit
import PhotosUI

final class EditPostViewController: UIViewController {
    private let topic: S1Topic
    private let floor: Floor
    private let onEditSuccess: () -> Void

    private var editInfo: PostEditInfo?
    private var cachedUploadContext: ReplyUploadContext?
    private var uploadedImageCounter = 0
    private var isSubmitting = false

    private let subjectContainer = UIView()
    private let subjectField = UITextField()
    private let subjectSeparator = UIView()
    private let textView = UITextView()
    private let loadingContainer = UIView()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let loadingLabel = UILabel()
    private let retryButton = UIButton(type: .system)

    private let replyAccessoryView = ReplyAccessoryView()
    private let mahjongFaceInputView = MahjongFaceInputView()
    private var saveBarButtonItem: UIBarButtonItem!
    private var subjectContainerHeightConstraint: Constraint?

    init(topic: S1Topic, floor: Floor, onEditSuccess: @escaping () -> Void) {
        self.topic = topic
        self.floor = floor
        self.onEditSuccess = onEditSuccess
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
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
        fetchOriginalContent()
    }

    private func setupNavigationBar() {
        title = floor.isMainPost ? "编辑主楼" : "编辑回复"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(cancelTapped)
        )
        saveBarButtonItem = UIBarButtonItem(
            title: "保存",
            style: .done,
            target: self,
            action: #selector(saveTapped)
        )
        saveBarButtonItem.isEnabled = false
        navigationItem.rightBarButtonItem = saveBarButtonItem
    }

    private func setupViews() {
        subjectField.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        subjectField.placeholder = "帖子标题"
        subjectField.clearButtonMode = .whileEditing
        subjectField.returnKeyType = .next

        subjectContainer.clipsToBounds = true
        subjectContainer.addSubview(subjectField)
        subjectContainer.addSubview(subjectSeparator)
        subjectField.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(16)
            make.trailing.equalToSuperview().offset(-16)
            make.top.equalToSuperview().offset(10).priority(.high)
            make.bottom.equalToSuperview().offset(-10).priority(.high)
        }
        subjectSeparator.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(16)
            make.trailing.equalToSuperview().offset(-16)
            make.bottom.equalToSuperview()
            make.height.equalTo(1.0 / UIScreen.main.scale)
        }

        view.addSubview(subjectContainer)
        subjectContainer.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalToSuperview()
            self.subjectContainerHeightConstraint = make.height.equalTo(0).constraint
        }

        textView.font = UIFont.systemFont(ofSize: 16.5)
        textView.textContainerInset = UIEdgeInsets(top: 14, left: 12, bottom: 20, right: 12)
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.isHidden = true
        replyAccessoryView.delegate = self
        mahjongFaceInputView.delegate = self
        textView.inputAccessoryView = replyAccessoryView

        view.addSubview(textView)
        textView.snp.makeConstraints { make in
            make.top.equalTo(subjectContainer.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }

        loadingIndicator.hidesWhenStopped = true
        loadingLabel.font = UIFont.systemFont(ofSize: 14.5)
        loadingLabel.textAlignment = .center
        loadingLabel.numberOfLines = 0
        loadingLabel.text = "正在读取原帖内容…"

        retryButton.setTitle("重新加载", for: .normal)
        retryButton.titleLabel?.font = UIFont.systemFont(ofSize: 15.0, weight: .medium)
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        loadingContainer.addSubview(loadingIndicator)
        loadingContainer.addSubview(loadingLabel)
        loadingContainer.addSubview(retryButton)
        loadingIndicator.snp.makeConstraints { make in
            make.top.centerX.equalToSuperview()
        }
        loadingLabel.snp.makeConstraints { make in
            make.top.equalTo(loadingIndicator.snp.bottom).offset(12)
            make.leading.trailing.equalToSuperview()
        }
        retryButton.snp.makeConstraints { make in
            make.top.equalTo(loadingLabel.snp.bottom).offset(12)
            make.centerX.bottom.equalToSuperview()
        }

        view.addSubview(loadingContainer)
        loadingContainer.snp.makeConstraints { make in
            make.center.equalTo(view.safeAreaLayoutGuide)
            make.leading.greaterThanOrEqualToSuperview().offset(28)
            make.trailing.lessThanOrEqualToSuperview().offset(-28)
        }
    }

    @objc private func applyTheme() {
        let colorManager = AppEnvironment.current.colorManager
        let isDark = colorManager.isDarkTheme()

        let bgColor = colorManager.colorForKey("reply.background")
        let textColor = colorManager.colorForKey("reply.text")
        let tintColor = colorManager.colorForKey("reply.tint")

        overrideUserInterfaceStyle = isDark ? .dark : .light
        view.backgroundColor = bgColor
        subjectContainer.backgroundColor = bgColor
        subjectField.textColor = textColor
        subjectField.tintColor = tintColor
        subjectField.keyboardAppearance = isDark ? .dark : .default
        subjectSeparator.backgroundColor = UIColor.separator

        textView.backgroundColor = bgColor
        textView.textColor = textColor
        textView.tintColor = tintColor
        textView.keyboardAppearance = isDark ? .dark : .default

        loadingLabel.textColor = UIColor.secondaryLabel
        retryButton.tintColor = tintColor

        replyAccessoryView.backgroundColor = colorManager.colorForKey("appearance.toolbar.bartint")
        replyAccessoryView.toolBar.barTintColor = colorManager.colorForKey("appearance.toolbar.bartint")
        replyAccessoryView.toolBar.tintColor = colorManager.colorForKey("appearance.toolbar.tint")
        mahjongFaceInputView.collectionView.backgroundColor = bgColor
        mahjongFaceInputView.collectionView.reloadData()
        mahjongFaceInputView.decorationView.backgroundColor = colorManager.colorForKey("tabbar.button.background.normal")

        let navBarTint = colorManager.colorForKey("appearance.navigationbar.bartint")
        let navTint = colorManager.colorForKey("appearance.navigationbar.tint")
        let navTitleColor = colorManager.colorForKey("appearance.navigationbar.title")
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: navTitleColor,
            .font: UIFont.boldSystemFont(ofSize: 17.0)
        ]

        if let navBar = navigationController?.navigationBar {
            navBar.barStyle = isDark ? .black : .default
            navBar.barTintColor = navBarTint
            navBar.tintColor = navTint
            navBar.titleTextAttributes = titleAttrs
            let appearance = UINavigationBarAppearance()
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = navBarTint
            appearance.titleTextAttributes = titleAttrs
            navBar.standardAppearance = appearance
            navBar.scrollEdgeAppearance = appearance
            navBar.compactAppearance = appearance
        }
    }
}

// MARK: - Loading, Saving & Keyboard

private extension EditPostViewController {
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

    func fetchOriginalContent() {
        guard let forumID = topic.fID?.intValue else {
            showLoadError("缺少版块 ID，请先刷新帖子后再试")
            return
        }
        let topicID = topic.topicID.intValue

        loadingContainer.isHidden = false
        loadingIndicator.startAnimating()
        loadingLabel.text = "正在读取原帖内容…"
        retryButton.isHidden = true
        textView.isHidden = true
        saveBarButtonItem.isEnabled = false

        AppEnvironment.current.apiService.fetchEditPostInfo(
            forumID: forumID,
            topicID: topicID,
            floorID: floor.id,
            isMainPost: floor.isMainPost
        ) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.loadingIndicator.stopAnimating()
                switch result {
                case let .success(info):
                    self.editInfo = info
                    self.cachedUploadContext = info.uploadContext
                    self.loadingContainer.isHidden = true
                    self.textView.isHidden = false
                    self.textView.text = info.content
                    if info.isMainPost {
                        self.title = "编辑主楼"
                        self.subjectField.text = info.subject ?? self.topic.title ?? ""
                        self.subjectContainerHeightConstraint?.update(offset: 48)
                    } else {
                        self.title = "编辑回复"
                        self.subjectField.text = nil
                        self.subjectContainerHeightConstraint?.update(offset: 0)
                    }
                    self.saveBarButtonItem.isEnabled = true
                    self.view.layoutIfNeeded()
                    self.textView.becomeFirstResponder()
                case let .failure(error):
                    self.showLoadError(error.localizedDescription)
                }
            }
        }
    }

    func showLoadError(_ message: String) {
        loadingContainer.isHidden = false
        loadingIndicator.stopAnimating()
        loadingLabel.text = message
        retryButton.isHidden = false
    }

    @objc func retryTapped() {
        fetchOriginalContent()
    }

    @objc func cancelTapped() {
        if replyAccessoryView.isUploadingImage {
            Toast.shared.hide()
        }
        view.endEditing(true)
        dismiss(animated: true, completion: nil)
    }

    @objc func saveTapped() {
        guard !isSubmitting, !replyAccessoryView.isUploadingImage, let info = editInfo else { return }
        let editedContent = textView.text ?? ""
        if editedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Toast.shared.post(message: "正文内容不能为空", duration: .second(1.8))
            return
        }

        let editedSubject: String?
        if info.isMainPost {
            let trimmedSubject = (subjectField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedSubject.isEmpty {
                Toast.shared.post(message: "主楼标题不能为空", duration: .second(1.8))
                return
            }
            editedSubject = trimmedSubject
        } else {
            editedSubject = nil
        }

        isSubmitting = true
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        navigationItem.leftBarButtonItem?.isEnabled = false
        view.endEditing(true)

        let processedContent = ReplyViewController.processReplyContent(editedContent)

        AppEnvironment.current.apiService.submitPostEdit(
            info: info,
            editedSubject: editedSubject,
            editedContent: processedContent
        ) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.isSubmitting = false
                switch result {
                case .success:
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.success)
                    Toast.shared.post(message: "编辑成功", duration: .second(2.0))
                    self.dismiss(animated: true) {
                        self.onEditSuccess()
                    }
                case let .failure(error):
                    self.navigationItem.rightBarButtonItem = self.saveBarButtonItem
                    self.navigationItem.leftBarButtonItem?.isEnabled = true
                    Toast.shared.post(message: "编辑失败：\(error.localizedDescription)", duration: .second(2.8))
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
        let safeLocation = min(range.location, current.length)
        let safeLength = min(range.length, current.length - safeLocation)
        current.replaceCharacters(in: NSRange(location: safeLocation, length: safeLength), with: text)
        textView.text = current as String
        textView.selectedRange = NSRange(location: safeLocation + (text as NSString).length, length: 0)
    }
}

// MARK: - ReplyAccessoryViewDelegate & MahjongFaceInputViewDelegate

extension EditPostViewController: ReplyAccessoryViewDelegate, MahjongFaceInputViewDelegate {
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
        let replacement = "[color=LemonChiffon]\(selectedText)[/color]"
        insertTextAtCursor(replacement)
        if selectedRange.length == 0 {
            let newPos = max(0, textView.selectedRange.location - 8)
            textView.selectedRange = NSRange(location: newPos, length: 0)
        }
    }

    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedUploadImageButton button: UIButton) {
        guard !replyAccessoryView.isUploadingImage else { return }
        if textView.inputView != nil {
            textView.inputView = nil
            replyAccessoryView.resetFaceButton()
            textView.reloadInputViews()
        }

        let sheet = UIAlertController(title: "插入图片", message: "图片将上传至论坛附件", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "从相册选择", style: .default) { [weak self] _ in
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
    }
}

// MARK: - Image Upload

extension EditPostViewController: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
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
        guard let forumID = editInfo?.forumID ?? topic.fID?.intValue else {
            Toast.shared.post(message: "缺少版块信息，暂无法上传图片", duration: .second(2.2))
            return
        }
        let topicID = editInfo?.topicID ?? topic.topicID.intValue

        replyAccessoryView.isUploadingImage = true
        saveBarButtonItem.isEnabled = false
        Toast.shared.post(message: "正在准备上传…", duration: .forever)

        let proceed: (ReplyUploadContext) -> Void = { [weak self] context in
            self?.uploadImagesSequentially(
                images,
                index: 0,
                forumID: forumID,
                topicID: topicID,
                context: context,
                uploadedCount: 0,
                lastErrorMessage: nil,
                didRefreshContext: false
            )
        }

        if let context = cachedUploadContext {
            proceed(context)
        } else {
            AppEnvironment.current.apiService.fetchReplyUploadContext(forumID: forumID, topicID: topicID) { [weak self] result in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    switch result {
                    case let .success(context):
                        self.cachedUploadContext = context
                        proceed(context)
                    case let .failure(error):
                        S1LogWarn("[EditUpload] Failed to fetch upload context: \(error)")
                        self.replyAccessoryView.isUploadingImage = false
                        self.saveBarButtonItem.isEnabled = (self.editInfo != nil)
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
        topicID: Int,
        context: ReplyUploadContext,
        uploadedCount: Int,
        lastErrorMessage: String?,
        didRefreshContext: Bool
    ) {
        guard index < images.count else {
            replyAccessoryView.isUploadingImage = false
            saveBarButtonItem.isEnabled = (editInfo != nil)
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
                    S1LogWarn("[EditUpload] Image \(currentStep) JPEG compression returned nil")
                    self.uploadImagesSequentially(
                        images,
                        index: index + 1,
                        forumID: forumID,
                        topicID: topicID,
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
                let fileName = "s1_edit_\(Int(Date().timeIntervalSince1970))_\(fileIndex).jpg"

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
                                topicID: topicID,
                                context: context,
                                uploadedCount: uploadedCount + 1,
                                lastErrorMessage: lastErrorMessage,
                                didRefreshContext: didRefreshContext
                            )
                        case let .failure(error):
                            S1LogWarn("[EditUpload] Image \(currentStep) failed: \(error.localizedDescription)")
                            if !didRefreshContext && error.localizedDescription.contains("hash") {
                                S1LogInfo("[EditUpload] Retrying with refreshed upload context")
                                self.cachedUploadContext = nil
                                AppEnvironment.current.apiService.fetchReplyUploadContext(forumID: forumID, topicID: topicID) { [weak self] refreshResult in
                                    guard let self = self else { return }
                                    DispatchQueue.main.async {
                                        switch refreshResult {
                                        case let .success(freshContext):
                                            self.cachedUploadContext = freshContext
                                            self.uploadImagesSequentially(
                                                images,
                                                index: index,
                                                forumID: forumID,
                                                topicID: topicID,
                                                context: freshContext,
                                                uploadedCount: uploadedCount,
                                                lastErrorMessage: lastErrorMessage,
                                                didRefreshContext: true
                                            )
                                        case let .failure(refreshError):
                                            self.uploadImagesSequentially(
                                                images,
                                                index: index + 1,
                                                forumID: forumID,
                                                topicID: topicID,
                                                context: context,
                                                uploadedCount: uploadedCount,
                                                lastErrorMessage: refreshError.localizedDescription,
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
                                topicID: topicID,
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
extension EditPostViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self, !results.isEmpty else { return }
            ReplyViewController.loadImages(from: results) { [weak self] images in
                self?.uploadSelectedImages(images)
            }
        }
    }
}
