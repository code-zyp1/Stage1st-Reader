//
//  PageRenderer.swift
//  Stage1st
//
//  Created by Zheng Li on 10/16/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import CocoaLumberjack
import KissXML
import Mustache
import Reachability

protocol PageRenderer {
    var topic: S1Topic { get }

    func templateBundle() -> Bundle
    func userIsBlocked(with userID: Int) -> Bool
    func generatePage(with floors: [Floor]) -> String
}

extension PageRenderer {
    func templateBundle() -> Bundle {
        let templateBundleURL = Bundle.main.url(forResource: "WebTemplate", withExtension: "bundle")!
        return Bundle(url: templateBundleURL)!
    }

    func userIsBlocked(with _: Int) -> Bool {
        return false
    }

    func generatePage(with floors: [Floor]) -> String {
        do {
            let template = try Template(
                named: "html/thread",
                bundle: templateBundle(),
                templateExtension: "mustache",
                encoding: .utf8
            )
            let data = Box(pageData(with: floors, topic: topic))
            let result = try template.render(data)
            return result
        } catch {
            S1LogWarn("[PageRenderer] error: \(error)")
            return ""
        }
    }

    private func pageData(with floors: [Floor], topic: S1Topic) -> [String: Any] {
        func fontStyleFile() -> String {
            guard let fontSize = AppEnvironment.current.settings.defaults.object(forKey: "FontSize") as? String else {
                return "content_17px.css"
            }

            switch UIDevice.current.userInterfaceIdiom {
            case .phone:
                return "content_\(fontSize).css"
            case .pad:
                return "content_ipad_\(fontSize).css"
            default:
                return "content_17px.css"
            }
        }

        func colorStyle() -> [String: Any?] {
            let colorManager = AppEnvironment.current.colorManager
            return [
                "background": colorManager.htmlColorStringWithID("5"),
                "text": colorManager.htmlColorStringWithID("21"),
                "border": colorManager.htmlColorStringWithID("14"),
                "borderText": colorManager.htmlColorStringWithID("17"),
            ]
        }

        func floorsData() -> [[String: Any?]] {
            var isFirstInPage = true
            var data = [[String: Any?]]()
            for floor in floors {
                data.append(floorData(with: floor, topicAuthorID: topic.authorUserID.flatMap { UInt(truncating: $0) }, isFirstInPage: isFirstInPage))
                isFirstInPage = false
            }
            return data
        }

        func SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(version: String) -> Bool {
            return UIDevice.current.systemVersion.compare(version, options: .numeric) != .orderedAscending
        }

        return [
            "font-style-file": fontStyleFile(),
            "color": colorStyle(),
            "floors": floorsData(),
            "isOlderOS": !SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(version: "16.0"),
        ]
    }

    func stripTails(content: String) -> String {
        let mutableString = (content as NSString).mutableCopy() as! NSMutableString

        let brPattern0 = "(<br ?/>|<br>|<br></br>)*"
        let brPattern1 = "(<br ?/>(&#13;)?\\n)*"
        let pattern0 = brPattern0 + "<a href=\"misc\\.php\\?mod\\=mobile\"[^<]*?</a>"
        let pattern1 = brPattern1 + "( |&nbsp;)*(—+|-+) ?(来自|发送自|发自|from)[^<>]*?<a href[^>]*(stage1st-reader|s1-pluto|stage1\\.5j4m\\.com|S1Nyan|saralin|S1-Next|s1next)[^>]*>[^<]*?</a>[^<]*"
        let saralinPattern = brPattern1 + "发自我的(iPhone|iPad) via <a href[^>]*saralin[^>]*>[^<]*?</a>"
        let officialPattern1 = brPattern1 + "(—+|-+) ?发送自 <a href[^>]*>STAGE1 Mobile</a>"
        let officialPattern2 = brPattern1 + "<a href=[^>]*><font[^>]*>( | )*(—+|-+) ?(来自|來自|from) ?[^<>]*?</font></a>"
        let s1NextGoosePattern1 = brPattern1 + "—+ ?(来自|來自|from) ?[^<>]*<a href=[^>]*S1-Next[^>]*>[^<]*?</a>[^<]*"
        let s1NextGoosePattern2 = brPattern1 + "—+ ?(来自|來自|from) ?[^<>]*<a href=[^>]*((pan\\.baidu)|(pgyer\\.com))[^>]*>[^<]*?</a>[^<]*"
        let s1FunPattern = brPattern1 + "—+ ?(来自|來自|from) ?[^<>]*<a href=[^>]*s1fun[^>]*>[^<]*?</a>[^<]*"
        let forumHelperPattern = brPattern1 + "<a href=[^>]*2029836[^>]*>论坛助手,[^<]*?</a>[^<]*"
        let s1OrangePattern = brPattern1 + "\\n*—+ ?(来自|來自|from) ?[^<>]*<a href=[^>]*>[^<]*?S1 Orange[^<]*?</a>[^<]*"

        mutableString.s1_replace(pattern: pattern0, with: "")
        mutableString.s1_replace(pattern: pattern1, with: "")
        mutableString.s1_replace(pattern: saralinPattern, with: "")
        mutableString.s1_replace(pattern: officialPattern1, with: "")
        mutableString.s1_replace(pattern: officialPattern2, with: "")
        mutableString.s1_replace(pattern: s1NextGoosePattern1, with: "")
        mutableString.s1_replace(pattern: s1NextGoosePattern2, with: "")
        mutableString.s1_replace(pattern: s1FunPattern, with: "")
        mutableString.s1_replace(pattern: forumHelperPattern, with: "")
        mutableString.s1_replace(pattern: s1OrangePattern, with: "")

        return mutableString as String
    }

    // swiftlint:disable nesting
    private func floorData(with floor: Floor, topicAuthorID: UInt?, isFirstInPage: Bool) -> [String: Any?] {
        func processContent(content: String?) -> String {
            func process(HTMLString: String, with floorID: Int) -> String {
                func resolveImageURLString(_ raw: String) -> String {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).aibo_stringByUnescapingFromHTML()
                    let baseMain = AppEnvironment.current.serverAddress.main
                    if trimmed.hasPrefix("file://") || trimmed.hasPrefix("data:") {
                        return trimmed
                    }
                    if trimmed.hasPrefix("//") {
                        return NetworkSessionPolicy.rewriteDeadStaticURL("https:" + trimmed)
                    }
                    if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
                        return NetworkSessionPolicy.rewriteDeadStaticURL(trimmed)
                    }
                    if trimmed.hasPrefix("/") {
                        if let baseURL = URL(string: baseMain), let scheme = baseURL.scheme, let host = baseURL.host {
                            return "\(scheme)://\(host)\(trimmed)"
                        }
                        return baseMain + trimmed
                    }
                    return baseMain + "/" + trimmed
                }

                func localMahjongFacePath(for resolvedURLString: String) -> String? {
                    guard let range = resolvedURLString.range(of: "/image/smiley/", options: .caseInsensitive) else {
                        return nil
                    }
                    var relativePath = String(resolvedURLString[range.upperBound...])
                    if let qIdx = relativePath.firstIndex(where: { $0 == "?" || $0 == "#" }) {
                        relativePath = String(relativePath[..<qIdx])
                    }
                    guard !relativePath.isEmpty else { return nil }
                    let localURL = Bundle.main.bundleURL.appendingPathComponent("Mahjong").appendingPathComponent(relativePath)
                    if FileManager.default.fileExists(atPath: localURL.path) {
                        return localURL.path
                    }
                    return nil
                }

                func processImages(xmlDocument: DDXMLDocument) -> DDXMLDocument {
                    guard let images = (try? xmlDocument.nodes(forXPath: "//img")) as? [DDXMLElement] else {
                        return xmlDocument
                    }

                    var imageIndexInCurrentFloor = 1
                    for image in images {
                        let srcString = image.attribute(forName: "src")?.stringValue
                        let fileString = image.attribute(forName: "file")?.stringValue
                        let rawCandidate = (fileString?.isEmpty == false ? fileString : srcString)

                        if let rawCandidate = rawCandidate, !rawCandidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let resolvedSrc = resolveImageURLString(rawCandidate)

                            if let localSmileyPath = localMahjongFacePath(for: resolvedSrc) {
                                image.removeAttribute(forName: "src")
                                image.addAttribute(withName: "src", stringValue: localSmileyPath)
                            } else {
                                // Prepare new image element routed through WebKitImageDownloader (supports WAF + caching).
                                let imageElement = DDXMLElement(name: "img")
                                imageElement.addAttribute(withName: "id", stringValue: "\(floorID)-img\(imageIndexInCurrentFloor)")
                                imageIndexInCurrentFloor += 1
                                let isSmiley = resolvedSrc.lowercased().contains("/image/smiley/")
                                if isSmiley || AppEnvironment.current.settings.displayImage.value == true || AppEnvironment.current.reachability.isReachableViaWiFi() {
                                    let schemeChangedImageSrcString = resolvedSrc
                                        .s1_replace(pattern: "(?i)^https", with: "images")
                                        .s1_replace(pattern: "(?i)^http", with: "image")
                                    imageElement.addAttribute(withName: "src", stringValue: schemeChangedImageSrcString)
                                } else {
                                    let placeholderURLString = templateBundle().path(forResource: "Placeholder", ofType: "png", inDirectory: "image") ?? ""
                                    imageElement.addAttribute(withName: "src", stringValue: placeholderURLString)
                                }

                                if isSmiley {
                                    image.removeAttribute(forName: "src")
                                    image.addAttribute(withName: "src", stringValue: imageElement.attribute(forName: "src")?.stringValue ?? resolvedSrc)
                                } else {
                                    let id = (imageElement.attribute(forName: "id")?.stringValue) ?? "\(floorID)-img\(imageIndexInCurrentFloor)"
                                    let escapedSrc = resolvedSrc
                                        .replacingOccurrences(of: "\\", with: "\\\\")
                                        .replacingOccurrences(of: "'", with: "\\'")
                                    let hasAnchorAncestor: Bool = {
                                        var parent = image.parent
                                        while let current = parent {
                                            if current.name?.lowercased() == "a" { return true }
                                            parent = current.parent
                                        }
                                        return false
                                    }()
                                    if hasAnchorAncestor {
                                        image.removeAttribute(forName: "src")
                                        image.addAttribute(withName: "id", stringValue: id)
                                        image.addAttribute(withName: "src", stringValue: imageElement.attribute(forName: "src")?.stringValue ?? resolvedSrc)
                                        let linkString = "event.preventDefault(); event.stopPropagation(); window.webkit.messageHandlers.stage1st.postMessage({'type': 'image', 'src': '\(escapedSrc)', 'id': '\(id)'}); return false;"
                                        image.addAttribute(withName: "onclick", stringValue: linkString)
                                    } else {
                                        // Transform original image element to link element.
                                        let linkElement = image
                                        linkElement.name = "a"
                                        linkElement.removeAttribute(forName: "src")
                                        linkElement.removeAttribute(forName: "href")
                                        linkElement.addAttribute(withName: "href", stringValue: "javascript:void(0);")
                                        linkElement.removeAttribute(forName: "onclick")
                                        let linkString = "window.webkit.messageHandlers.stage1st.postMessage({'type': 'image', 'src': '\(escapedSrc)', 'id': '\(id)'})"
                                        linkElement.addAttribute(withName: "onclick", stringValue: linkString)
                                        linkElement.addChild(imageElement)
                                    }
                                }
                            }
                        }

                        // clean image's attribute (if it is not a mahjong face, it is the linkElement)
                        image.removeAttribute(forName: "onmouseover")
                        image.removeAttribute(forName: "file")
                        image.removeAttribute(forName: "id")
                        image.removeAttribute(forName: "lazyloadthumb")
                        image.removeAttribute(forName: "border")
                        image.removeAttribute(forName: "width")
                        image.removeAttribute(forName: "height")
                    }

                    return xmlDocument
                }

                func processSpoilers(xmlDocument: DDXMLDocument) -> DDXMLDocument {
                    let spoilerColors: Set<String> = ["lemonchiffon", "yellow", "#fffacd", "#ffffcc", "white", "#ffffff"]
                    var spoilers = [DDXMLElement]()
                    var seen = Set<ObjectIdentifier>()

                    if let allFonts = (try? xmlDocument.nodes(forXPath: "//font")) as? [DDXMLElement] {
                        for font in allFonts {
                            let colorVal = (font.attribute(forName: "color")?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            let styleVal = (font.attribute(forName: "style")?.stringValue ?? "").replacingOccurrences(of: " ", with: "").lowercased()
                            let isLightSpoiler = spoilerColors.contains(colorVal)
                            let hasBlackBg = styleVal.contains("background-color:black") || styleVal.contains("background-color:#000")
                            let isBlackText = colorVal == "black" || colorVal == "#000000" || colorVal == "#000"
                            let parentFont = font.parent as? DDXMLElement
                            let parentColor = (parentFont?.attribute(forName: "color")?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            let parentStyle = (parentFont?.attribute(forName: "style")?.stringValue ?? "").replacingOccurrences(of: " ", with: "").lowercased()
                            let isBlackOnBlack = (hasBlackBg && (isBlackText || parentColor == "black" || parentColor == "#000000" || parentColor == "#000"))
                                || (isBlackText && (parentStyle.contains("background-color:black") || parentStyle.contains("background-color:#000")))

                            if isLightSpoiler || isBlackOnBlack {
                                let target: DDXMLElement = (isBlackOnBlack && parentFont != nil && (parentColor == "black" || parentColor == "#000000" || parentStyle.contains("background-color:black") || parentStyle.contains("background-color:#000")))
                                    ? parentFont!
                                    : font
                                let oid = ObjectIdentifier(target)
                                if !seen.contains(oid) {
                                    seen.insert(oid)
                                    spoilers.append(target)
                                }
                            }
                        }
                    }

                    for spoilerElement in spoilers {
                        spoilerElement.removeAttribute(forName: "color")
                        spoilerElement.removeAttribute(forName: "style")
                        if let nestedFonts = (try? spoilerElement.nodes(forXPath: ".//font")) as? [DDXMLElement] {
                            for nested in nestedFonts {
                                nested.removeAttribute(forName: "color")
                                nested.removeAttribute(forName: "style")
                            }
                        }
                        spoilerElement.name = "div"
                        spoilerElement.addAttribute(withName: "style", stringValue: "display:none;padding:6px;margin:4px 0;")
                        let index = spoilerElement.index
                        if let parentElement = spoilerElement.parent as? DDXMLElement {
                            spoilerElement.detach()
                            parentElement.setOwner(xmlDocument)

                            let buttonElement = DDXMLElement(name: "input")
                            buttonElement.addAttribute(withName: "value", stringValue: "显示反白内容")
                            buttonElement.addAttribute(withName: "type", stringValue: "button")
                            buttonElement.addAttribute(withName: "style", stringValue: "font-size:12px;margin:2px 0;padding:4px 10px;border-radius:4px;")
                            buttonElement.addAttribute(withName: "onclick", stringValue: "var e = this.parentNode.getElementsByTagName('div')[0];e.style.display = '';e.style.border = '#aaa 1px solid';this.style.display = 'none';")

                            let containerElement = DDXMLElement(name: "div")
                            containerElement.addChild(buttonElement)
                            containerElement.addChild(spoilerElement)

                            parentElement.insertChild(containerElement, at: index)
                        }
                    }

                    return xmlDocument
                }

                func processIndents(xmlDocument: DDXMLDocument) -> DDXMLDocument {
                    if let paragraphs = (try? xmlDocument.nodes(forXPath: "//td[@class='t_f']//p[@style]")) as? [DDXMLElement] {
                        for paragraph in paragraphs {
                            paragraph.removeAttribute(forName: "style")
                        }
                    }
                    return xmlDocument
                }

                func fallbackRewriteImages(in rawHTML: String) -> String {
                    guard let imgRegex = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive]) else {
                        return rawHTML
                    }
                    let nsHTML = rawHTML as NSString
                    let matches = imgRegex.matches(in: rawHTML, options: [], range: NSRange(location: 0, length: nsHTML.length))
                    guard !matches.isEmpty else { return rawHTML }

                    func extractAttr(_ name: String, from tag: String) -> String? {
                        let pattern = #"\b"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)')"#
                        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                              let match = regex.firstMatch(in: tag, options: [], range: NSRange(tag.startIndex..., in: tag)) else {
                            return nil
                        }
                        for g in 1...2 where match.range(at: g).location != NSNotFound {
                            if let r = Range(match.range(at: g), in: tag) {
                                return String(tag[r])
                            }
                        }
                        return nil
                    }

                    let mutable = NSMutableString(string: rawHTML)
                    var fallbackIndex = matches.count
                    for match in matches.reversed() {
                        let tag = nsHTML.substring(with: match.range)
                        let fileAttr = extractAttr("file", from: tag)
                        let srcAttr = extractAttr("src", from: tag)
                        let rawCandidate = (fileAttr?.isEmpty == false ? fileAttr : srcAttr)
                        guard let candidate = rawCandidate, !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            fallbackIndex -= 1
                            continue
                        }
                        let resolvedSrc = resolveImageURLString(candidate)
                        let replacement: String
                        if let localPath = localMahjongFacePath(for: resolvedSrc) {
                            replacement = "<img src=\"\(localPath)\" />"
                        } else {
                            let isSmiley = resolvedSrc.lowercased().contains("/image/smiley/")
                            let shouldLoad = isSmiley || AppEnvironment.current.settings.displayImage.value == true || AppEnvironment.current.reachability.isReachableViaWiFi()
                            let displaySrc: String
                            if shouldLoad {
                                displaySrc = resolvedSrc
                                    .s1_replace(pattern: "(?i)^https", with: "images")
                                    .s1_replace(pattern: "(?i)^http", with: "image")
                            } else {
                                displaySrc = templateBundle().path(forResource: "Placeholder", ofType: "png", inDirectory: "image") ?? resolvedSrc
                            }
                            if isSmiley {
                                replacement = "<img src=\"\(displaySrc)\" />"
                            } else {
                                let imgID = "\(floorID)-img\(fallbackIndex)"
                                let escapedSrc = resolvedSrc
                                    .replacingOccurrences(of: "\\", with: "\\\\")
                                    .replacingOccurrences(of: "'", with: "\\'")
                                replacement = "<a href=\"javascript:void(0);\" onclick=\"window.webkit.messageHandlers.stage1st.postMessage({'type': 'image', 'src': '\(escapedSrc)', 'id': '\(imgID)'})\"><img id=\"\(imgID)\" src=\"\(displaySrc)\" /></a>"
                            }
                        }
                        mutable.replaceCharacters(in: match.range, with: replacement)
                        fallbackIndex -= 1
                    }
                    return mutable as String
                }

                guard
                    let data = HTMLString.data(using: .utf8),
                    let xmlDocument = try? DDXMLDocument(data: data, options: 0)
                else {
                    S1LogWarn("[PageRenderer] XML parse failed for floor \(floorID); using fallback image rewriter")
                    return fallbackRewriteImages(in: HTMLString)
                }

                let processes = [
                    processImages,
                    processSpoilers,
                    processIndents,
                ]

                let processedDocument = processes.reduce(xmlDocument) { data, process in process(data) }
                if let tdNode = (try? processedDocument.nodes(forXPath: "//td[@class='t_f']"))?.first {
                    let serialized = tdNode.xmlString(withOptions: UInt(XMLNodePrettyPrint))
                    if !serialized.isEmpty {
                        return serialized.replacingOccurrences(of: "<br></br>", with: "<br />")
                    }
                }
                let processedString = processedDocument.xmlString(withOptions: UInt(XMLNodePrettyPrint)) as NSString
                if processedString.length > 200 {
                    let clamppedString = processedString.substring(with: NSRange(
                        location: 183,
                        length: processedString.length - 183 - 17
                    ))
                    if !clamppedString.isEmpty {
                        return clamppedString.replacingOccurrences(of: "<br></br>", with: "<br />")
                    }
                }

                S1LogError("[PageRenderer] Fail to extract serialized td for floor \(floorID); falling back")
                return fallbackRewriteImages(in: HTMLString)
            }

            guard let content = content else {
                S1LogWarn("[PageRenderer] nil content in floor \(floor.id)")
                return ""
            }

            var processedContent = process(HTMLString: content, with: floor.id)

            if AppEnvironment.current.settings.removeTails.value {
                processedContent = stripTails(content: processedContent)
            }

            return processedContent
        }

        func processAuthor(floor: Floor) -> String {
            if let topicAuthorID = topicAuthorID, topicAuthorID == floor.author.id, let floorIndexMark = floor.indexMark, floorIndexMark != "楼主" {
                return "\(floor.author.name) (楼主)"
            }

            return floor.author.name
        }

        func processIndexMark(indexMark: String?) -> String {
            switch indexMark {
            case .none:
                return "N"
            case let .some(mark) where mark != "楼主":
                return "#\(mark)"
            default:
                return "楼主"
            }
        }

        func processAttachments(attachmentImageURLs: [String: URL]) -> [[String: String]] {
            let shouldLoad = AppEnvironment.current.settings.displayImage.value == true
                || AppEnvironment.current.reachability.isReachableViaWiFi()
            let placeholderPath = templateBundle().path(forResource: "Placeholder", ofType: "png", inDirectory: "image") ?? ""
            return attachmentImageURLs
                .sorted { (Int($0.key) ?? Int.max) < (Int($1.key) ?? Int.max) }
                .map { attachmentID, attachmentURL in
                    let resolved = NetworkSessionPolicy.normalizeForumOriginURL(attachmentURL.absoluteString)
                    let displayURL = shouldLoad
                        ? resolved.s1_replace(pattern: "(?i)^https", with: "images").s1_replace(pattern: "(?i)^http", with: "image")
                        : placeholderPath
                    let escapedTrueURL = resolved
                        .replacingOccurrences(of: "\\", with: "\\\\")
                        .replacingOccurrences(of: "'", with: "\\'")
                    return [
                        "url": displayURL,
                        "trueURL": escapedTrueURL,
                        "ID": attachmentID,
                    ]
                }
        }

        func escapePollHTML(_ text: String) -> String {
            return text
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
        }

        func sanitizePollColor(_ raw: String?) -> String {
            guard let raw = raw?.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines)),
                  raw.count == 6,
                  raw.range(of: "^[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else {
                return "#5B8FF9"
            }
            return "#\(raw)"
        }

        func renderPollHTML(for poll: FloorPoll?) -> String? {
            guard let poll = poll, !poll.options.isEmpty else { return nil }

            let modeText = poll.maxChoices > 1 ? "多选（最多 \(poll.maxChoices) 项）" : "单选"
            var metaParts = [modeText, "共 \(poll.votersCount) 人参与"]
            if poll.isExpired {
                metaParts.append("已结束")
            } else if poll.expirationTimestamp > 0 {
                let remain = Int(Double(poll.expirationTimestamp) - Date().timeIntervalSince1970)
                if remain > 86400 {
                    metaParts.append("剩余 \(remain / 86400) 天")
                } else if remain > 3600 {
                    metaParts.append("剩余 \(remain / 3600) 小时")
                } else if remain > 0 {
                    metaParts.append("即将截止")
                }
            }
            if !poll.isResultVisible {
                metaParts.append("投票后可见")
            }

            var html = "<div class=\"s1-poll\" data-max-choices=\"\(poll.maxChoices)\">"
            html += "<div class=\"s1-poll-header\">"
            html += "<span class=\"s1-poll-title\">投票</span>"
            html += "<span class=\"s1-poll-meta\">\(escapePollHTML(metaParts.joined(separator: " · ")))</span>"
            html += "</div>"

            let checkClass = poll.maxChoices > 1 ? "s1-poll-check" : "s1-poll-check radio"
            for (idx, option) in poll.options.enumerated() {
                let escapedID = escapePollHTML(option.id)
                let escapedTitle = escapePollHTML(option.title)
                let rowClass = poll.canVote ? "s1-poll-option votable" : "s1-poll-option"
                let onClickAttr = poll.canVote ? " onclick=\"window.s1TogglePollOption(this, \(poll.maxChoices))\"" : ""

                html += "<div class=\"\(rowClass)\" data-option-id=\"\(escapedID)\"\(onClickAttr)>"
                html += "<div class=\"s1-poll-row\">"
                html += "<div class=\"s1-poll-left\">"
                if poll.canVote {
                    html += "<span class=\"\(checkClass)\"></span>"
                }
                html += "<span class=\"s1-poll-label\">\(idx + 1). \(escapedTitle)</span>"
                html += "</div>"
                if poll.isResultVisible {
                    let statText = "\(option.percent)% (\(option.votes))"
                    html += "<span class=\"s1-poll-stat\">\(escapePollHTML(statText))</span>"
                }
                html += "</div>"

                if poll.isResultVisible {
                    let rawPct = Double(option.percent) ?? 0.0
                    let clampedPct = min(max(rawPct, 0.0), 100.0)
                    let barColor = sanitizePollColor(option.color)
                    html += "<div class=\"pbg\"><div class=\"pbr\" style=\"width: \(String(format: "%.2f", clampedPct))%; background-color: \(barColor);\"></div></div>"
                }
                html += "</div>"
            }

            html += "<div class=\"s1-poll-footer\">"
            if poll.canVote {
                html += "<div class=\"s1-poll-submit\" onclick=\"window.s1SubmitPoll(this)\">提交投票</div>"
                let hintDefault = poll.maxChoices > 1 ? "点击选项选择（最多 \(poll.maxChoices) 项）" : "点击选项后提交投票"
                html += "<div class=\"s1-poll-hint\">\(hintDefault)</div>"
            } else if poll.isExpired {
                html += "<div class=\"s1-poll-hint\">此投票已结束</div>"
            } else if AppEnvironment.current.settings.currentUsername.value == nil {
                html += "<div class=\"s1-poll-hint\">登录后可参与投票</div>"
            } else {
                html += "<div class=\"s1-poll-hint\">您已参与投票或暂无投票权限</div>"
            }
            html += "</div>"

            if poll.canVote {
                html += """
                <script>
                window.s1TogglePollOption = function(el, maxChoices) {
                    var box = el.closest('.s1-poll');
                    if (!box) { return; }
                    var hint = box.querySelector('.s1-poll-hint');
                    if (maxChoices <= 1) {
                        var all = box.querySelectorAll('.s1-poll-option.selected');
                        for (var i = 0; i < all.length; i++) {
                            if (all[i] !== el) { all[i].classList.remove('selected'); }
                        }
                        el.classList.toggle('selected');
                    } else {
                        if (el.classList.contains('selected')) {
                            el.classList.remove('selected');
                        } else {
                            var selectedCount = box.querySelectorAll('.s1-poll-option.selected').length;
                            if (selectedCount >= maxChoices) {
                                if (hint) { hint.textContent = '最多只能选择 ' + maxChoices + ' 项'; }
                                return;
                            }
                            el.classList.add('selected');
                        }
                    }
                    var count = box.querySelectorAll('.s1-poll-option.selected').length;
                    if (hint) {
                        hint.textContent = count > 0
                            ? ('已选 ' + count + ' 项' + (maxChoices > 1 ? ' / 最多 ' + maxChoices + ' 项' : ''))
                            : (maxChoices > 1 ? ('点击选项选择（最多 ' + maxChoices + ' 项）') : '点击选项后提交投票');
                    }
                };
                window.s1SubmitPoll = function(btn) {
                    if (btn.classList.contains('disabled')) { return; }
                    var box = btn.closest('.s1-poll');
                    if (!box) { return; }
                    var selected = box.querySelectorAll('.s1-poll-option.selected');
                    var ids = [];
                    for (var i = 0; i < selected.length; i++) {
                        var oid = selected[i].getAttribute('data-option-id');
                        if (oid) { ids.push(oid); }
                    }
                    var hint = box.querySelector('.s1-poll-hint');
                    if (ids.length === 0) {
                        if (hint) { hint.textContent = '请先选择至少一个投票选项'; }
                        return;
                    }
                    btn.classList.add('disabled');
                    btn.textContent = '提交中...';
                    window.webkit.messageHandlers.stage1st.postMessage({ type: 'vote', optionIDs: ids });
                };
                </script>
                """
            }

            html += "</div>"
            return html
        }

        let isBlocked = userIsBlocked(with: floor.author.id)
        return [
            "index-mark": processIndexMark(indexMark: floor.indexMark),
            "author-ID": floor.author.id,
            "author-name": processAuthor(floor: floor),
            "post-time": floor.creationDate?.s1_gracefulDateTimeString() ?? "无日期",
            "ID": "\(floor.id)",
            "poll": isBlocked ? nil : renderPollHTML(for: floor.poll),
            "content": isBlocked ? "<td class=\"t_f\" id=\"postmessage_\(floor.id)\"><div class=\"s1-alert\">该用户已被您屏蔽</div></td>" : processContent(content: floor.content),
            "attachments": isBlocked ? [] : processAttachments(attachmentImageURLs: floor.floatingAttachments),
            "is-first": isFirstInPage,
        ]
    }

    // swiftlint:enable nesting
}
