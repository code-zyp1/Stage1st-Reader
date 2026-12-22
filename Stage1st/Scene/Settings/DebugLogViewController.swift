//
//  DebugLogViewController.swift
//  Stage1st
//
//  Enhanced in-app log viewer with one-tap Copy All, Share/Export log file,
//  keyword filtering, and automatic persistence to Documents/Stage1stLogs for USB access.
//

import UIKit
import SnapKit
import CocoaLumberjack

final class AppLogArchive: DDAbstractLogger {
    static let shared = AppLogArchive()

    private let lock = NSLock()
    private var entries: [String] = []
    private let maxEntries = 1500
    private var archiveFormatter: DDLogFormatter?
    private(set) var fileLogger: DDFileLogger?

    override var loggerName: DDLoggerName {
        return DDLoggerName("com.stage1st.appLogArchive")
    }

    static var logsDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Stage1stLogs", isDirectory: true)
    }

    func install(formatter: DDLogFormatter) {
        self.archiveFormatter = formatter
        self.logFormatter = formatter
        DDLog.add(self)

        guard fileLogger == nil else { return }
        let dirURL = Self.logsDirectoryURL
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: nil)
        let manager = DDLogFileManagerDefault(logsDirectory: dirURL.path)
        manager.maximumNumberOfLogFiles = 5
        manager.logFilesDiskQuota = 10 * 1024 * 1024
        let logger = DDFileLogger(logFileManager: manager)
        logger.rollingFrequency = 60 * 60 * 24
        logger.maximumFileSize = 2 * 1024 * 1024
        logger.logFormatter = formatter
        DDLog.add(logger)
        self.fileLogger = logger
    }

    override func log(message logMessage: DDLogMessage) {
        let formatted: String
        if let formatter = self.archiveFormatter, let text = formatter.format(message: logMessage) {
            formatted = text
        } else {
            formatted = logMessage.message
        }
        lock.lock()
        entries.append(formatted)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        lock.unlock()
    }

    func snapshotEntries() -> [String] {
        lock.lock()
        let copy = entries
        lock.unlock()
        return copy
    }

    func clearInMemory() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    func exportLatestLogFileURL(content overrideContent: String? = nil) -> URL? {
        let exportURL = Self.logsDirectoryURL.appendingPathComponent("stage1st-export.log")
        let content = overrideContent ?? snapshotEntries().joined(separator: "\n")
        guard !content.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: Self.logsDirectoryURL, withIntermediateDirectories: true, attributes: nil)
        try? content.write(to: exportURL, atomically: true, encoding: .utf8)
        return exportURL
    }
}

final class DebugLogViewController: UIViewController {
    private let textView = UITextView()
    private let filterControl = UISegmentedControl(items: ["全部", "WAF/网络", "登录/Cookie", "警告/错误"])
    private let countLabel = UILabel()
    private let copyButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "运行日志"
        navigationItem.largeTitleDisplayMode = .never

        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "复制", style: .done, target: self, action: #selector(copyAllTapped)),
            UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), style: .plain, target: self, action: #selector(shareTapped)),
            UIBarButtonItem(image: UIImage(systemName: "arrow.clockwise"), style: .plain, target: self, action: #selector(refreshTapped)),
        ]

        setupViews()
        applyTheme()
        reloadLogs()
    }

    private func setupViews() {
        filterControl.selectedSegmentIndex = 0
        filterControl.addTarget(self, action: #selector(filterChanged), for: .valueChanged)
        view.addSubview(filterControl)
        filterControl.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top).offset(8)
            make.leading.equalToSuperview().offset(12)
            make.trailing.equalToSuperview().offset(-12)
        }

        let bottomBar = UIView()
        view.addSubview(bottomBar)
        bottomBar.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(view.safeAreaLayoutGuide.snp.bottom)
            make.height.equalTo(50)
        }

        countLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        countLabel.textColor = .secondaryLabel
        bottomBar.addSubview(countLabel)

        copyButton.setTitle("一键复制全部", for: .normal)
        copyButton.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        copyButton.layer.cornerRadius = 8
        copyButton.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.15)
        copyButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        copyButton.addTarget(self, action: #selector(copyAllTapped), for: .touchUpInside)
        bottomBar.addSubview(copyButton)

        shareButton.setTitle("导出文件", for: .normal)
        shareButton.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        shareButton.layer.cornerRadius = 8
        shareButton.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.15)
        shareButton.setTitleColor(.systemGreen, for: .normal)
        shareButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        shareButton.addTarget(self, action: #selector(shareTapped), for: .touchUpInside)
        bottomBar.addSubview(shareButton)

        shareButton.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-12)
            make.centerY.equalToSuperview()
        }

        copyButton.snp.makeConstraints { make in
            make.trailing.equalTo(shareButton.snp.leading).offset(-8)
            make.centerY.equalToSuperview()
        }

        countLabel.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(12)
            make.trailing.lessThanOrEqualTo(copyButton.snp.leading).offset(-8)
            make.centerY.equalToSuperview()
        }

        textView.isEditable = false
        textView.isSelectable = true
        textView.font = UIFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        view.addSubview(textView)
        textView.snp.makeConstraints { make in
            make.top.equalTo(filterControl.snp.bottom).offset(8)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(bottomBar.snp.top)
        }
    }

    private func applyTheme() {
        let isDark = AppEnvironment.current.colorManager.isDarkTheme()
        overrideUserInterfaceStyle = isDark ? .dark : .light
        view.backgroundColor = .systemBackground
        textView.backgroundColor = .secondarySystemBackground
        textView.textColor = .label
    }

    private func filteredText() -> (text: String, count: Int) {
        let all = AppLogArchive.shared.snapshotEntries()
        let matched: [String]
        switch filterControl.selectedSegmentIndex {
        case 1:
            matched = all.filter {
                $0.localizedCaseInsensitiveContains("WAF")
                    || $0.localizedCaseInsensitiveContains("WebKitBridge")
                    || $0.localizedCaseInsensitiveContains("Network")
                    || $0.localizedCaseInsensitiveContains("Upload")
                    || $0.localizedCaseInsensitiveContains("Search")
                    || $0.localizedCaseInsensitiveContains("FindPost")
                    || $0.localizedCaseInsensitiveContains("QuoteFloor")
            }
        case 2:
            matched = all.filter {
                $0.localizedCaseInsensitiveContains("Cookie")
                    || $0.localizedCaseInsensitiveContains("Login")
                    || $0.localizedCaseInsensitiveContains("WebLogin")
                    || $0.localizedCaseInsensitiveContains("ServerAddress")
            }
        case 3:
            matched = all.filter {
                $0.localizedCaseInsensitiveContains("Warn")
                    || $0.localizedCaseInsensitiveContains("Error")
                    || $0.localizedCaseInsensitiveContains("fail")
                    || $0.localizedCaseInsensitiveContains("WAF hit")
            }
        default:
            matched = all
        }
        return (matched.joined(separator: "\n"), matched.count)
    }

    private func reloadLogs() {
        let (text, count) = filteredText()
        countLabel.text = "共 \(count) 条（已同步写文件）"
        textView.text = text.isEmpty ? "暂无匹配日志。先回到首页刷一下版块或尝试登录，再回来查看即可。" : text
        if !text.isEmpty {
            let range = NSRange(location: max(0, (text as NSString).length - 1), length: 1)
            textView.scrollRangeToVisible(range)
        }
    }

    @objc private func filterChanged() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        reloadLogs()
    }

    @objc private func refreshTapped() {
        reloadLogs()
    }

    @objc private func copyAllTapped() {
        let (text, count) = filteredText()
        guard !text.isEmpty else {
            Toast.shared.post(message: "当前没有可复制的日志", duration: .second(1.5))
            return
        }
        UIPasteboard.general.string = text
        let feedback = UINotificationFeedbackGenerator()
        feedback.notificationOccurred(.success)
        Toast.shared.post(message: "已复制 \(count) 条日志到剪贴板", duration: .second(2.0))
    }

    @objc private func shareTapped() {
        let (text, _) = filteredText()
        guard !text.isEmpty else {
            Toast.shared.post(message: "当前没有可导出的日志", duration: .second(1.5))
            return
        }
        var items: [Any] = []
        if let fileURL = AppLogArchive.shared.exportLatestLogFileURL(content: text) {
            items.append(fileURL)
        } else {
            items.append(text)
        }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = shareButton
            popover.sourceRect = shareButton.bounds
        }
        present(activity, animated: true, completion: nil)
    }
}
