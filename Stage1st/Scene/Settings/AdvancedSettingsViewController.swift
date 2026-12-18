//
//  AdvancedSettingsViewController.swift
//  Stage1st
//
//  Created by Zheng Li on 16/02/2017.
//  Copyright © 2017 Renaissance. All rights reserved.
//

import QuickTableViewController
import Ainoaibo

final class AdvancedSettingsViewController: QuickTableViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "高级设置"
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateTable()
    }

    func updateTable() {
        let settings = AppEnvironment.current.settings

        let connectionSection = Section(
            title: "连接与安全验证",
            rows: [
                NavigationRow(
                    text: "服务器域名",
                    detailText: .subtitle(AppEnvironment.current.serverAddress.main),
                    action: { [weak self] _ in self?.presentDomainSelector() }
                ),
                TapActionRow(
                    text: "网页安全验证 / 同步 Cookie",
                    action: { [weak self] _ in self?.openManualWAFVerification() }
                ),
                TapActionRow(
                    text: "使用网页登录论坛",
                    action: { [weak self] _ in self?.openWebLogin() }
                ),
                TapActionRow(
                    text: "清除当前站点 Cookie",
                    action: { [weak self] _ in self?.clearForumCookies() }
                ),
                NavigationRow(
                    text: "查看运行日志",
                    detailText: .none,
                    action: { [weak self] _ in self?.openLogViewer() }
                ),
            ],
            footer: "遇到论坛验证码拦截时，App 会自动弹出内置网页供手动验证并同步 Cookie；也可以在此手动切换域名或同步登录态。"
        )

        let hideStickTopicsSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.HideStickTopicsRow.header", comment: ""),
            rows: [],
            footer: NSLocalizedString("AdvancedSettingsViewController.HideStickTopicsRow.footer", comment: "")
        )

        hideStickTopicsSection.rows.append(SwitchRow(
            text: NSLocalizedString("AdvancedSettingsViewController.HideStickTopicsRow.title", comment: ""),
            switchValue: settings.hideStickTopics.value,
            action: { row in settings.hideStickTopics.value = (row as! SwitchRow).switchValue }
        ))

        let reverseFloorSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.ReverseFloorActionRow.header", comment: ""),
            rows: [],
            footer: NSLocalizedString("AdvancedSettingsViewController.ReverseFloorActionRow.footer", comment: "")
        )

        reverseFloorSection.rows.append(SwitchRow(
            text: NSLocalizedString("AdvancedSettingsViewController.ReverseFloorActionRow.title", comment: ""),
            switchValue: settings.reverseAction.value,
            action: { row in settings.reverseAction.value = (row as! SwitchRow).switchValue }
        ))

        let shareWithoutImageSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.ShareWithoutImageRow.header", comment: ""),
            rows: [],
            footer: ""
        )

        shareWithoutImageSection.rows.append(SwitchRow(
            text: NSLocalizedString("AdvancedSettingsViewController.ShareWithoutImageRow.title", comment: ""),
            switchValue: settings.shareWithoutImage.value,
            action: { row in settings.shareWithoutImage.value = (row as! SwitchRow).switchValue }
        ))

        let tapticFeedbackSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.TapticFeedbackRow.header", comment: ""),
            rows: [],
            footer: ""
        )

        tapticFeedbackSection.rows.append(SwitchRow(
            text: NSLocalizedString("AdvancedSettingsViewController.TapticFeedbackRow.title", comment: ""),
            switchValue: settings.tapticFeedbackForForumSwitch.value,
            action: { row in settings.tapticFeedbackForForumSwitch.value = (row as! SwitchRow).switchValue }
        ))

        let nightNodeGestureSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.NightNodeGestureRow.header", comment: ""),
            rows: [],
            footer: ""
        )

        nightNodeGestureSection.rows.append(SwitchRow(
            text: NSLocalizedString("AdvancedSettingsViewController.NightNodeGestureRow.title", comment: ""),
            switchValue: settings.gestureControledNightModeSwitch.value,
            action: { row in settings.gestureControledNightModeSwitch.value = (row as! SwitchRow).switchValue }
        ))

        let openPasteboardSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.OpenPasteboardRow.header", comment: ""),
            rows: [
                SwitchRow(
                    text: NSLocalizedString("AdvancedSettingsViewController.OpenPasteboardRow.title", comment: ""),
                    switchValue: settings.enableOpenPasteboardLink.value,
                    action: { row in settings.enableOpenPasteboardLink.value = (row as! SwitchRow).switchValue }
                )
            ],
            footer: ""
        )

        let showFilledBellIconSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.ShowFilledBellIconRow.header", comment: ""),
            rows: [
                SwitchRow(
                    text: NSLocalizedString("AdvancedSettingsViewController.ShowFilledBellIconRow.title", comment: ""),
                    switchValue: settings.showFilledBellIcon.value,
                    action: { row in settings.showFilledBellIcon.value = (row as! SwitchRow).switchValue }
                )
            ],
            footer: NSLocalizedString("AdvancedSettingsViewController.ShowFilledBellIconRow.footer", comment: "")
        )

        let resetSection = Section(
            title: NSLocalizedString("AdvancedSettingsViewController.ResetSettingsRow.header", comment: ""),
            rows: [],
            footer: NSLocalizedString("AdvancedSettingsViewController.ResetSettingsRow.footer", comment: "")
        )

        resetSection.rows.append(TapActionRow(
            text: NSLocalizedString("AdvancedSettingsViewController.ResetSettingsRow.title", comment: ""),
            action: { [weak self] row in self?.resetDefaultSettings(row) }
        ))

        tableContents = [
            connectionSection,
            hideStickTopicsSection,
            reverseFloorSection,
            shareWithoutImageSection,
            tapticFeedbackSection,
            nightNodeGestureSection,
            openPasteboardSection,
            showFilledBellIconSection,
            resetSection
        ]
    }

    private func presentDomainSelector() {
        let current = AppEnvironment.current.serverAddress.main
        let alert = UIAlertController(
            title: "选择或自定义服务器域名",
            message: "当前：\(current)",
            preferredStyle: .actionSheet
        )

        for preset in ServerAddress.presets {
            let title = (preset == current) ? "✓ \(preset)" : preset
            alert.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                AppEnvironment.current.updateCustomServerBaseURL(preset)
                Toast.shared.post(message: "已切换域名：\(preset)", duration: .second(2.0))
                self?.updateTable()
            })
        }

        alert.addAction(UIAlertAction(title: "自定义域名…", style: .default) { [weak self] _ in
            self?.presentCustomDomainInput()
        })

        if AppEnvironment.current.settings.customServerBaseURL.value != nil {
            alert.addAction(UIAlertAction(title: "恢复默认域名", style: .destructive) { [weak self] _ in
                AppEnvironment.current.updateCustomServerBaseURL(nil)
                Toast.shared.post(message: "已恢复默认域名", duration: .second(2.0))
                self?.updateTable()
            })
        }

        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))

        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true, completion: nil)
    }

    private func presentCustomDomainInput() {
        let alert = UIAlertController(
            title: "自定义服务器地址",
            message: "请输入完整论坛地址（例如 https://stage1st.com/2b）",
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.placeholder = "https://stage1st.com/2b"
            textField.text = AppEnvironment.current.serverAddress.main
            textField.keyboardType = .URL
            textField.autocorrectionType = .no
            textField.autocapitalizationType = .none
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self] _ in
            guard let input = alert.textFields?.first?.text,
                  let normalized = ServerAddress.normalizedBaseURL(input) else {
                Toast.shared.post(message: "域名格式无效，请检查后重试", duration: .second(2.0))
                return
            }
            AppEnvironment.current.updateCustomServerBaseURL(normalized)
            Toast.shared.post(message: "已更新域名：\(normalized)", duration: .second(2.0))
            self?.updateTable()
        })
        present(alert, animated: true, completion: nil)
    }

    private func openManualWAFVerification() {
        let targetURL = NetworkSessionPolicy.wafVerifyURL()
        WAFChallengeCoordinator.shared.presentManual(mode: .wafVerification(targetURL: targetURL, alreadyLoaded: false), from: self) { passed in
            if passed {
                Toast.shared.post(message: "安全验证完成，Cookie 已同步", duration: .second(1.8))
            }
        }
    }

    private func openWebLogin() {
        WAFChallengeCoordinator.shared.presentManual(mode: .webLogin, from: self) { passed in
            if passed {
                Toast.shared.post(message: "网页登录态已同步", duration: .second(1.8))
            }
        }
    }

    private func clearForumCookies() {
        CookieSyncManager.shared.clearForumCookies {
            AppEnvironment.current.settings.removeValue(for: .currentUsername)
            AppEnvironment.current.dataCenter.formhash.value = nil
            WebKitBridgeTransport.shared.invalidateOrigin()
            NotificationCenter.default.post(name: DiscuzClient.loginStatusDidChangeNotification, object: nil)
            Toast.shared.post(message: "已清除站点 Cookie，请重新登录", duration: .second(2.0))
        }
    }

    private func openLogViewer() {
        navigationController?.pushViewController(DebugLogViewController(), animated: true)
    }

    private func resetDefaultSettings(_: Row) {
        let settings = AppEnvironment.current.settings
        settings.removeValue(for: .reverseAction)
        settings.removeValue(for: .hideStickTopics)
        settings.removeValue(for: .shareWithoutImage)
        settings.removeValue(for: .tapticFeedbackForForumSwitch)
        settings.removeValue(for: .gestureControledNightModeSwitch)
        settings.removeValue(for: .showFilledBellIcon)
        updateTable()
    }
}

final class DebugViewController: QuickTableViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        tableContents = [
            Section(title: "Logging", rows: [
                TapActionRow(text: "Logs", action: showLoggingViewController),
            ]),
        ]
    }

    private func showLoggingViewController(_: Row) {
    }
}
