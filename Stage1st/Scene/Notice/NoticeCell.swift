//
//  NoticeCell.swift
//  Stage1st
//
//  Created by Zheng Li on 2018/10/21.
//  Copyright © 2018 Renaissance. All rights reserved.
//

import SnapKit
import Fuzi
import Kingfisher

class NoticeCell: UICollectionViewCell {

    let avatarImageView = UIImageView()
    let authorLabel = UILabel()
    let titleLabel = UILabel()
    let dateLabel = UILabel()

    var isNew: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)

        selectedBackgroundView = UIView()

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.layer.borderWidth = 1.0
        avatarImageView.layer.cornerRadius = 4.0
        contentView.addSubview(avatarImageView)

        contentView.addSubview(authorLabel)

        contentView.addSubview(dateLabel)

        titleLabel.numberOfLines = 2
        contentView.addSubview(titleLabel)

        avatarImageView.snp.makeConstraints { (make) in
            make.leading.equalTo(contentView).offset(8.0)
            make.top.equalTo(contentView).offset(10.0)
            make.width.height.equalTo(60.0)
            make.bottom.lessThanOrEqualTo(contentView).offset(-8.0)
        }

        authorLabel.snp.makeConstraints { (make) in
            make.leading.equalTo(avatarImageView.snp.trailing).offset(8.0)
            make.top.equalTo(contentView).inset(8.0)
        }

        dateLabel.setContentHuggingPriority(.defaultLow + 1.0, for: .horizontal)
        dateLabel.snp.makeConstraints { (make) in
            make.leading.equalTo(authorLabel.snp.trailing).offset(8.0)
            make.trailing.equalTo(contentView).offset(-8.0)
            make.top.equalTo(avatarImageView)
        }

        titleLabel.snp.makeConstraints { (make) in
            make.top.equalTo(dateLabel.snp.bottom).offset(4.0)
            make.leading.equalTo(authorLabel)
            make.trailing.equalTo(contentView).offset(-8.0)
            make.bottom.lessThanOrEqualTo(contentView).offset(-8.0)
        }

        NotificationCenter.default.reactive.notifications(forName: .APPaletteDidChange).producer
            .map { _ in () }
            .prefix(value: ())
            .startWithValues { [weak self] (_) in
                guard let strongSelf = self else { return }
                let colorManager = AppEnvironment.current.colorManager
                strongSelf.titleLabel.textColor = colorManager.colorForKey("notice.cell.title")
                strongSelf.authorLabel.textColor = colorManager.colorForKey("notice.cell.author")
                strongSelf.dateLabel.textColor = colorManager.colorForKey("notice.cell.date")
                strongSelf.avatarImageView.layer.borderColor = colorManager.colorForKey("notice.cell.avatar.border").cgColor
                strongSelf.updateBackgroundAppearance()
            }
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        avatarImageView.kf.cancelDownloadTask()
        avatarImageView.image = nil
    }

    func configure(with viewModel: ViewModel) {
        if let avatarURL = viewModel.user.avatarURL {
            avatarImageView.kf.setImage(with: avatarURL, placeholder: UIImage(named: "noavatar"))
        } else {
            avatarImageView.image = UIImage(named: "noavatar")
        }

        titleLabel.text = viewModel.title
        authorLabel.text = viewModel.user.name
        dateLabel.text = viewModel.date.s1_gracefulDateTimeString()
        self.isNew = viewModel.isNew
        updateBackgroundAppearance()
    }

    func updateBackgroundAppearance() {
        let colorManager = AppEnvironment.current.colorManager
        if isNew {
            selectedBackgroundView?.backgroundColor = colorManager.colorForKey("notice.cell.background.selected.new")
            backgroundColor = colorManager.colorForKey("notice.cell.background.new")
        } else {
            selectedBackgroundView?.backgroundColor = colorManager.colorForKey("notice.cell.background.selected")
            backgroundColor = colorManager.colorForKey("notice.cell.background")
        }
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let autoLayoutAttributes = super.preferredLayoutAttributesFitting(layoutAttributes)

        // Specify you want _full width_
        let targetSize = CGSize(width: layoutAttributes.frame.width, height: 0.0)

        // Calculate the size (height) using Auto Layout
        let autoLayoutSize = contentView.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .defaultLow
        )
        let autoLayoutFrame = CGRect(origin: autoLayoutAttributes.frame.origin, size: autoLayoutSize)

        // Assign the new size to the layout attributes
        autoLayoutAttributes.frame = autoLayoutFrame
        return autoLayoutAttributes
    }
}

extension NoticeCell {
    struct ViewModel {
        let title: String
        let user: User
        let date: Date
        let path: String
        let isNew: Bool

        init(notice: Notice) throws {
            var extractedLink: String?
            var extractedTitle: String?
            var extractedAuthor: String?

            if let document = try? HTMLDocument(string: notice.note) {
                let links = Array(document.xpath("//a"))
                if let firstLink = links.first,
                   let firstHref = firstLink.attributes["href"],
                   firstHref.contains("uid=") || firstHref.contains("space") {
                    let name = firstLink.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        extractedAuthor = name
                    }
                }

                // Prefer the thread/post link whose href points to findpost/viewthread/thread- and has a non-generic title.
                let postLinks = links.filter { elem in
                    guard let href = elem.attributes["href"] else { return false }
                    return href.contains("findpost") || href.contains("viewthread") || href.contains("thread-")
                }
                if let preferred = postLinks.first(where: {
                    let txt = $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    return !txt.isEmpty && txt != "查看"
                }) ?? postLinks.first ?? links.dropFirst().first {
                    extractedLink = preferred.attributes["href"]?.aibo_stringByUnescapingFromHTML()
                    let text = preferred.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty && text != "查看" {
                        extractedTitle = text
                    }
                }
            }

            if extractedLink == nil,
               let tid = notice.notevar?.tid, !tid.isEmpty {
                if let pid = notice.notevar?.pid, !pid.isEmpty {
                    extractedLink = "forum.php?mod=redirect&goto=findpost&ptid=\(tid)&pid=\(pid)"
                } else {
                    extractedLink = "forum.php?mod=viewthread&tid=\(tid)"
                }
            }

            if extractedTitle == nil {
                if let subject = notice.notevar?.subject?.aibo_stringByUnescapingFromHTML(), !subject.isEmpty {
                    extractedTitle = subject
                } else {
                    let plain = WAFDetector.plainTextSummary(from: notice.note, maxLength: 120)
                    if !plain.isEmpty {
                        extractedTitle = plain
                    }
                }
            }

            guard let link = extractedLink, !link.isEmpty else {
                S1LogWarn("[Notices] Skipping notice without extractable link: type=\(notice.type.rawValue) note=\(notice.note.prefix(120))")
                throw "Failed to extract link."
            }

            let authorName: String
            if let noticeAuthor = notice.author?.trimmingCharacters(in: .whitespacesAndNewlines), !noticeAuthor.isEmpty {
                authorName = noticeAuthor
            } else if let htmlAuthor = extractedAuthor, !htmlAuthor.isEmpty {
                authorName = htmlAuthor
            } else {
                authorName = "论坛提醒"
            }

            self.title = (extractedTitle ?? "查看回复").aibo_stringByUnescapingFromHTML()
            self.path = link
            self.date = notice.dateline
            self.user = User(id: notice.authorid, name: authorName)
            self.isNew = notice.new
        }
        
        init(replyNotice: ReplyNotice) throws {
            guard case .post = replyNotice.type else {
                AppEnvironment.current.eventTracker.logEvent("Unknown Reply Type", attributes: [
                    "type": replyNotice.type.rawValue,
                    "rawData": try String(decoding: JSONEncoder().encode(replyNotice), as: UTF8.self)
                ])
                throw "Unexpected notice type \(replyNotice.type.rawValue)"
            }
            let document = try HTMLDocument(string: replyNotice.note)
            let result = document.xpath("//a")

            guard let targetMessage = result.dropFirst().first else {
                throw "Failed to extract node."
            }

            guard let link = targetMessage.attributes["href"] else {
                throw "Failed to extract link."
            }

            let message = targetMessage.stringValue

            self.title = message
            self.path = link.aibo_stringByUnescapingFromHTML()
            self.date = replyNotice.dateline
            self.user = User(id: replyNotice.authorid, name: replyNotice.author ?? "")
            self.isNew = replyNotice.new
        }
    }
}
