//
//  Parser.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/3/9.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation

enum Parser {

    static func extractTopic(from urlString: String) -> S1Topic? {

        // Current Html Scheme
        let result1 = S1Global.regexExtract(from: urlString, withPattern: #"thread-([0-9]+)-([0-9]+)-[0-9]+\.html"#, andColums: [1, 2]) ?? []
        if result1.count == 2 {
            let topicIDString = result1[0]
            let topicPageString = result1[1]

            if let topicID = Int(topicIDString), let topicPage = Int(topicPageString) {
                let topic = S1Topic(topicID: NSNumber(value: topicID))
                topic.lastViewedPage = NSNumber(value: topicPage)
                topic.locateFloorIDTag = URLComponents(string: urlString)?.fragment
                S1LogDebug("Extract Topic \(topic)")
                return topic
            }
        }

        // Old Html Scheme
        let result2 = S1Global.regexExtract(from: urlString, withPattern: #"read-htm-tid-([0-9]+)\.html"#, andColums: [1]) ?? []
        if result2.count == 1 {
            let topicIDString = result2[0]

            if let topicID = Int(topicIDString) {
                let topic = S1Topic(topicID: NSNumber(value: topicID))
                topic.lastViewedPage = 1
                topic.locateFloorIDTag = URLComponents(string: urlString)?.fragment
                S1LogDebug("Extract Topic \(topic)")
                return topic
            }
        }

        // PHP Scheme
        let queryDict = self.extractQuerys(from: urlString)
        if
            let topicIDString = queryDict["tid"],
            let topicID = Int(topicIDString)
        {
            let topic = S1Topic(topicID: NSNumber(value: topicID))
            if
                let topicPageString = queryDict["page"],
                let topicPage = Int(topicPageString)
            {
                topic.lastViewedPage = NSNumber(value: topicPage)
            }
            topic.locateFloorIDTag = URLComponents(string: urlString)?.fragment
            S1LogDebug("Extract Topic \(topic)")
            return topic
        }

        S1LogError("Failed to Extract topic from \(urlString)")
        return nil
    }

    static func extractQuerys(from urlString: String) -> [String: String] {
        var result = [String: String]()
        var cleaned = urlString
        while cleaned.contains("&amp;") {
            cleaned = cleaned.replacingOccurrences(of: "&amp;", with: "&")
        }

        guard let components = URLComponents(string: cleaned) else {
            return result
        }

        for item in components.queryItems ?? [] {
            result[item.name] = item.value
        }

        return result
    }

    static func replyFloorInfo(from responseString: String?) -> [String: String]? {
        guard let responseString = responseString, !responseString.isEmpty else { return nil }

        // Parse each <input ...> tag independently so attribute order, newlines, or '>' inside
        // double-quoted noticetrimstr values never break extraction.
        let inputTagPattern = #"<input\b(?:[^"'>]|"[^"]*"|'[^']*')*>"#
        guard let tagRegex = try? NSRegularExpression(pattern: inputTagPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }

        let typeRegex = try? NSRegularExpression(pattern: #"\btype\s*=\s*(?:"([^"]*)"|'([^']*)')"#, options: [.caseInsensitive])
        let nameRegex = try? NSRegularExpression(pattern: #"\bname\s*=\s*(?:"([^"]*)"|'([^']*)')"#, options: [.caseInsensitive])
        let valueRegex = try? NSRegularExpression(pattern: #"\bvalue\s*=\s*(?:"([^"]*)"|'([^']*)')"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
        let checkedRegex = try? NSRegularExpression(pattern: #"\bchecked\b"#, options: [.caseInsensitive])

        func captureAttr(_ regex: NSRegularExpression?, in tag: String, range: NSRange) -> String? {
            guard let match = regex?.firstMatch(in: tag, options: [], range: range) else { return nil }
            for idx in 1...2 where match.range(at: idx).location != NSNotFound {
                if let r = Range(match.range(at: idx), in: tag) {
                    return String(tag[r])
                }
            }
            return nil
        }

        let matches = tagRegex.matches(in: responseString, options: [], range: NSRange(responseString.startIndex..., in: responseString))
        var info = [String: String]()

        for match in matches {
            guard let tagRange = Range(match.range, in: responseString) else { continue }
            let tag = String(responseString[tagRange])
            let tagNSRange = NSRange(tag.startIndex..., in: tag)

            let inputType = (captureAttr(typeRegex, in: tag, range: tagNSRange) ?? "text").lowercased()
            if inputType == "checkbox" || inputType == "radio" {
                guard checkedRegex?.firstMatch(in: tag, options: [], range: tagNSRange) != nil else {
                    continue
                }
            } else if inputType == "submit" || inputType == "button" || inputType == "reset" || inputType == "file" {
                continue
            }

            guard let key = captureAttr(nameRegex, in: tag, range: tagNSRange), !key.isEmpty,
                  let rawValue = captureAttr(valueRegex, in: tag, range: tagNSRange) else {
                continue
            }

            if key == "noticetrimstr" || key == "noticeauthormsg" {
                info[key] = rawValue.aibo_stringByUnescapingFromHTML()
            } else {
                info[key] = rawValue
            }
        }

        let hasQuoteMarker = info["noticetrimstr"] != nil || info["reppid"] != nil || info["noticeauthor"] != nil
        guard hasQuoteMarker else {
            S1LogWarn("[Parser] replyFloorInfo missing quote fields (keys=\(info.keys.sorted())); body prefix: \(responseString.prefix(240))")
            return nil
        }
        return info
    }
}
