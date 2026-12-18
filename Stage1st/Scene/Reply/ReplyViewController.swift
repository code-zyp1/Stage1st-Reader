//
//  ReplyViewController.swift
//  Stage1st
//
//  Created by Zheng Li on 2018/6/5.
//  Copyright © 2018 Renaissance. All rights reserved.
//

import SnapKit
import JTSImageViewController
import PhotosUI

protocol ReplyViewControllerDraftDelegate: AnyObject {
    func replyViewController(_ replyViewController: ReplyViewController, didCancelledWith draft: NSAttributedString)
    func replyViewControllerDidFailed(with draft: NSAttributedString)
}

final class ReplyViewController: REComposeViewController {
    let viewModel: ReplyViewModel

    weak var draftDelegate: ReplyViewControllerDraftDelegate?

    let replyAccessoryView = ReplyAccessoryView()
    let mahjongFaceInputView = MahjongFaceInputView()
    private var cachedUploadContext: ReplyUploadContext?
    private var uploadedImageCounter = 0

    init(viewModel: ReplyViewModel) {
        self.viewModel = viewModel

        super.init(nibName: nil, bundle: nil)

        switch viewModel.target {
        case .topic:
            title = NSLocalizedString("ContentViewController.Reply.Title", comment: "Reply")
        case .floor(let floor, page: _):
            title = "@\(floor.author.name)"
        }

        self.delegate = self

        self.accessoryView = replyAccessoryView
        textView.s1_resetToReplyStyle()

        replyAccessoryView.delegate = self
        mahjongFaceInputView.delegate = self

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didReceivePaletteChangeNotification(_:)),
            name: .APPaletteDidChange,
            object: nil
        )
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if replyAccessoryView.isUploadingImage {
            Toast.shared.hide(animated: false)
        }
    }
}

extension ReplyViewController {
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        didReceivePaletteChangeNotification(nil)
    }

    override func didReceivePaletteChangeNotification(_ notification: Notification?) {
        let colorManager = AppEnvironment.current.colorManager

        textView.keyboardAppearance = colorManager.isDarkTheme() ? .dark : .default
        textView.tintColor = colorManager.colorForKey("reply.tint")
        textView.textColor = colorManager.colorForKey("reply.text")
        sheetBackgroundColor = colorManager.colorForKey("reply.background")

        replyAccessoryView.backgroundColor = colorManager.colorForKey("appearance.toolbar.bartint")
        replyAccessoryView.toolBar.barTintColor = colorManager.colorForKey("appearance.toolbar.bartint")
        replyAccessoryView.toolBar.tintColor = colorManager.colorForKey("appearance.toolbar.tint")

        mahjongFaceInputView.collectionView.backgroundColor = colorManager.colorForKey("reply.background")
        mahjongFaceInputView.collectionView.reloadData()
        mahjongFaceInputView.decorationView.backgroundColor = colorManager.colorForKey("tabbar.button.background.normal")
        textView.reloadInputViews()

        navigationBar.barTintColor = AppEnvironment.current.colorManager.colorForKey("appearance.navigationbar.bartint")
        navigationBar.tintColor = AppEnvironment.current.colorManager.colorForKey("appearance.navigationbar.tint")
        navigationBar.titleTextAttributes = [
            .foregroundColor: AppEnvironment.current.colorManager.colorForKey("appearance.navigationbar.title"),
            .font: UIFont.boldSystemFont(ofSize: 17.0)
        ]

        setNeedsStatusBarAppearanceUpdate()
    }
}

// MARK: - REComposeViewControllerDelegate

extension ReplyViewController: REComposeViewControllerDelegate {

    static func processReplyContent(_ content: String) -> String {
        return content.replacingOccurrences(
            of: #"(?<!\])(http|ftp|https)://([\w_-]+(?:(?:\.[\w_-]+)+))([\w.,@?^=%&:/~+#-]*[\p{Ll}\p{Lu}\p{Lt}\p{Nd}@?^=%&/~+#-])?"#,
            with: "[url]$0[/url]",
            options: [.regularExpression]
        )
    }

    func composeViewController(_ composeViewController: REComposeViewController!, didFinishWith result: REComposeResult) {
        let attributedDraft = composeViewController.textView.attributedText ?? NSAttributedString()
        switch result {
        case .cancelled:
            if replyAccessoryView.isUploadingImage {
                Toast.shared.hide()
            }
            draftDelegate?.replyViewController(self, didCancelledWith: attributedDraft)

            composeViewController.dismiss(animated: true, completion: nil)
        case .posted:
            guard !replyAccessoryView.isUploadingImage else {
                return
            }
            guard composeViewController.plainText.count > 0 else {
                return
            }

            let topicID = viewModel.topic.topicID

            let processedContent = ReplyViewController.processReplyContent(composeViewController.plainText)

            /// Note: self is supposed to be dealloced when completion block called.
            let successBlock = {
                Toast.shared.post(message: "回复成功", duration: .second(2.5))

                NotificationCenter.default.post(name: .ReplyDidPosted, object: nil, userInfo: [
                    "topicID": topicID
                ])
            }

            weak var theDraftDelegate = self.draftDelegate

            let failureBlock = { (error: Error) in
                theDraftDelegate?.replyViewControllerDidFailed(with: attributedDraft)
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    S1LogDebug("[Network] NSURLErrorCancelled")
                    Toast.shared.post(message: "回复请求取消", duration: .second(1.0))
                } else {
                    S1LogDebug("[Network] reply error: \(error)")
                    Toast.shared.post(message: "回复失败：\(error.localizedDescription)", duration: .second(3.0))
                }
            }
            Toast.shared.post(message: "回复发送中", duration: .forever)

            if case let .floor(floor, page) = viewModel.target {
                AppEnvironment.current.dataCenter.reply(
                    floor: floor,
                    in: viewModel.topic,
                    at: page,
                    text: processedContent,
                    successblock: successBlock,
                    failureBlock: failureBlock
                )
            } else {
                AppEnvironment.current.dataCenter.reply(
                    topic: viewModel.topic,
                    text: processedContent,
                    successblock: successBlock,
                    failureBlock: failureBlock
                )
            }

            composeViewController.dismiss(animated: true, completion: nil)
        @unknown default:
            break
        }
    }
}

extension ReplyViewController: MahjongFaceInputViewDelegate {
    func mahjongFaceInputView(_ inputView: MahjongFaceInputView, didTapItem item: MahjongFaceInputView.Category.Item) {
        let attachment = MahjongFaceTextAttachment(
            tag: item.id,
            image: JTSAnimatedGIFUtility.animatedImage(withAnimatedGIFURL: item.url)
        )

        let safeRange = clampedSelectedRange()
        textView.textStorage.replaceCharacters(in: safeRange, with: NSAttributedString(attachment: attachment))
        textView.selectedRange = NSRange(location: safeRange.location + 1, length: 0)
        textView.s1_resetToReplyStyle()
    }

    func mahjongFaceInputViewDidTapDeleteButton(_ inputView: MahjongFaceInputView) {
        var range = clampedSelectedRange()
        if range.length == 0 {
            guard range.location > 0 else { return }
            range.location -= 1
            range.length = 1
        }
        textView.textStorage.deleteCharacters(in: range)
        textView.selectedRange = NSRange(location: range.location, length: 0)
    }
}

// MARK: - ReplyAccessoryViewDelegate

extension ReplyViewController: ReplyAccessoryViewDelegate {
    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedMahjongFaceButton button: UIButton) {
        UIView.transition(with: button, duration: 0.18, options: [.transitionCrossDissolve], animations: {
            if self.inputView != nil {
                button.setImage(UIImage(named: "MahjongFaceButton"), for: .normal)
                self.inputView = nil
            } else {
                button.setImage(UIImage(named: "KeyboardButton"), for: .normal)
                self.inputView = self.mahjongFaceInputView
            }
        }, completion: nil)
        reloadInputViews()
    }

    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedMarkSpoilerButton button: UIButton) {
        insertMarkWithAPart("[color=LemonChiffon]", andBPart: "[/color]")
    }

    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedUploadImageButton button: UIButton) {
        guard !replyAccessoryView.isUploadingImage else { return }
        if self.inputView != nil {
            self.inputView = nil
            replyAccessoryView.resetFaceButton()
            reloadInputViews()
        }
        presentImageUploadSourceSheet(from: button)
    }

//    func insertQuoteMark(_: UIButton) {
//        insertMarkWithAPart("[quote]", andBPart: "[/quote]")
//    }
//
//    func insertBoldMark(_: UIButton) {
//        insertMarkWithAPart("[b]", andBPart: "[/b]")
//    }
//
//    func insertDeleteMark(_: UIButton) {
//        insertMarkWithAPart("[s]", andBPart: "[/s]")
//    }
}

// MARK: - Helper

extension ReplyViewController {
    private func clampedSelectedRange() -> NSRange {
        let totalLength = textView.textStorage.length
        let raw = textView.selectedRange
        let location = min(max(0, raw.location), totalLength)
        let length = min(max(0, raw.length), totalLength - location)
        return NSRange(location: location, length: length)
    }

    private func insertMarkWithAPart(_ aPart: NSString, andBPart bPart: NSString) {
        let selectedRange = clampedSelectedRange()
        let aPartLenght = aPart.length
        if selectedRange.length == 0 {
            let wholeMark = aPart.appending(bPart as String)
            textView.textStorage.insert(NSAttributedString(string: wholeMark), at: selectedRange.location)
        } else {
            textView.textStorage.insert(NSAttributedString(string: bPart as String), at: selectedRange.location + selectedRange.length)
            textView.textStorage.insert(NSAttributedString(string: aPart as String), at: selectedRange.location)
        }
        textView.selectedRange = NSRange(location: selectedRange.location + aPartLenght, length: selectedRange.length)
        textView.s1_resetToReplyStyle()
    }

    private func insertTextAtCursor(_ text: String) {
        let selectedRange = clampedSelectedRange()
        textView.textStorage.replaceCharacters(in: selectedRange, with: NSAttributedString(string: text))
        let newLocation = selectedRange.location + (text as NSString).length
        textView.selectedRange = NSRange(location: newLocation, length: 0)
        textView.s1_resetToReplyStyle()
    }
}

// MARK: - Image Upload

extension ReplyViewController: UIImagePickerControllerDelegate, UINavigationControllerDelegate {

    private func presentImageUploadSourceSheet(from sourceButton: UIButton) {
        guard viewModel.topic.fID != nil else {
            Toast.shared.post(message: "缺少版块信息，暂无法上传图片", duration: .second(2.0))
            return
        }

        let sheet = UIAlertController(title: "上传图片到论坛", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "从相册选择（支持多选）", style: .default) { [weak self] _ in
            self?.presentPhotoLibraryPicker()
        })

        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            sheet.addAction(UIAlertAction(title: "拍照上传", style: .default) { [weak self] _ in
                self?.presentCameraPicker()
            })
        }

        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))

        if let popover = sheet.popoverPresentationController {
            popover.sourceView = sourceButton
            popover.sourceRect = sourceButton.bounds
        }
        present(sheet, animated: true, completion: nil)
    }

    private func presentPhotoLibraryPicker() {
        if #available(iOS 14.0, *) {
            var configuration = PHPickerConfiguration()
            configuration.filter = .images
            configuration.selectionLimit = 4
            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = self
            present(picker, animated: true, completion: nil)
        } else {
            let picker = UIImagePickerController()
            picker.sourceType = .photoLibrary
            picker.delegate = self
            present(picker, animated: true, completion: nil)
        }
    }

    private func presentCameraPicker() {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        present(picker, animated: true, completion: nil)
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
        guard let forumID = viewModel.topic.fID?.intValue else {
            Toast.shared.post(message: "缺少版块 ID，无法上传", duration: .second(2.0))
            return
        }
        let topicID = Int(truncating: viewModel.topic.topicID)

        replyAccessoryView.isUploadingImage = true
        Toast.shared.post(message: "正在准备上传…", duration: .forever)

        let proceedWithContext: (ReplyUploadContext) -> Void = { [weak self] context in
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
            proceedWithContext(context)
        } else {
            AppEnvironment.current.apiService.fetchReplyUploadContext(forumID: forumID, topicID: topicID) { [weak self] result in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    switch result {
                    case let .success(context):
                        self.cachedUploadContext = context
                        proceedWithContext(context)
                    case let .failure(error):
                        self.replyAccessoryView.isUploadingImage = false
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
            guard let jpegData = Self.compressImageForUpload(image, maxBytes: maxBytes) else {
                DispatchQueue.main.async {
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
                let fileName = "s1_upload_\(Int(Date().timeIntervalSince1970))_\(fileIndex).jpg"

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
                            S1LogWarn("[Upload] Image \(currentStep) failed: \(error)")
                            if !didRefreshContext && error.localizedDescription.contains("hash") {
                                S1LogInfo("[Upload] Retrying with refreshed upload context")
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

    static func compressImageForUpload(_ image: UIImage, maxBytes: Int) -> Data? {
        func resizeIfNeeded(_ source: UIImage, maxDimension: CGFloat) -> UIImage {
            let size = source.size
            let longestSide = max(size.width, size.height)
            guard longestSide > maxDimension else { return source }
            let scale = maxDimension / longestSide
            let newSize = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
            return renderer.image { _ in
                source.draw(in: CGRect(origin: .zero, size: newSize))
            }
        }

        for maxDim in [CGFloat(2048.0), CGFloat(1600.0), CGFloat(1280.0)] {
            let candidate = resizeIfNeeded(image, maxDimension: maxDim)
            var quality: CGFloat = 0.82
            while quality >= 0.3 {
                if let data = candidate.jpegData(compressionQuality: quality), data.count <= maxBytes {
                    return data
                }
                quality -= 0.14
            }
        }

        return resizeIfNeeded(image, maxDimension: 1024.0).jpegData(compressionQuality: 0.35)
    }

    @available(iOS 14.0, *)
    static func loadImages(from results: [PHPickerResult], completion: @escaping ([UIImage]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var loadedImages = Array<UIImage?>(repeating: nil, count: results.count)

        for (idx, item) in results.enumerated() {
            let provider = item.itemProvider
            group.enter()
            if provider.hasItemConformingToTypeIdentifier("public.image") {
                provider.loadDataRepresentation(forTypeIdentifier: "public.image") { data, error in
                    if let data = data, let image = UIImage(data: data) {
                        lock.lock()
                        loadedImages[idx] = image
                        lock.unlock()
                        group.leave()
                        return
                    }
                    if let error = error {
                        S1LogWarn("[PhotoPicker] loadDataRepresentation failed at \(idx): \(error)")
                    }
                    if provider.canLoadObject(ofClass: UIImage.self) {
                        provider.loadObject(ofClass: UIImage.self) { object, objError in
                            if let image = object as? UIImage {
                                lock.lock()
                                loadedImages[idx] = image
                                lock.unlock()
                            } else if let objError = objError {
                                S1LogWarn("[PhotoPicker] loadObject fallback failed at \(idx): \(objError)")
                            }
                            group.leave()
                        }
                    } else {
                        group.leave()
                    }
                }
            } else if provider.canLoadObject(ofClass: UIImage.self) {
                provider.loadObject(ofClass: UIImage.self) { object, objError in
                    if let image = object as? UIImage {
                        lock.lock()
                        loadedImages[idx] = image
                        lock.unlock()
                    } else if let objError = objError {
                        S1LogWarn("[PhotoPicker] loadObject failed at \(idx): \(objError)")
                    }
                    group.leave()
                }
            } else {
                S1LogWarn("[PhotoPicker] Item \(idx) has no supported image representation")
                group.leave()
            }
        }

        group.notify(queue: .main) {
            completion(loadedImages.compactMap { $0 })
        }
    }
}

@available(iOS 14.0, *)
extension ReplyViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self, !results.isEmpty else { return }
            Self.loadImages(from: results) { [weak self] validImages in
                self?.uploadSelectedImages(validImages)
            }
        }
    }
}

private extension UITextView {
    func s1_resetToReplyStyle() {
        let allTextRange = NSRange(location: 0, length: textStorage.length)
        textStorage.removeAttribute(.font, range: allTextRange)
        textStorage.addAttribute(.font, value: UIFont.systemFont(ofSize: 17.0), range: allTextRange)
        textStorage.removeAttribute(.foregroundColor, range: allTextRange)
        textStorage.addAttribute(.foregroundColor, value: AppEnvironment.current.colorManager.colorForKey("reply.text"), range: allTextRange)
        font = UIFont.systemFont(ofSize: 17.0)
        textColor = AppEnvironment.current.colorManager.colorForKey("reply.text")
    }
}
