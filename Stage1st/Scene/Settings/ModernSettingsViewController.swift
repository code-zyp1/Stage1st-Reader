//
//  ModernSettingsViewController.swift
//  Stage1st
//
//  Modern inset-grouped Settings interface preserving the app's ColorManager theme
//  while surfacing domain management, WAF verification, web login, logs, and smooth animations.
//

import UIKit
import WebKit
import Combine
import SnapKit
import AcknowList
import Ainoaibo
import Files

private final class SettingsIconBadgeView: UIView {
    private let imageView = UIImageView()

    init(symbolName: String, backgroundColor: UIColor) {
        super.init(frame: .zero)
        self.backgroundColor = backgroundColor
        layer.cornerRadius = 7.0
        layer.cornerCurve = .continuous

        imageView.image = UIImage(systemName: symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        imageView.tintColor = .white
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        imageView.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.width.height.equalTo(16)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class ModernSettingsRowCell: UITableViewCell {
    static let reuseID = "ModernSettingsRowCell"

    private let badgeContainer = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let valueLabel = UILabel()
    private let toggleSwitch = UISwitch()
    private var switchHandler: ((Bool) -> Void)?
    private var textTrailingToSwitch: Constraint?
    private var textTrailingToValue: Constraint?
    private var textTrailingToEdge: Constraint?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        contentView.addSubview(badgeContainer)
        badgeContainer.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(16)
            make.centerY.equalToSuperview()
            make.width.height.equalTo(28)
        }

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        titleLabel.font = UIFont.systemFont(ofSize: 16, weight: .regular)
        subtitleLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        valueLabel.font = UIFont.systemFont(ofSize: 15, weight: .regular)
        valueLabel.textAlignment = .right
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        toggleSwitch.addTarget(self, action: #selector(switchChanged(_:)), for: .valueChanged)

        contentView.addSubview(valueLabel)
        contentView.addSubview(toggleSwitch)
        contentView.addSubview(textStack)

        toggleSwitch.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-16)
            make.centerY.equalToSuperview()
        }

        valueLabel.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-12)
            make.centerY.equalToSuperview()
            make.width.lessThanOrEqualTo(150)
        }

        textStack.snp.makeConstraints { make in
            make.leading.equalTo(badgeContainer.snp.trailing).offset(12)
            self.textTrailingToSwitch = make.trailing.lessThanOrEqualTo(toggleSwitch.snp.leading).offset(-8).constraint
            self.textTrailingToValue = make.trailing.lessThanOrEqualTo(valueLabel.snp.leading).offset(-8).constraint
            self.textTrailingToEdge = make.trailing.lessThanOrEqualToSuperview().offset(-16).constraint
            make.top.equalToSuperview().offset(10)
            make.bottom.equalToSuperview().offset(-10)
        }
        textTrailingToSwitch?.deactivate()
        textTrailingToValue?.deactivate()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        subtitle: String? = nil,
        value: String? = nil,
        symbolName: String,
        badgeColor: UIColor,
        showChevron: Bool = false,
        switchState: Bool? = nil,
        switchEnabled: Bool = true,
        onSwitch: ((Bool) -> Void)? = nil
    ) {
        badgeContainer.subviews.forEach { $0.removeFromSuperview() }
        let badge = SettingsIconBadgeView(symbolName: symbolName, backgroundColor: badgeColor)
        badgeContainer.addSubview(badge)
        badge.snp.makeConstraints { make in make.edges.equalToSuperview() }

        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = (subtitle == nil || subtitle?.isEmpty == true)

        if let switchState = switchState {
            toggleSwitch.isHidden = false
            toggleSwitch.isOn = switchState
            toggleSwitch.isEnabled = switchEnabled
            toggleSwitch.onTintColor = AppEnvironment.current.colorManager.colorForKey("appearance.switch.tint")
            switchHandler = onSwitch
            valueLabel.isHidden = true
            accessoryType = .none
            selectionStyle = .none
            textTrailingToValue?.deactivate()
            textTrailingToEdge?.deactivate()
            textTrailingToSwitch?.activate()
        } else {
            toggleSwitch.isHidden = true
            switchHandler = nil
            let hasValue = !(value?.isEmpty ?? true)
            valueLabel.isHidden = !hasValue
            valueLabel.text = value
            accessoryType = showChevron ? .disclosureIndicator : .none
            selectionStyle = .default
            textTrailingToSwitch?.deactivate()
            if hasValue {
                textTrailingToEdge?.deactivate()
                textTrailingToValue?.activate()
            } else {
                textTrailingToValue?.deactivate()
                textTrailingToEdge?.activate()
            }
        }

        applyColors()
    }

    private func applyColors() {
        let isDark = AppEnvironment.current.colorManager.isDarkTheme()
        backgroundColor = isDark ? UIColor.secondarySystemGroupedBackground : UIColor.systemBackground
        titleLabel.textColor = isDark ? UIColor.label : UIColor.label
        subtitleLabel.textColor = UIColor.secondaryLabel
        valueLabel.textColor = UIColor.secondaryLabel
    }

    @objc private func switchChanged(_ sender: UISwitch) {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        switchHandler?(sender.isOn)
    }
}

private final class AccountStatusCardCell: UITableViewCell {
    static let reuseID = "AccountStatusCardCell"

    private let avatarView = UIView()
    private let avatarIcon = UIImageView()
    private let nameLabel = UILabel()
    private let hintLabel = UILabel()
    private let statusPill = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        avatarView.layer.cornerRadius = 24
        avatarView.layer.cornerCurve = .continuous
        contentView.addSubview(avatarView)
        avatarView.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(16)
            make.top.equalToSuperview().offset(14)
            make.bottom.equalToSuperview().offset(-14)
            make.width.height.equalTo(48)
        }

        avatarIcon.contentMode = .scaleAspectFit
        avatarIcon.tintColor = .white
        avatarView.addSubview(avatarIcon)
        avatarIcon.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.width.height.equalTo(24)
        }

        nameLabel.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        hintLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        hintLabel.textColor = .secondaryLabel

        let stack = UIStackView(arrangedSubviews: [nameLabel, hintLabel])
        stack.axis = .vertical
        stack.spacing = 3

        statusPill.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        statusPill.textAlignment = .center
        statusPill.layer.cornerRadius = 11
        statusPill.layer.masksToBounds = true

        contentView.addSubview(statusPill)
        statusPill.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-16)
            make.centerY.equalToSuperview()
            make.height.equalTo(22)
            make.width.greaterThanOrEqualTo(58)
        }

        contentView.addSubview(stack)
        stack.snp.makeConstraints { make in
            make.leading.equalTo(avatarView.snp.trailing).offset(14)
            make.trailing.lessThanOrEqualTo(statusPill.snp.leading).offset(-10)
            make.centerY.equalToSuperview()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(username: String?) {
        let isDark = AppEnvironment.current.colorManager.isDarkTheme()
        backgroundColor = isDark ? UIColor.secondarySystemGroupedBackground : UIColor.systemBackground

        if let username = username, !username.isEmpty {
            avatarView.backgroundColor = UIColor.systemGreen
            avatarIcon.image = UIImage(systemName: "person.fill.checkmark")
            nameLabel.text = username
            hintLabel.text = "点击可切换账号或退出登录"
            statusPill.text = " 已登录 "
            statusPill.textColor = UIColor.systemGreen
            statusPill.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.16)
        } else {
            avatarView.backgroundColor = UIColor.systemIndigo
            avatarIcon.image = UIImage(systemName: "person.crop.circle")
            nameLabel.text = "未登录 Stage1st"
            hintLabel.text = "推荐使用下方「网页登录」以兼容验证码"
            statusPill.text = " 未登录 "
            statusPill.textColor = UIColor.secondaryLabel
            statusPill.backgroundColor = UIColor.tertiarySystemFill
        }
    }
}

final class ModernSettingsViewController: UITableViewController {
    private var bag = Set<AnyCancellable>()
    private var cachedSizeText: String = "计算中…"

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return AppEnvironment.current.colorManager.isDarkTheme() ? .lightContent : .default
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if AppEnvironment.current.settings.forcePortraitForPhone.value && UIDevice.current.userInterfaceIdiom == .phone {
            return .portrait
        }
        return super.supportedInterfaceOrientations
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.title = "设置"
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(closeTapped)
        )

        tableView.register(AccountStatusCardCell.self, forCellReuseIdentifier: AccountStatusCardCell.reuseID)
        tableView.register(ModernSettingsRowCell.self, forCellReuseIdentifier: ModernSettingsRowCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 52
        tableView.cellLayoutMarginsFollowReadableWidth = true

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePaletteChange),
            name: .APPaletteDidChange,
            object: nil
        )

        AppEnvironment.current.settings.currentUsername
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.tableView.reloadSections(IndexSet(integer: 0), with: .automatic)
            }
            .store(in: &bag)

        applyTheme(animated: false)
        refreshCacheSizeAsync()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyTheme(animated: false)
        tableView.reloadData()
        refreshCacheSizeAsync()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func closeTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        dismiss(animated: true, completion: nil)
    }

    @objc private func handlePaletteChange() {
        applyTheme(animated: true)
    }

    private func applyTheme(animated: Bool) {
        let apply = {
            let colorManager = AppEnvironment.current.colorManager
            let isDark = colorManager.isDarkTheme()
            self.overrideUserInterfaceStyle = isDark ? .dark : .light
            self.navigationController?.overrideUserInterfaceStyle = isDark ? .dark : .light
            self.view.backgroundColor = isDark ? UIColor.systemGroupedBackground : UIColor.systemGroupedBackground
            self.tableView.backgroundColor = UIColor.systemGroupedBackground
            self.navigationController?.navigationBar.tintColor = colorManager.colorForKey("appearance.navigationbar.tint")
            self.tableView.reloadData()
            self.setNeedsStatusBarAppearanceUpdate()
        }

        if animated {
            UIView.transition(with: view, duration: 0.25, options: [.transitionCrossDissolve], animations: apply, completion: nil)
        } else {
            apply()
        }
    }

    private func refreshCacheSizeAsync() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let bytes = Self.computeTotalCacheSize()
            let mb = Double(bytes) / (1024.0 * 1024.0)
            let formatted = String(format: "%.1f MB", mb)
            DispatchQueue.main.async {
                self?.cachedSizeText = formatted
                self?.tableView.reloadSections(IndexSet(integer: 3), with: .none)
            }
        }
    }

    private static func computeTotalCacheSize() -> UInt {
        var total = UInt(URLCache.shared.currentDiskUsage)
        if let libraryURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first,
           let libraryFolder = try? Folder(path: libraryURL.relativePath),
           let webKitCacheFolder = try? libraryFolder.subfolder(named: "Caches").subfolder(named: "WebKit") {
            for file in webKitCacheFolder.files.recursive {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
                   let fileSize = attrs[.size] as? UInt64 {
                    total += UInt(fileSize)
                }
            }
        }
        return total
    }
}

// MARK: - Table DataSource & Actions

extension ModernSettingsViewController {
    override func numberOfSections(in tableView: UITableView) -> Int {
        return 4
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "账号"
        case 1: return "连接与安全验证"
        case 2: return "阅读与外观"
        case 3: return "数据与关于"
        default: return nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 1:
            return "当论坛触发反爬滑块时会自动弹出验证窗；如遇域名变更或登录失效，可在此手动切换或同步。"
        case 3:
            return "Stage1st Reader 自签维护版 · 本地数据完整保留"
        default:
            return nil
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 3
        case 1: return 4
        case 2: return 8
        case 3: return 5
        default: return 0
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let settings = AppEnvironment.current.settings

        if indexPath.section == 0 && indexPath.row == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: AccountStatusCardCell.reuseID, for: indexPath) as! AccountStatusCardCell
            cell.configure(username: settings.currentUsername.value)
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: ModernSettingsRowCell.reuseID, for: indexPath) as! ModernSettingsRowCell

        switch (indexPath.section, indexPath.row) {
        case (0, 1):
            cell.configure(
                title: "网页登录（推荐）",
                subtitle: "完整兼容论坛验证码与登录态同步",
                symbolName: "safari.fill",
                badgeColor: .systemBlue,
                showChevron: true
            )
        case (0, 2):
            let loggedIn = settings.currentUsername.value != nil
            cell.configure(
                title: loggedIn ? "账号管理 / 退出登录" : "账号密码登录",
                symbolName: loggedIn ? "rectangle.portrait.and.arrow.right" : "key.fill",
                badgeColor: loggedIn ? .systemOrange : .systemTeal,
                showChevron: true
            )
        case (1, 0):
            cell.configure(
                title: "服务器域名",
                subtitle: AppEnvironment.current.serverAddress.main,
                symbolName: "globe",
                badgeColor: .systemIndigo,
                showChevron: true
            )
        case (1, 1):
            cell.configure(
                title: "网页安全验证 / 同步 Cookie",
                subtitle: "手动完成滑块验证并刷新连接",
                symbolName: "checkmark.shield.fill",
                badgeColor: .systemGreen,
                showChevron: true
            )
        case (1, 2):
            cell.configure(
                title: "清除站点 Cookie",
                symbolName: "trash.fill",
                badgeColor: .systemRed
            )
        case (1, 3):
            cell.configure(
                title: "查看运行日志",
                subtitle: "排查网络请求、验证与传图状态",
                symbolName: "doc.text.magnifyingglass",
                badgeColor: .systemGray,
                showChevron: true
            )
        case (2, 0):
            cell.configure(
                title: "版块顺序与显示",
                symbolName: "list.bullet.rectangle.portrait.fill",
                badgeColor: .systemBlue,
                showChevron: true
            )
        case (2, 1):
            cell.configure(
                title: "正文字号",
                value: settings.defaults.string(forKey: "FontSize") ?? "17px",
                symbolName: "textformat.size",
                badgeColor: .systemPurple,
                showChevron: true
            )
        case (2, 2):
            cell.configure(
                title: "移动网络显示图片",
                symbolName: "photo.fill",
                badgeColor: .systemTeal,
                switchState: settings.displayImage.value,
                onSwitch: { settings.displayImage.value = $0 }
            )
        case (2, 3):
            cell.configure(
                title: "去除客户端小尾巴",
                symbolName: "scissors",
                badgeColor: .systemPink,
                switchState: settings.removeTails.value,
                onSwitch: { settings.removeTails.value = $0 }
            )
        case (2, 4):
            cell.configure(
                title: "自动预加载下一页",
                subtitle: "开启后易增加请求频次触发验证码",
                symbolName: "bolt.fill",
                badgeColor: .systemOrange,
                switchState: settings.precacheNextPage.value,
                onSwitch: { settings.precacheNextPage.value = $0 }
            )
        case (2, 5):
            cell.configure(
                title: "iPhone 锁定竖屏",
                symbolName: "lock.rotation",
                badgeColor: .systemGreen,
                switchState: settings.forcePortraitForPhone.value,
                onSwitch: { settings.forcePortraitForPhone.value = $0 }
            )
        case (2, 6):
            let followSystem = !settings.manualControlInterfaceStyle.value
            cell.configure(
                title: "深色模式跟随系统",
                symbolName: "circle.lefthalf.filled",
                badgeColor: .systemIndigo,
                switchState: followSystem,
                onSwitch: { [weak self] isFollow in
                    settings.manualControlInterfaceStyle.value = !isFollow
                    self?.tableView.reloadRows(at: [IndexPath(row: 7, section: 2)], with: .fade)
                }
            )
        case (2, 7):
            let manualEnabled = settings.manualControlInterfaceStyle.value
            cell.configure(
                title: "手动深色模式",
                subtitle: manualEnabled ? nil : "关闭「跟随系统」后可手动切换",
                symbolName: "moon.fill",
                badgeColor: .systemPurple,
                switchState: settings.nightMode.value,
                switchEnabled: manualEnabled,
                onSwitch: { settings.nightMode.value = $0 }
            )
        case (3, 0):
            let limit = settings.defaults.integer(forKey: "HistoryLimit")
            cell.configure(
                title: "浏览历史保留时长",
                value: historyLimitDisplay(limit),
                symbolName: "clock.arrow.circlepath",
                badgeColor: .systemOrange,
                showChevron: true
            )
        case (3, 1):
            cell.configure(
                title: "清理图片与网页缓存",
                value: cachedSizeText,
                symbolName: "sparkles",
                badgeColor: .systemTeal
            )
        case (3, 2):
            cell.configure(
                title: "更多高级选项",
                subtitle: "置顶帖、手势切换夜间、触觉反馈等",
                symbolName: "slider.horizontal.3",
                badgeColor: .systemGray2,
                showChevron: true
            )
        case (3, 3):
            cell.configure(
                title: "开源组件许可",
                symbolName: "doc.plaintext.fill",
                badgeColor: .systemGray,
                showChevron: true
            )
        default:
            cell.configure(
                title: "版本信息",
                value: appVersionString(),
                symbolName: "info.circle.fill",
                badgeColor: .systemBlue
            )
        }

        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        if let cell = tableView.cellForRow(at: indexPath) {
            UIView.animate(withDuration: 0.08, animations: {
                cell.transform = CGAffineTransform(scaleX: 0.98, y: 0.98)
            }, completion: { _ in
                UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0.3, options: [.allowUserInteraction], animations: {
                    cell.transform = .identity
                }, completion: nil)
            })
        }

        switch (indexPath.section, indexPath.row) {
        case (0, 0):
            presentAccountActionSheet()
        case (0, 1):
            openWebLogin()
        case (0, 2):
            present(LoginViewController(), animated: true, completion: nil)
        case (1, 0):
            presentDomainSelector()
        case (1, 1):
            openWAFVerification()
        case (1, 2):
            clearForumCookies()
        case (1, 3):
            navigationController?.pushViewController(DebugLogViewController(), animated: true)
        case (2, 0):
            navigationController?.pushViewController(ReorderForumViewController(), animated: true)
        case (2, 1):
            presentFontSizePicker()
        case (3, 0):
            presentHistoryLimitPicker()
        case (3, 1):
            clearCaches()
        case (3, 2):
            navigationController?.pushViewController(AdvancedSettingsViewController(), animated: true)
        case (3, 3):
            let path = Bundle.main.path(forResource: "Pods-Stage1st-acknowledgements", ofType: "plist")
            navigationController?.pushViewController(AcknowListViewController(acknowledgementsPlistPath: path), animated: true)
        default:
            break
        }
    }
}

// MARK: - Setting Actions & Pickers

private extension ModernSettingsViewController {
    func presentAccountActionSheet() {
        let username = AppEnvironment.current.settings.currentUsername.value
        let sheet = UIAlertController(
            title: username.map { "当前账号：\($0)" } ?? "登录 Stage1st",
            message: nil,
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: "使用网页登录（推荐）", style: .default) { [weak self] _ in
            self?.openWebLogin()
        })
        sheet.addAction(UIAlertAction(title: "账号密码框登录", style: .default) { [weak self] _ in
            self?.present(LoginViewController(), animated: true, completion: nil)
        })
        if username != nil {
            sheet.addAction(UIAlertAction(title: "退出登录", style: .destructive) { [weak self] _ in
                AppEnvironment.current.apiService.logOut()
                Toast.shared.post(message: "已退出登录", duration: .second(1.8))
                self?.tableView.reloadSections(IndexSet(integer: 0), with: .automatic)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        configurePopover(sheet)
        present(sheet, animated: true, completion: nil)
    }

    func openWebLogin() {
        WAFChallengeCoordinator.shared.presentManual(mode: .webLogin, from: self, completion: nil)
    }

    func openWAFVerification() {
        WAFChallengeCoordinator.shared.presentManual(
            mode: .wafVerification(targetURL: NetworkSessionPolicy.wafVerifyURL(), alreadyLoaded: false),
            from: self
        ) { passed in
            if passed {
                Toast.shared.post(message: "安全验证完成，Cookie 已同步", duration: .second(1.8))
            }
        }
    }

    func clearForumCookies() {
        CookieSyncManager.shared.clearForumCookies { [weak self] in
            AppEnvironment.current.settings.removeValue(for: .currentUsername)
            AppEnvironment.current.dataCenter.formhash.value = nil
            WebKitBridgeTransport.shared.invalidateOrigin()
            NotificationCenter.default.post(name: DiscuzClient.loginStatusDidChangeNotification, object: nil)
            let feedback = UINotificationFeedbackGenerator()
            feedback.notificationOccurred(.success)
            Toast.shared.post(message: "已清除当前站点 Cookie，请重新登录", duration: .second(2.0))
            self?.tableView.reloadSections(IndexSet(integer: 0), with: .automatic)
        }
    }

    func presentDomainSelector() {
        let current = AppEnvironment.current.serverAddress.main
        let sheet = UIAlertController(title: "选择或自定义服务器域名", message: "当前：\(current)", preferredStyle: .actionSheet)
        for preset in ServerAddress.presets {
            let label = (preset == current) ? "✓ \(preset)" : preset
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                AppEnvironment.current.updateCustomServerBaseURL(preset)
                Toast.shared.post(message: "已切换域名：\(preset)", duration: .second(2.0))
                self?.tableView.reloadRows(at: [IndexPath(row: 0, section: 1)], with: .fade)
            })
        }
        sheet.addAction(UIAlertAction(title: "自定义域名…", style: .default) { [weak self] _ in
            self?.presentCustomDomainInput()
        })
        if AppEnvironment.current.settings.customServerBaseURL.value != nil {
            sheet.addAction(UIAlertAction(title: "恢复默认域名", style: .destructive) { [weak self] _ in
                AppEnvironment.current.updateCustomServerBaseURL(nil)
                Toast.shared.post(message: "已恢复默认域名", duration: .second(2.0))
                self?.tableView.reloadRows(at: [IndexPath(row: 0, section: 1)], with: .fade)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        configurePopover(sheet)
        present(sheet, animated: true, completion: nil)
    }

    func presentCustomDomainInput() {
        let alert = UIAlertController(title: "自定义服务器地址", message: "例如 https://stage1st.com/2b", preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "https://stage1st.com/2b"
            tf.text = AppEnvironment.current.serverAddress.main
            tf.keyboardType = .URL
            tf.autocorrectionType = .no
            tf.autocapitalizationType = .none
            tf.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self] _ in
            guard let text = alert.textFields?.first?.text,
                  let normalized = ServerAddress.normalizedBaseURL(text) else {
                Toast.shared.post(message: "域名格式无效", duration: .second(1.8))
                return
            }
            AppEnvironment.current.updateCustomServerBaseURL(normalized)
            Toast.shared.post(message: "已更新域名：\(normalized)", duration: .second(2.0))
            self?.tableView.reloadRows(at: [IndexPath(row: 0, section: 1)], with: .fade)
        })
        present(alert, animated: true, completion: nil)
    }

    func presentFontSizePicker() {
        let options = UIDevice.current.userInterfaceIdiom == .phone
            ? ["15px", "17px", "19px", "21px", "23px"]
            : ["18px", "20px", "22px", "24px", "26px"]
        let current = AppEnvironment.current.settings.defaults.string(forKey: "FontSize") ?? options[1]

        let sheet = UIAlertController(title: "选择正文字号", message: nil, preferredStyle: .actionSheet)
        for option in options {
            let title = (option == current) ? "✓ \(option)" : option
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                AppEnvironment.current.settings.defaults.setValue(option, forKey: "FontSize")
                let feedback = UIImpactFeedbackGenerator(style: .light)
                feedback.impactOccurred()
                self?.tableView.reloadRows(at: [IndexPath(row: 1, section: 2)], with: .fade)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        configurePopover(sheet)
        present(sheet, animated: true, completion: nil)
    }

    func presentHistoryLimitPicker() {
        let items: [(String, Int)] = [
            ("3 天", 259200),
            ("1 周", 604800),
            ("2 周", 1209600),
            ("1 个月", 2592000),
            ("3 个月", 7884000),
            ("6 个月", 15768000),
            ("1 年", 31536000),
            ("永久保留", -1),
        ]
        let current = AppEnvironment.current.settings.historyLimit.value
        let sheet = UIAlertController(title: "浏览历史保留时长", message: nil, preferredStyle: .actionSheet)
        for (title, seconds) in items {
            let label = (seconds == current) ? "✓ \(title)" : title
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                AppEnvironment.current.settings.historyLimit.value = seconds
                self?.tableView.reloadRows(at: [IndexPath(row: 0, section: 3)], with: .fade)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        configurePopover(sheet)
        present(sheet, animated: true, completion: nil)
    }

    func clearCaches() {
        URLCache.shared.removeAllCachedResponses()
        AppEnvironment.current.cacheDatabaseManager.removeAllCaches()
        let types = Set([WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache])
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: Date.distantPast) { [weak self] in
            DispatchQueue.main.async {
                AppEnvironment.current.settings.previousWebKitCacheCleaningDate.value = Date()
                let feedback = UINotificationFeedbackGenerator()
                feedback.notificationOccurred(.success)
                Toast.shared.post(message: "缓存已清理", duration: .second(1.8))
                self?.refreshCacheSizeAsync()
            }
        }
    }

    func historyLimitDisplay(_ seconds: Int) -> String {
        switch seconds {
        case 259200: return "3 天"
        case 604800: return "1 周"
        case 1209600: return "2 周"
        case 2592000: return "1 个月"
        case 7884000: return "3 个月"
        case 15768000: return "6 个月"
        case 31536000: return "1 年"
        default: return "永久保留"
        }
    }

    func appVersionString() -> String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    func configurePopover(_ controller: UIAlertController) {
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
    }
}
