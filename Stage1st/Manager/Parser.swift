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
                S1LogDebug("Extract Topic \(topic)")
                return topic
            }
        }

        // Old Html Scheme
        let result2 = S1Global.regexExtract(from: urlString, withPattern: #""read-htm-tid-([0-9]+)\.html""#, andColums: [1]) ?? []
        if result2.count == 1 {
            let topicIDString = result2[0]

            if let topicID = Int(topicIDString) {
                let topic = S1Topic(topicID: NSNumber(value: topicID))
                topic.lastViewedPage = 1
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

        let nameRegex = try? NSRegularExpression(pattern: #"\bname\s*=\s*"([^"]*)""#, options: [.caseInsensitive])
        let valueRegex = try? NSRegularExpression(pattern: #"\bvalue\s*=\s*"([^"]*)""#, options: [.caseInsensitive, .dotMatchesLineSeparators])

        let matches = tagRegex.matches(in: responseString, options: [], range: NSRange(responseString.startIndex..., in: responseString))
        var info = [String: String]()

        for match in matches {
            guard let tagRange = Range(match.range, in: responseString) else { continue }
            let tag = String(responseString[tagRange])
            let tagNSRange = NSRange(tag.startIndex..., in: tag)

            guard let nameMatch = nameRegex?.firstMatch(in: tag, options: [], range: tagNSRange),
                  let nameRange = Range(nameMatch.range(at: 1), in: tag),
                  let valueMatch = valueRegex?.firstMatch(in: tag, options: [], range: tagNSRange),
                  let valueRange = Range(valueMatch.range(at: 1), in: tag) else {
                continue
            }

            let key = String(tag[nameRange])
            let rawValue = String(tag[valueRange])
            if key == "noticetrimstr" {
                info[key] = rawValue.aibo_stringByUnescapingFromHTML()
            } else {
                info[key] = rawValue
            }
        }

        guard !info.isEmpty else {
            S1LogWarn("[Parser] replyFloorInfo extracted 0 inputs; body prefix: \(responseString.prefix(240))")
            return nil
        }
        return info
    }
}
