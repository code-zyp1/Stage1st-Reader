//
//  NetworkModels.swift
//  Stage1st
//
//  Created by Zheng Li on 2018/10/20.
//  Copyright © 2018 Renaissance. All rights reserved.
//

import Foundation

public struct RawTopicList: Decodable {
    public struct Variables: Decodable {
        public let memberUid: String?
        public let memberUsername: String?
        public let memberAvatar: URL?
        public let formhash: String?
        public let notice: NoticeCount?
        public let forum: RawForum?
        public struct Thread: Decodable {
            public let tid: String
            public let readperm: String?
            public let author: String?
            public let authorid: String?
            public let subject: String?
            public let lastposter: String?
            public let views: String?
            public let replies: String?
            public let dbdateline: String?
            public let dblastpost: String?
            public let dateline: String?
            public let lastpost: String?
            public let displayorder: String?

            private enum CodingKeys: String, CodingKey {
                case tid
                case readperm
                case author
                case authorid
                case subject
                case lastposter
                case views
                case replies
                case dbdateline
                case dblastpost
                case dateline
                case lastpost
                case displayorder
            }

            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.tid = container.s1FlexString(.tid)
                self.readperm = container.s1FlexStringOptional(.readperm)
                self.author = container.s1FlexStringOptional(.author)
                self.authorid = container.s1FlexStringOptional(.authorid)
                self.subject = container.s1FlexStringOptional(.subject)
                self.lastposter = container.s1FlexStringOptional(.lastposter)
                self.views = container.s1FlexStringOptional(.views)
                self.replies = container.s1FlexStringOptional(.replies)
                self.dbdateline = container.s1FlexStringOptional(.dbdateline)
                self.dblastpost = container.s1FlexStringOptional(.dblastpost)
                self.dateline = container.s1FlexStringOptional(.dateline)
                self.lastpost = container.s1FlexStringOptional(.lastpost)
                self.displayorder = container.s1FlexStringOptional(.displayorder)
            }
        }
        public let threadList: [Thread]?
        private enum CodingKeys: String, CodingKey {
            case memberUid = "member_uid"
            case memberUsername = "member_username"
            case memberAvatar = "member_avatar"
            case formhash
            case notice
            case forum
            case threadList = "forum_threadlist"
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.memberUid = container.s1FlexStringOptional(.memberUid)
            self.memberUsername = container.s1FlexStringOptional(.memberUsername)
            self.memberAvatar = container.s1FlexURL(.memberAvatar)
            self.formhash = container.s1FlexStringOptional(.formhash)
            self.notice = try? container.decode(NoticeCount.self, forKey: .notice)
            self.forum = try? container.decode(RawForum.self, forKey: .forum)
            if let threads = try? container.decode([Thread].self, forKey: .threadList) {
                self.threadList = threads
            } else if let threadDict = try? container.decode([String: Thread].self, forKey: .threadList) {
                self.threadList = threadDict
                    .sorted { (Int($0.key) ?? Int.max) < (Int($1.key) ?? Int.max) }
                    .map { $0.value }
            } else {
                self.threadList = nil
            }
        }
    }
    public let variables: Variables?
    public let message: RawMessage?
    public let error: String?

    private enum CodingKeys: String, CodingKey {
        case variables = "Variables"
        case message = "Message"
        case error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.variables = try? container.decode(Variables.self, forKey: .variables)
        self.message = try? container.decode(RawMessage.self, forKey: .message)
        self.error = container.s1FlexStringOptional(.error)
    }
}
