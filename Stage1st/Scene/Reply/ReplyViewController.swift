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
            draftDelegate?.replyViewController(self, didCancelledWith: attributedDraft)

            composeViewController.dismiss(animated: true, completion: nil)
        case .posted:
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
                    Toast.shared.post(message: "回复失败", duration: .second(2.5))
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

        // Insert Mahjong Face Attachment
        textView.textStorage.insert(NSAttributedString(attachment: attachment), at: textView.selectedRange.location)
        // Move selection location
        textView.selectedRange = NSRange(location: textView.selectedRange.location + 1, length: textView.selectedRange.length)
        // Reset Text Style
        textView.s1_resetToReplyStyle()
    }

    func mahjongFaceInputViewDidTapDeleteButton(_ inputView: MahjongFaceInputView) {
        var range = textView.selectedRange
        if range.length == 0 && range.location > 0 {
            range.location -= 1
            range.length = 1
        }
        textView.selectedRange = range
        textView.textStorage.deleteCharacters(in: textView.selectedRange)
        textView.selectedRange = NSRange(location: textView.selectedRange.location, length: 0)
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
    private func insertMarkWithAPart(_ aPart: NSString, andBPart bPart: NSString) {
        let selectedRange = textView.selectedRange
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
        let selectedRange = textView.selectedRange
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
        guard !images.isEmpty else { return }
        guard let forumID = viewModel.topic.fID?.intValue else {
            Toast.shared.post(message: "缺少版块 ID，无法上传", duration: .second(2.0))
            return
        }
        let topicID = Int(truncating: viewModel.topic.topicID)

        replyAccessoryView.isUploadingImage = true
        Toast.shared.post(message: "正在准备上传…", duration: .forever)

        let proceedWithContext: (ReplyUploadContext) -> Void = { [weak self] context in
            self?.uploadImagesSequentially(images, index: 0, forumID: forumID, context: context, uploadedCount: 0)
        }

        if let context = cachedUploadContext {
            proceedWithContext(context)
        } else {
            AppEnvironment.current.apiService.fetchReplyUploadContext(forumID: forumID, topicID: topicID) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case let .success(context):
                    self.cachedUploadContext = context
                    proceedWithContext(context)
                case let .failure(error):
                    self.replyAccessoryView.isUploadingImage = false
                    Toast.shared.post(message: error.localizedDescription, duration: .second(2.5))
                }
            }
        }
    }

    private func uploadImagesSequentially(
        _ images: [UIImage],
        index: Int,
        forumID: Int,
        context: ReplyUploadContext,
        uploadedCount: Int
    ) {
        guard index < images.count else {
            replyAccessoryView.isUploadingImage = false
            if uploadedCount > 0 {
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(.success)
                Toast.shared.post(message: "已上传 \(uploadedCount) 张图片", duration: .second(2.0))
            } else {
                Toast.shared.post(message: "未能成功上传图片", duration: .second(2.0))
            }
            return
        }

        let currentStep = index + 1
        Toast.shared.post(message: "正在上传图片 (\(currentStep)/\(images.count))…", duration: .forever)

        let maxBytes = max(512 * 1024, (context.sizeLimitMB * 1024 * 1024) - 256 * 1024)
        let image = images[index]

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard let jpegData = Self.compressImageForUpload(image, maxBytes: maxBytes) else {
                DispatchQueue.main.async {
                    Toast.shared.post(message: "第 \(currentStep) 张图片压缩失败，已跳过", duration: .second(1.8))
                    self.uploadImagesSequentially(images, index: index + 1, forumID: forumID, context: context, uploadedCount: uploadedCount)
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
                    switch result {
                    case let .success(aid):
                        let prefix = self.textView.text.isEmpty || self.textView.text.hasSuffix("\n") ? "" : "\n"
                        self.insertTextAtCursor("\(prefix)[attachimg]\(aid)[/attachimg]\n")
                        self.uploadImagesSequentially(images, index: index + 1, forumID: forumID, context: context, uploadedCount: uploadedCount + 1)
                    case let .failure(error):
                        S1LogWarn("[Upload] Image \(currentStep) failed: \(error)")
                        Toast.shared.post(message: "第 \(currentStep) 张上传失败：\(error.localizedDescription)", duration: .second(2.2))
                        self.uploadImagesSequentially(images, index: index + 1, forumID: forumID, context: context, uploadedCount: uploadedCount)
                    }
                }
            }
        }
    }

    private static func compressImageForUpload(_ image: UIImage, maxBytes: Int) -> Data? {
        let maxDimension: CGFloat = 2048.0
        var targetImage = image

        let size = image.size
        let longestSide = max(size.width, size.height)
        if longestSide > maxDimension {
            let scale = maxDimension / longestSide
            let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
            targetImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        }

        var quality: CGFloat = 0.85
        while quality >= 0.3 {
            if let data = targetImage.jpegData(compressionQuality: quality), data.count <= maxBytes {
                return data
            }
            quality -= 0.12
        }

        return targetImage.jpegData(compressionQuality: 0.25)
    }
}

@available(iOS 14.0, *)
extension ReplyViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self, !results.isEmpty else { return }

            let group = DispatchGroup()
            var loadedImages = Array<UIImage?>(repeating: nil, count: results.count)

            for (idx, item) in results.enumerated() {
                if item.itemProvider.canLoadObject(ofClass: UIImage.self) {
                    group.enter()
                    item.itemProvider.loadObject(ofClass: UIImage.self) { object, _ in
                        if let image = object as? UIImage {
                            loadedImages[idx] = image
                        }
                        group.leave()
                    }
                }
            }

            group.notify(queue: .main) { [weak self] in
                let validImages = loadedImages.compactMap { $0 }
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
