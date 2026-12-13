//
//  Floor.swift
//  Stage1st
//
//  Created by Zheng Li on 3/26/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import Foundation
import Html

public struct Floor: Codable {
    public let id: Int
    public let author: User
    public var indexMark: String?

    public var creationDate: Date?
    public var content: String = ""
    public var attachments: [String: URL] = [:]
    public var inlinedAttachmentIDs: [String] = []

    public var floatingAttachments: [String: URL] {
        return attachments.filter { (key, value) in !inlinedAttachmentIDs.contains(key) }
    }

    public var isMainPost: Bool {
        return indexMark == "1" || indexMark == "楼主"
    }

    public init(id: Int, author: User) {
        self.id = id
        self.author = author
    }
}

extension Floor {
    init?(rawPost: RawFloorList.Variables.Post) {
        guard
            let id = Int(rawPost.pid),
            let authorID = Int(rawPost.authorid)
        else { return nil }

        self.id = id
        self.author = User(id: authorID, name: rawPost.author)
        self.indexMark = rawPost.number ?? rawPost.position
        self.creationDate = DiscuzDateParser.parse(timestamp: rawPost.dbdateline, formatted: rawPost.dateline)
            ?? Date(timeIntervalSince1970: 0)
        self.content = rawPost.message ?? ""
        let baseMain = AppEnvironment.current.serverAddress.main
        self.attachments = (rawPost.attachments ?? [:]).compactMapValues({ (attachment) -> URL? in
            if attachment.isimage == "0" {
                return nil
            }
            guard let rawPath = attachment.attachment?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawPath.isEmpty else {
                return nil
            }
            if rawPath.lowercased().hasPrefix("http://") || rawPath.lowercased().hasPrefix("https://") {
                return URL(string: NetworkSessionPolicy.rewriteDeadStaticURL(rawPath))
            }
            if rawPath.hasPrefix("//") {
                return URL(string: NetworkSessionPolicy.rewriteDeadStaticURL("https:" + rawPath))
            }
            if let url = attachment.url {
                let urlStr = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
                if urlStr.lowercased().hasPrefix("http://") || urlStr.lowercased().hasPrefix("https://") {
                    let rewritten = NetworkSessionPolicy.rewriteDeadStaticURL(urlStr)
                    return URL(string: rewritten)?.appendingPathComponent(rawPath)
                }
                if !urlStr.isEmpty {
                    let cleanPrefix = urlStr.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let cleanPath = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    return URL(string: "\(baseMain)/\(cleanPrefix)/\(cleanPath)")
                }
            }
            let cleanPath = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return URL(string: "\(baseMain)/data/attachment/forum/\(cleanPath)")
        })

        self.preprocess()
    }
}

extension Floor {
    mutating func preprocess() {
        content =
            render(ChildOf<Tag.Tr>.td(attributes: [.class("t_f"), .id("postmessage_\(id)")], .raw(content)))
            .s1_replace(
                pattern: "提示: <em>(.*?)</em>",
                with: render(Node.div(attributes: [.class("s1-alert")], .raw("$1")))
            )
            .s1_replace(
                pattern: "<blockquote><p>引用:</p>",
                with: "<blockquote>"
            )
            .s1_replace(
                pattern: "<imgwidth=([^>]*)>",
                with: "<img width=$1>"
            )
            .s1_replace(
                pattern: "\\[thgame_biliplay\\{,=av\\}(\\d+)\\{,=page\\}(\\d+)[^\\]]*\\]\\[/thgame_biliplay\\]",
                with: render(Node.a(attributes: [.href("https://www.bilibili.com/video/av$1/index_$2.html")], .raw("https://www.bilibili.com/video/av$1/index_$2.html")))
            )
            .replacingOccurrences(of: "\r\n", with: "\n")

        guard
            attachments.count > 0,
            let re = try? NSRegularExpression(pattern: "\\[attach(?:img)?\\]([\\d]*)\\[/attach(?:img)?\\]", options: [.dotMatchesLineSeparators, .caseInsensitive])
        else {
            return
        }

        let contentAsNSString = content as NSString
        let range = NSRange(location: 0, length: contentAsNSString.length)

        var replaceList = [(String, String)]()

        re.enumerateMatches(in: content, options: [], range: range) { (result, flags, stop) in
            guard let result = result else { return }
            let fullMatch = contentAsNSString.substring(with: result.range(at: 0))
            let attachmentID = contentAsNSString.substring(with: result.range(at: 1))
            guard let attachmentURL = self.attachments[attachmentID] else { return }
            let imageNode = render(Node.img(attributes: [.src(attachmentURL.absoluteString)]))
            replaceList.append((fullMatch, imageNode))
            inlinedAttachmentIDs.append(attachmentID)
        }

        for replacePair in replaceList {
            content = content.replacingOccurrences(of: replacePair.0, with: replacePair.1)
        }
    }
}

public extension Floor {

    var firstQuoteReplyLink: String? {
        let pattern = #"<div class="quote"><blockquote>(?:(?!</blockquote>)[\s\S])*?<a[^>]*href="([^"]*)""#
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(in: content, options: [], range: NSRange(content.startIndex..., in: content)),
            let range = Range(match.range(at: 1), in: content)
        else {
            return nil
        }

        let unescapedURLString = String(content[range]).aibo_stringByUnescapingFromHTML()
        S1LogDebug("First Quote Floor url: \(unescapedURLString)")
        return unescapedURLString
    }

    var firstQuoteReplyFloorID: Int? {
        guard
            let urlString = firstQuoteReplyLink,
            let floorIDString = Parser.extractQuerys(from: urlString)["pid"],
            let floorID = Int(floorIDString)
        else {
            return nil
        }

        S1LogDebug("First Quote Floor ID: \(floorID)")
        return floorID
    }
}
