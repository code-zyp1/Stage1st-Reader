//
//  NoticeList.swift
//  Stage1st
//
//  Created by Claude on 2025/6/27.
//  Copyright © 2025 Renaissance. All rights reserved.
//

import Foundation
import CodableExtensions

public struct NoticeList: Codable {
    public let list: [Notice]
    public let memberUsername: String?
    public let serverMessage: String?
    public let serverError: String?

    public init(list: [Notice], memberUsername: String? = nil, serverMessage: String? = nil, serverError: String? = nil) {
        self.list = list
        self.memberUsername = memberUsername
        self.serverMessage = serverMessage
        self.serverError = serverError
    }

    public init(from rawNoticeList: RawNoticeList) {
        self.list = rawNoticeList.list.map { Notice(from: $0) }
        self.memberUsername = rawNoticeList.info.memberUsername
        self.serverMessage = rawNoticeList.message?.description
        self.serverError = nil
    }

    private enum FirstLevelCodingKeys: String, CodingKey {
        case info = "Variables"
        case message = "Message"
        case error
    }

    private enum SecondLevelCodingKeys: String, CodingKey {
        case list
        case memberUsername = "member_username"
    }

    private struct LossyNotice: Decodable {
        let value: Notice?

        init(from decoder: Decoder) throws {
            self.value = try? Notice(from: decoder)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: FirstLevelCodingKeys.self)
        let rawMessage = try? container.decode(RawMessage.self, forKey: .message)
        self.serverMessage = rawMessage?.description
        self.serverError = container.s1FlexStringOptional(.error)

        guard let variablesContainer = try? container.nestedContainer(keyedBy: SecondLevelCodingKeys.self, forKey: .info) else {
            self.memberUsername = nil
            self.list = []
            return
        }

        self.memberUsername = variablesContainer.s1FlexStringOptional(.memberUsername)

        if let lossyArray = try? variablesContainer.decode([LossyNotice].self, forKey: .list) {
            self.list = lossyArray.compactMap { $0.value }
        } else if let lossyDict = try? variablesContainer.decode([String: LossyNotice].self, forKey: .list) {
            self.list = lossyDict
                .sorted { lhs, rhs in
                    if let li = Int(lhs.key), let ri = Int(rhs.key), li != ri {
                        return li > ri
                    }
                    let ld = lhs.value.value?.dateline ?? .distantPast
                    let rd = rhs.value.value?.dateline ?? .distantPast
                    return ld > rd
                }
                .compactMap { $0.value.value }
        } else {
            self.list = []
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: FirstLevelCodingKeys.self)
        var variablesContainer = container.nestedContainer(keyedBy: SecondLevelCodingKeys.self, forKey: .info)
        try variablesContainer.encode(list, forKey: .list)
    }
}

public struct NoticeVar: Codable {
    public let tid: String?
    public let pid: String?
    public let subject: String?
    public let actoruid: String?
    public let actorusername: String?

    private enum CodingKeys: String, CodingKey {
        case tid
        case pid
        case subject
        case actoruid
        case actorusername
    }

    public init(tid: String?, pid: String?, subject: String?, actoruid: String?, actorusername: String?) {
        self.tid = tid
        self.pid = pid
        self.subject = subject
        self.actoruid = actoruid
        self.actorusername = actorusername
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tid = container.s1FlexStringOptional(.tid)
        self.pid = container.s1FlexStringOptional(.pid)
        self.subject = container.s1FlexStringOptional(.subject)
        self.actoruid = container.s1FlexStringOptional(.actoruid)
        self.actorusername = container.s1FlexStringOptional(.actorusername)
    }
}

public struct Notice: Codable {
    public let type: Kind
    public let new: Bool
    public let authorid: Int
    public let author: String?
    public let note: String
    public let dateline: Date
    public let notevar: NoticeVar?

    public enum Kind {
        case post
        case at
        case unknown(String)
    }

    public init(from replyNotice: ReplyNotice) {
        self.type = Kind(from: replyNotice.type)
        self.new = replyNotice.new
        self.authorid = replyNotice.authorid
        self.author = replyNotice.author
        self.note = replyNotice.note
        self.dateline = replyNotice.dateline
        self.notevar = nil
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case new
        case authorid
        case author
        case note
        case dateline
        case notevar
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typeString = container.s1FlexString(.type, default: "post")
        switch typeString {
        case "post":
            self.type = .post
        case "at":
            self.type = .at
        default:
            self.type = .unknown(typeString)
        }
        let newRaw = container.s1FlexString(.new, default: "0").lowercased()
        self.new = (newRaw == "1" || newRaw == "true")
        let decodedNotevar = try? container.decode(NoticeVar.self, forKey: .notevar)
        self.notevar = decodedNotevar

        let topAuthorID = container.s1FlexInt(.authorid, default: 0)
        if topAuthorID > 0 {
            self.authorid = topAuthorID
        } else if let actorUIDString = decodedNotevar?.actoruid, let actorUID = Int(actorUIDString) {
            self.authorid = actorUID
        } else {
            self.authorid = 0
        }

        let topAuthor = container.s1FlexStringOptional(.author)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let topAuthor = topAuthor, !topAuthor.isEmpty {
            self.author = topAuthor
        } else {
            self.author = decodedNotevar?.actorusername
        }

        self.note = container.s1FlexString(.note)
        let rawDateline = container.s1FlexStringOptional(.dateline)
        self.dateline = DiscuzDateParser.parse(timestamp: rawDateline, formatted: rawDateline)
            ?? Date(timeIntervalSince1970: 0)
    }
}

extension Notice.Kind {
    public init(from replyNoticeKind: ReplyNotice.Kind) {
        switch replyNoticeKind {
        case .post:
            self = .post
        case .at:
            self = .at
        case .unknown(let value):
            self = .unknown(value)
        }
    }
}

extension Notice.Kind: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let stringValue = try container.decode(String.self)
        switch stringValue {
        case "post":
            self = .post
        case "at":
            self = .at
        default:
            self = .unknown(stringValue)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self.rawValue)
    }

    public var rawValue: String {
        switch self {
        case .post:
            return "post"
        case .at:
            return "at"
        case .unknown(let rawValue):
            return rawValue
        }
    }
}