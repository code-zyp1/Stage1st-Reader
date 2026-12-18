//
//  ReplyAccessaryView.swift
//  Stage1st
//
//  Created by Zheng Li on 2/12/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import UIKit
import SnapKit

protocol ReplyAccessoryViewDelegate: AnyObject {
    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedMahjongFaceButton button: UIButton)
    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedMarkSpoilerButton button: UIButton)
    func accessoryView(_ accessoryView: ReplyAccessoryView, didTappedUploadImageButton button: UIButton)
}

class ReplyAccessoryView: UIView {
    let toolBar = UIToolbar(frame: .zero)
    private let faceButton = UIButton(type: .system)
    private let spoilerButton = UIButton(type: .system)
    private let imageButton = UIButton(type: .system)
    private let uploadIndicator = UIActivityIndicatorView(style: .medium)

    weak var delegate: ReplyAccessoryViewDelegate?

    var isUploadingImage: Bool = false {
        didSet {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.imageButton.isEnabled = !self.isUploadingImage
                if self.isUploadingImage {
                    self.imageButton.setImage(nil, for: .normal)
                    self.uploadIndicator.startAnimating()
                } else {
                    self.uploadIndicator.stopAnimating()
                    self.imageButton.setImage(UIImage(systemName: "photo"), for: .normal)
                }
            }
        }
    }

    // MARK: - Life Cycle
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 40))

        // Setup faceButton
        faceButton.frame = CGRect(x: 0, y: 0, width: 44, height: 36)
        faceButton.setImage(UIImage(named: "MahjongFaceButton"), for: .normal)
        faceButton.addTarget(self, action: #selector(ReplyAccessoryView.toggleFace(_:)), for: .touchUpInside)
        let faceItem = UIBarButtonItem(customView: faceButton)

        // Setup imageButton
        imageButton.frame = CGRect(x: 0, y: 0, width: 44, height: 36)
        imageButton.setImage(UIImage(systemName: "photo"), for: .normal)
        imageButton.accessibilityLabel = "上传图片"
        imageButton.addTarget(self, action: #selector(ReplyAccessoryView.uploadImage(_:)), for: .touchUpInside)
        uploadIndicator.hidesWhenStopped = true
        imageButton.addSubview(uploadIndicator)
        uploadIndicator.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }
        let imageItem = UIBarButtonItem(customView: imageButton)

        // Setup spoilerButton
        spoilerButton.frame = CGRect(x: 0, y: 0, width: 44, height: 36)
        spoilerButton.setTitle("H", for: .normal)
        spoilerButton.addTarget(self, action: #selector(ReplyAccessoryView.insertSpoilerMark(_:)), for: .touchUpInside)
        let spoilerItem = UIBarButtonItem(customView: spoilerButton)

        // Setup toolBar
        let fixItem1 = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
        fixItem1.width = 24.0
        let fixItem2 = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
        fixItem2.width = 24.0
        let flexItem = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        toolBar.setItems([flexItem, spoilerItem, fixItem1, imageItem, fixItem2, faceItem, flexItem], animated: false)
        addSubview(toolBar)

        toolBar.snp.makeConstraints { (make) in
            make.edges.equalTo(self)
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func animateButtonTap(_ button: UIButton) {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        UIView.animate(withDuration: 0.08, animations: {
            button.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        }, completion: { _ in
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                usingSpringWithDamping: 0.65,
                initialSpringVelocity: 0.4,
                options: [.allowUserInteraction],
                animations: {
                    button.transform = .identity
                },
                completion: nil
            )
        })
    }
}

// MARK: - Actions

extension ReplyAccessoryView {
    @objc func toggleFace(_ button: UIButton) {
        animateButtonTap(button)
        self.delegate?.accessoryView(self, didTappedMahjongFaceButton: button)
    }

    @objc func insertSpoilerMark(_ button: UIButton) {
        animateButtonTap(button)
        self.delegate?.accessoryView(self, didTappedMarkSpoilerButton: button)
    }

    @objc func uploadImage(_ button: UIButton) {
        animateButtonTap(button)
        self.delegate?.accessoryView(self, didTappedUploadImageButton: button)
    }

    func resetFaceButton() {
        faceButton.setImage(UIImage(named: "MahjongFaceButton"), for: .normal)
    }
}
