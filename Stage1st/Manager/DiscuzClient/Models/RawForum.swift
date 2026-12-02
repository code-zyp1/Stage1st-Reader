//
//  RawForum.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/1/6.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation

// MARK: - Flexible Discuz JSON Decoding & Date Helpers

extension KeyedDecodingContainer {
    func s1FlexStringOptional(_ key: Key) -> String? {
        if let value = try? decode(String.self, forKey: key) {
            return value
        }
        if let value = try? decode(Bool.self, forKey: key) {
            return value ? "1" : "0"
        }
        if let value = try? decode(Int.self, forKey: key) {
            return String(value)
        }
        if let value = try? decode(Double.self, forKey: key) {
            return String(Int(value))
        }
        return nil
    }

    func s1FlexString(_ key: Key, default defaultValue: String = "") -> String {
        return s1FlexStringOptional(key) ?? defaultValue
    }

    func s1FlexInt(_ key: Key, default defaultValue: Int = 0) -> Int {
        guard let raw = s1FlexStringOptional(key) else { return defaultValue }
        return Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? defaultValue
    }

    func s1FlexURL(_ key: Key) -> URL? {
        guard let raw = s1FlexStringOptional(key)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return URL(string: raw)
    }
}

enum DiscuzDateParser {
    private static let shanghaiTimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    private static let dateFormats: [String] = [
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd HH:mm",
        "yyyy-M-d HH:mm:ss",
        "yyyy-M-d HH:mm",
        "yyyy-MM-dd",
        "yyyy-M-d"
    ]

    static func parse(timestamp: String?, formatted: String?) -> Date? {
        if let tsString = timestamp?.trimmingCharacters(in: .whitespacesAndNewlines),
           let ts = TimeInterval(tsString), ts > 0 {
            return Date(timeIntervalSince1970: ts)
        }
        return parse(formatted)
    }

    static func parse(_ raw: String?) -> Date? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }

        // Discuz frequently wraps relative dates in <span title="2026-12-2 19:05">...</span>
        if let regex = try? NSRegularExpression(pattern: #"title\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            let titleValue = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = parsePlainDateString(titleValue) {
                return parsed
            }
        }

        // Strip HTML tags & &nbsp;
        text = text
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return parsePlainDateString(text)
    }

    private static func parsePlainDateString(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        if let ts = TimeInterval(text), ts > 1_000_000_000 {
            return Date(timeIntervalSince1970: ts)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = shanghaiTimeZone

        for format in dateFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) {
                return date
            }
        }

        let now = Date()
        if text.contains("刚刚") {
            return now
        }
        if text.contains("半小时前") {
            return now.addingTimeInterval(-1800)
        }
        if let num = firstInteger(in: text) {
            if text.contains("秒前") {
                return now.addingTimeInterval(-TimeInterval(num))
            }
            if text.contains("分钟前") {
                return now.addingTimeInterval(-TimeInterval(num * 60))
            }
            if text.contains("小时前") {
                return now.addingTimeInterval(-TimeInterval(num * 3600))
            }
            if text.contains("天前") {
                return now.addingTimeInterval(-TimeInterval(num * 86400))
            }
        }
        if text.hasPrefix("昨天") || text.hasPrefix("前天") {
            let daysAgo = text.hasPrefix("昨天") ? -1 : -2
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = shanghaiTimeZone
            if let baseDay = calendar.date(byAdding: .day, value: daysAgo, to: now) {
                let timePart = text
                    .replacingOccurrences(of: "昨天", with: "")
                    .replacingOccurrences(of: "前天", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let comps = timePart.split(separator: ":").compactMap { Int($0) }
                if comps.count >= 2 {
                    return calendar.date(bySettingHour: comps[0], minute: comps[1], second: 0, of: baseDay)
                }
                return baseDay
            }
        }
        return nil
    }

    private static func firstInteger(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d+)"#, options: []),
              let match = regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }
}

public struct RawForum: Decodable {
    public let id: String
    public let name: String
    public let threadCount: String
    public let postCount: String
    public let rules: String?

    private enum CodingKeys: String, CodingKey {
        case id = "fid"
        case name
        case threadCount = "threads"
        case postCount = "posts"
        case rules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = container.s1FlexString(.id, default: "0")
        self.name = container.s1FlexString(.name)
        self.threadCount = container.s1FlexString(.threadCount, default: "0")
        self.postCount = container.s1FlexString(.postCount, default: "0")
        self.rules = container.s1FlexStringOptional(.rules)
    }
}
