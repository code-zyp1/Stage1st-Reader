//
//  TopicComposeViewController.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/6/10.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation
import Fuzi

final class TopicComposeViewController: UIViewController {

    let forumID: Int

    let textField = S1TextField()
    let separatorView = SeparatorView()
    let textView = UITextView()

    let hud = Hud()
    private var isSubmitting = false

    init(forumID: Int) {
        assert(forumID != 0)
        self.forumID = forumID
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: NSLocalizedString("Submit", comment: ""),
            style: .done,
            target: self,
            action: #selector(submitAction)
        )
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: NSLocalizedString("Close", comment: ""),
            style: .plain,
            target: self,
            action: #selector(closeAction)
        )
        navigationItem.title = "创建主题"

        let colorManager = AppEnvironment.current.colorManager
        let isDark = colorManager.isDarkTheme()
        let bgColor = colorManager.colorForKey("reply.background")
        let textColor = colorManager.colorForKey("reply.text")
        let tintColor = colorManager.colorForKey("reply.tint")

        overrideUserInterfaceStyle = isDark ? .dark : .light
        view.backgroundColor = bgColor

        textField.placeholder = "标题"
        textField.backgroundColor = bgColor
        textField.textColor = textColor
        textField.tintColor = tintColor
        textField.keyboardAppearance = isDark ? .dark : .default
        view.addSubview(textField)

        view.addSubview(separatorView)

        textView.backgroundColor = bgColor
        textView.textColor = textColor
        textView.tintColor = tintColor
        textView.font = UIFont.systemFont(ofSize: 16.0)
        textView.keyboardAppearance = isDark ? .dark : .default
        view.addSubview(textView)

        view.addSubview(hud)

        textField.snp.makeConstraints { (make) in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalTo(view)
            make.height.equalTo(44.0)
        }

        separatorView.snp.makeConstraints { (make) in
            make.top.equalTo(textField.snp.bottom)
            make.leading.trailing.equalTo(view)
        }

        textView.snp.makeConstraints { (make) in
            make.leading.trailing.equalTo(view)
            make.top.equalTo(separatorView.snp.bottom)
            make.bottom.equalTo(view)
        }

        hud.snp.makeConstraints { (make) in
            make.center.equalTo(self.view)
        }
    }
}

extension TopicComposeViewController {

    @objc
    func submitAction() {
        guard !isSubmitting else { return }
        let subject = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let message = (textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty else {
            hud.show(message: "请输入标题")
            hud.hide(delay: 1.5)
            return
        }
        guard !message.isEmpty else {
            hud.show(message: "请输入正文内容")
            hud.hide(delay: 1.5)
            return
        }
        guard let formhash = AppEnvironment.current.dataCenter.formhash.value, !formhash.isEmpty else {
            hud.show(message: "缺少校验码（formhash），请先登录并刷新版块")
            hud.hide(delay: 2.0)
            return
        }

        isSubmitting = true
        navigationItem.rightBarButtonItem?.isEnabled = false
        view.endEditing(true)
        hud.showLoadingIndicator()
        AppEnvironment.current.apiService.newTopic(
            forumID: self.forumID,
            typeID: 0,
            formhash: formhash,
            subject: subject,
            message: textView.text ?? "",
            saveAsDraft: false,
            noticeUser: true
        ) { [weak self] (result) in
            guard let strongSelf = self else { return }
            DispatchQueue.main.async {
                strongSelf.isSubmitting = false
                strongSelf.navigationItem.rightBarButtonItem?.isEnabled = true
                switch result {
                case .success:
                    strongSelf.hud.hide(delay: 0.0)
                    Toast.shared.post(message: "发帖成功", duration: .second(2.0))
                    strongSelf.dismiss(animated: true, completion: nil)
                case .failure(let error):
                    strongSelf.hud.show(message: error.localizedDescription)
                    strongSelf.hud.hide(delay: 2.2)
                }
            }
        }
    }

    @objc
    func closeAction() {
        self.dismiss(animated: true, completion: nil)
    }
}
