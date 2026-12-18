//
//  RawFloorList.swift
//  Stage1st
//
//  Created by Zheng Li on 2019/1/6.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation

public struct RawFloorList: Decodable {
    public struct Variables: Decodable {
        public let memberUid: String?
        public let memberUsername: String?
        public let memberAvatar: URL?
        public let formhash: String?
        public let notice: NoticeCount?
        public struct Thread: Decodable {
            public let tid: String
            public let fid: String
            public let subject: String?
            public let authorid: String
            public let views: String
            public let author: String
            public let lastpost: String
            public let replies: String

            private enum CodingKeys: String, CodingKey {
                case tid
                case fid
                case subject
                case authorid
                case views
                case author
                case lastpost
                case replies
            }

            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let tid = container.s1FlexString(.tid)
                guard !tid.isEmpty else {
                    throw DecodingError.keyNotFound(
                        CodingKeys.tid,
                        DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Missing required non-empty tid")
                    )
                }
                self.tid = tid
                self.fid = container.s1FlexString(.fid)
                self.subject = container.s1FlexStringOptional(.subject)
                self.authorid = container.s1FlexString(.authorid)
                self.views = container.s1FlexString(.views, default: "0")
                self.author = container.s1FlexString(.author)
                self.lastpost = container.s1FlexString(.lastpost)
                self.replies = container.s1FlexString(.replies, default: "0")
            }
        }
        public let thread: Thread?
        public struct Post: Decodable {
            public let pid: String
            public let tid: String
            public let first: String
            public let author: String
            public let authorid: String
            public let dateline: String?
            public let message: String?
            public let anonymous: String?
            public let attachment: String?
            public let status: String?
            public let username: String?
            public let adminid: String?
            public let groupid: String?
            public let memberstatus: String?
            public let number: String?
            public let position: String?
            public let dbdateline: String?
            public struct Attachment: Decodable {
                public let aid: String?
                public let tid: String?
                public let pid: String?
                public let uid: String?
                public let dateline: String?
                public let filename: String?
                public let filesize: String?
                public let attachment: String?
                public let remote: String?
                public let description: String?
                public let readperm: String?
                public let price: String?
                public let isimage: String?
                public let width: String?
                public let thumb: String?
                public let picid: String?
                public let ext: String?
                public let imgalt: String?
                public let attachicon: String?
                public let attachsize: String?
                public let attachimg: String?
                public let payed: String?
                public let url: URL?
                public let dbdateline: String?
                public let downloads: String?

                private enum CodingKeys: String, CodingKey {
                    case aid, tid, pid, uid, dateline, filename, filesize, attachment, remote
                    case description, readperm, price, isimage, width, thumb, picid, ext
                    case imgalt, attachicon, attachsize, attachimg, payed, url, dbdateline, downloads
                }

                public init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    self.aid = container.s1FlexStringOptional(.aid)
                    self.tid = container.s1FlexStringOptional(.tid)
                    self.pid = container.s1FlexStringOptional(.pid)
                    self.uid = container.s1FlexStringOptional(.uid)
                    self.dateline = container.s1FlexStringOptional(.dateline)
                    self.filename = container.s1FlexStringOptional(.filename)
                    self.filesize = container.s1FlexStringOptional(.filesize)
                    self.attachment = container.s1FlexStringOptional(.attachment)
                    self.remote = container.s1FlexStringOptional(.remote)
                    self.description = container.s1FlexStringOptional(.description)
                    self.readperm = container.s1FlexStringOptional(.readperm)
                    self.price = container.s1FlexStringOptional(.price)
                    self.isimage = container.s1FlexStringOptional(.isimage)
                    self.width = container.s1FlexStringOptional(.width)
                    self.thumb = container.s1FlexStringOptional(.thumb)
                    self.picid = container.s1FlexStringOptional(.picid)
                    self.ext = container.s1FlexStringOptional(.ext)
                    self.imgalt = container.s1FlexStringOptional(.imgalt)
                    self.attachicon = container.s1FlexStringOptional(.attachicon)
                    self.attachsize = container.s1FlexStringOptional(.attachsize)
                    self.attachimg = container.s1FlexStringOptional(.attachimg)
                    self.payed = container.s1FlexStringOptional(.payed)
                    self.url = container.s1FlexURL(.url)
                    self.dbdateline = container.s1FlexStringOptional(.dbdateline)
                    self.downloads = container.s1FlexStringOptional(.downloads)
                }
            }
            public let attachments: [String: Attachment]?
            public let imageList: [String]?

            private enum CodingKeys: String, CodingKey {
                case pid, tid, first, author, authorid, dateline, message, anonymous
                case attachment, status, username, adminid, groupid, memberstatus
                case number, position, dbdateline, attachments
                case imageList = "imagelist"
            }

            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.pid = container.s1FlexString(.pid)
                self.tid = container.s1FlexString(.tid)
                self.first = container.s1FlexString(.first, default: "0")
                self.author = container.s1FlexString(.author)
                self.authorid = container.s1FlexString(.authorid, default: "0")
                self.dateline = container.s1FlexStringOptional(.dateline)
                self.message = container.s1FlexStringOptional(.message)
                self.anonymous = container.s1FlexStringOptional(.anonymous)
                self.attachment = container.s1FlexStringOptional(.attachment)
                self.status = container.s1FlexStringOptional(.status)
                self.username = container.s1FlexStringOptional(.username)
                self.adminid = container.s1FlexStringOptional(.adminid)
                self.groupid = container.s1FlexStringOptional(.groupid)
                self.memberstatus = container.s1FlexStringOptional(.memberstatus)
                self.number = container.s1FlexStringOptional(.number)
                self.position = container.s1FlexStringOptional(.position)
                self.dbdateline = container.s1FlexStringOptional(.dbdateline)
                self.attachments = try? container.decode([String: Attachment].self, forKey: .attachments)
                self.imageList = try? container.decode([String].self, forKey: .imageList)
            }
        }
        public struct SpecialPoll: Decodable {
            public struct Option: Decodable {
                public let pollOptionID: String
                public let pollOption: String
                public let votes: String
                public let width: String?
                public let percent: String
                public let color: String?

                private enum CodingKeys: String, CodingKey {
                    case pollOptionID = "polloptionid"
                    case pollOption = "polloption"
                    case votes
                    case width
                    case percent
                    case color
                }

                public init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    self.pollOptionID = container.s1FlexString(.pollOptionID)
                    self.pollOption = container.s1FlexString(.pollOption)
                    self.votes = container.s1FlexString(.votes, default: "0")
                    self.width = container.s1FlexStringOptional(.width)
                    self.percent = container.s1FlexString(.percent, default: "0")
                    self.color = container.s1FlexStringOptional(.color)
                }
            }

            public let options: [Option]
            public let expirations: String
            public let multiple: String
            public let maxChoices: String
            public let votersCount: String
            public let visiblePoll: String
            public let allowVote: String

            private enum CodingKeys: String, CodingKey {
                case pollOptions = "polloptions"
                case expirations
                case multiple
                case maxChoices = "maxchoices"
                case votersCount = "voterscount"
                case visiblePoll = "visiblepoll"
                case allowVote = "allowvote"
            }

            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let dict = try? container.decode([String: Option].self, forKey: .pollOptions) {
                    self.options = dict
                        .sorted { lhs, rhs in
                            let li = Int(lhs.key) ?? Int.max
                            let ri = Int(rhs.key) ?? Int.max
                            if li != ri { return li < ri }
                            return lhs.key < rhs.key
                        }
                        .map { $0.value }
                } else if let array = try? container.decode([Option].self, forKey: .pollOptions) {
                    self.options = array
                } else {
                    self.options = []
                }
                self.expirations = container.s1FlexString(.expirations, default: "0")
                self.multiple = container.s1FlexString(.multiple, default: "0")
                self.maxChoices = container.s1FlexString(.maxChoices, default: "1")
                self.votersCount = container.s1FlexString(.votersCount, default: "0")
                self.visiblePoll = container.s1FlexString(.visiblePoll, default: "0")
                self.allowVote = container.s1FlexString(.allowVote, default: "")
            }
        }
        public let specialPoll: SpecialPoll?
        public let postList: [Post]?

        private enum CodingKeys: String, CodingKey {
            case memberUid = "member_uid"
            case memberUsername = "member_username"
            case memberAvatar = "member_avatar"
            case formhash
            case notice
            case thread
            case specialPoll = "special_poll"
            case postList = "postlist"
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.memberUid = container.s1FlexStringOptional(.memberUid)
            self.memberUsername = container.s1FlexStringOptional(.memberUsername)
            self.memberAvatar = container.s1FlexURL(.memberAvatar)
            self.formhash = container.s1FlexStringOptional(.formhash)
            self.notice = try? container.decode(NoticeCount.self, forKey: .notice)
            self.thread = try? container.decode(Thread.self, forKey: .thread)
            self.specialPoll = try? container.decode(SpecialPoll.self, forKey: .specialPoll)
            if let posts = try? container.decode([Post].self, forKey: .postList) {
                self.postList = posts
            } else if let postDict = try? container.decode([String: Post].self, forKey: .postList) {
                self.postList = postDict
                    .sorted { (Int($0.key) ?? Int.max) < (Int($1.key) ?? Int.max) }
                    .map { $0.value }
            } else {
                self.postList = nil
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
