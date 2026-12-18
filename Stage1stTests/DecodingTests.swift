//
//  DecodingTests.swift
//  Stage1stTests
//
//  Created by Zheng Li on 2019/3/4.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation
import XCTest
@testable import Stage1st

class Fixture {

    func data(path: String) -> Data {
        let testBundle = Bundle(for: type(of:self))
        let fixturesURL = testBundle.url(forResource: "Fixtures", withExtension: nil)!
        let resourcePath = fixturesURL.appendingPathComponent(path)
        return try! Data(contentsOf: resourcePath)
    }
}

class DecodingTests: XCTestCase {

    func testDecodingTopicList1() throws {
        do {
            let data = Fixture().data(path: "TopicListDecoding/1.json")
            let _ = try JSONDecoder().decode(RawTopicList.self, from: data)
        } catch {
            XCTAssert(false, "\(error)")
        }
    }

    func testDecodingTopicList2() throws {
        do {
            let data = Fixture().data(path: "TopicListDecoding/2.json")
            let _ = try JSONDecoder().decode(RawTopicList.self, from: data)
        } catch {
            XCTAssert(false, "\(error)")
        }
    }

    func testDecodingFloorList1() throws {
        do {
            let data = Fixture().data(path: "FloorListDecoding/1.json")
            let _ = try JSONDecoder().decode(RawFloorList.self, from: data)
        } catch {
            XCTAssert(false, "\(error)")
        }
    }

    func testDecodingFloorList2() throws {
        let data = Fixture().data(path: "FloorListDecoding/2.json")
        let decoded = try JSONDecoder().decode(RawFloorList.self, from: data)
        XCTAssertNil(decoded.variables?.thread)
        XCTAssertTrue(decoded.variables?.postList?.isEmpty ?? true)
        XCTAssertEqual(decoded.message?.messageval, "thread_nonexistence")
        XCTAssertFalse((decoded.message?.messagestr ?? "").isEmpty)
    }

    func testWAFDetectorDistinguishesRealChallengesFromForumContent() {
        let apiURL = URL(string: "https://stage1st.com/2b/api/mobile/index.php?module=viewthread&tid=123")!
        let searchURL = URL(string: "https://stage1st.com/2b/search.php?mod=forum")!

        let okJSONResponse = HTTPURLResponse(url: apiURL, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])
        let jsonMentioningCaptcha = #"{"Variables":{"postlist":[{"message":"最近论坛人机验证和滑动验证好烦"}]}}"#.data(using: .utf8)
        XCTAssertFalse(WAFDetector.isWAFChallenge(requestURL: apiURL, response: okJSONResponse, data: jsonMentioningCaptcha))

        let okHTMLResponse = HTTPURLResponse(url: searchURL, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])
        let discuzSearchHTML = #"<html><body><input name="formhash" value="abc123"><div id="threadlist">讨论人机验证与请完成安全验证的帖子</div></body></html>"#.data(using: .utf8)
        XCTAssertFalse(WAFDetector.isWAFChallenge(requestURL: searchURL, response: okHTMLResponse, data: discuzSearchHTML))

        let sysErrResponse = HTTPURLResponse(url: searchURL, statusCode: 503, httpVersion: nil, headerFields: ["Content-Type": "text/html"])
        let sysErrHTML = #"<html><title>stage1st.com - System Error</title><body>Discuz! Database Error</body></html>"#.data(using: .utf8)
        XCTAssertFalse(WAFDetector.isWAFChallenge(requestURL: searchURL, response: sysErrResponse, data: sysErrHTML))

        let esaHeaderResponse = HTTPURLResponse(
            url: apiURL,
            statusCode: 405,
            httpVersion: nil,
            headerFields: ["Content-Type": "text/html", "X-Tengine-Error": "denied by http_security_level"]
        )
        XCTAssertTrue(WAFDetector.isWAFChallenge(requestURL: apiURL, response: esaHeaderResponse, data: Data()))

        let esaBody = #"<html><script>var _waf_is_mobile = true; acw_sc__v2='abc';</script></html>"#.data(using: .utf8)
        XCTAssertTrue(WAFDetector.isWAFChallenge(requestURL: searchURL, response: okHTMLResponse, data: esaBody))
    }

    func testRawFloorListSpecialPollAndSparsePostList() throws {
        let json = """
        {
          "Variables": {
            "formhash": "1234abcd",
            "thread": {
              "tid": "2200001",
              "fid": "157",
              "subject": "投票测试帖",
              "authorid": "1001",
              "views": "500",
              "author": "tester",
              "lastpost": "1700000000",
              "replies": "12"
            },
            "special_poll": {
              "polloptions": {
                "2": {"polloptionid": "20", "polloption": "选项B", "votes": "5", "percent": "25.00"},
                "10": {"polloptionid": "30", "polloption": "选项C", "votes": "10", "percent": "50.00"},
                "1": {"polloptionid": "10", "polloption": "选项A", "votes": "5", "percent": "25.00"}
              },
              "expirations": "0",
              "multiple": "1",
              "maxchoices": "2",
              "voterscount": "20",
              "visiblepoll": "1",
              "allowvote": "1"
            },
            "postlist": {
              "10": {"pid": "1010", "tid": "2200001", "first": "0", "author": "u2", "authorid": "2", "message": "楼10"},
              "2": {"pid": "1002", "tid": "2200001", "first": "1", "author": "u1", "authorid": "1", "message": "主楼"}
            }
          },
          "Message": []
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(RawFloorList.self, from: json)
        XCTAssertEqual(decoded.variables?.thread?.tid, "2200001")
        XCTAssertNil(decoded.message)

        let poll = try XCTUnwrap(decoded.variables?.specialPoll)
        XCTAssertEqual(poll.options.map { $0.pollOptionID }, ["10", "20", "30"])
        XCTAssertEqual(poll.multiple, "1")
        XCTAssertEqual(poll.maxChoices, "2")

        let posts = try XCTUnwrap(decoded.variables?.postList)
        XCTAssertEqual(posts.map { $0.pid }, ["1002", "1010"])
    }

    func testRawTopicListAndNoticeListTolerantDecoding() throws {
        let emptyVarsTopicJSON = #"{"Variables":[],"Message":{"messageval":"to_login","messagestr":"请先登录"}}"#.data(using: .utf8)!
        let topicList = try JSONDecoder().decode(RawTopicList.self, from: emptyVarsTopicJSON)
        XCTAssertNil(topicList.variables)
        XCTAssertEqual(topicList.message?.messageval, "to_login")

        let sparseNoticeJSON = """
        {
          "Variables": {
            "count": "2",
            "perpage": "20",
            "page": "1",
            "list": {
              "10": {"id": "200", "uid": "1", "type": "post", "new": "0", "authorid": "9", "author": "b", "note": "note2", "dateline": "1700000200"},
              "2": {"id": "100", "uid": "1", "type": "post", "new": "1", "authorid": "8", "author": "a", "note": "note1", "dateline": "1700000100"}
            }
          },
          "Message": []
        }
        """.data(using: .utf8)!
        let noticeList = try JSONDecoder().decode(NoticeList.self, from: sparseNoticeJSON)
        XCTAssertEqual(noticeList.variables?.list.map { $0.id }, ["100", "200"])
    }

    func testDiscuzUploadContextAndAttachmentExtraction() throws {
        let reversedHTML = """
        <form>
          <input type="hidden" value="88990" name="uid" />
          <input type="hidden" value="abcdef0123456789abcdef0123456789" name="hash" />
          <span>单张图片需小于 512 KB</span>
        </form>
        """
        let ctx1 = try XCTUnwrap(DiscuzClient.extractUploadContext(from: reversedHTML))
        XCTAssertEqual(ctx1.uid, "88990")
        XCTAssertEqual(ctx1.hash, "abcdef0123456789abcdef0123456789")
        XCTAssertEqual(ctx1.sizeLimitBytes, 512 * 1024)

        let jsConfigHTML = """
        <script>
        var upload = new SWFUpload({
            post_params: {"uid": "12345", "hash": "deadbeef12345678"},
            file_size_limit: "2048"
        });
        </script>
        """
        let ctx2 = try XCTUnwrap(DiscuzClient.extractUploadContext(from: jsConfigHTML))
        XCTAssertEqual(ctx2.uid, "12345")
        XCTAssertEqual(ctx2.hash, "deadbeef12345678")
        XCTAssertEqual(ctx2.sizeLimitBytes, 2048 * 1024)

        let ids = DiscuzClient.extractAttachedImageIDs(from: "hello [attachimg]111[/attachimg] [attach]222[/attach] [ATTACHIMG]111[/ATTACHIMG]")
        XCTAssertEqual(ids, ["111", "222"])
    }

    func testDiscuzAjaxAndVoteErrorExtraction() {
        let editSuccess = #"<div id="messagetext" class="alert_right"><p>非常感谢，您的帖子已编辑成功</p></div>"#
        XCTAssertNil(DiscuzClient.extractDiscuzAjaxError(from: editSuccess))

        let editError = #"<script>errorhandle_editpost('抱歉，您的帖子编辑时间已过', {});</script>"#
        XCTAssertEqual(DiscuzClient.extractDiscuzAjaxError(from: editError), "抱歉，您的帖子编辑时间已过")

        let voteErrorWithRedirect = #"<div class="alert_error">抱歉，您已经投过票了</div><script>location.href='forum.php?mod=viewthread&tid=1';</script>"#
        XCTAssertNotNil(DiscuzClient.extractVoteAjaxError(from: voteErrorWithRedirect))

        let voteSuccess = #"<div class="alert_right">非常感谢，您的投票已经提交</div><script>location.href='thread-1-1-1.html';</script>"#
        XCTAssertNil(DiscuzClient.extractVoteAjaxError(from: voteSuccess))
    }

    func testParserExtractQuerysTopicAndReplyFloorInfo() throws {
        let queries = Parser.extractQuerys(from: "https://stage1st.com/2b/forum.php?mod=redirect&amp;goto=findpost&amp;ptid=2200001&amp;pid=6600001")
        XCTAssertEqual(queries["mod"], "redirect")
        XCTAssertEqual(queries["goto"], "findpost")
        XCTAssertEqual(queries["ptid"], "2200001")
        XCTAssertEqual(queries["pid"], "6600001")

        let topic1 = try XCTUnwrap(Parser.extractTopic(from: "https://stage1st.com/2b/thread-2200001-3-1.html#pid6600001"))
        XCTAssertEqual(topic1.topicID.intValue, 2200001)
        XCTAssertEqual(topic1.lastViewedPage?.intValue, 3)
        XCTAssertEqual(topic1.locateFloorIDTag, "pid6600001")

        let topic2 = try XCTUnwrap(Parser.extractTopic(from: "https://stage1st.com/2b/read-htm-tid-98765.html"))
        XCTAssertEqual(topic2.topicID.intValue, 98765)
        XCTAssertEqual(topic2.lastViewedPage?.intValue, 1)

        let quoteHTML = """
        <form id="postform">
          <input type="hidden" name="formhash" value="abcd1234" />
          <input type="hidden" name="reppid" value="6600001" />
          <input type="hidden" name="noticetrimstr" value="[quote]a &gt; b[/quote]" />
          <input type="hidden" name="noticeauthormsg" value="hello &amp; world" />
          <input type="checkbox" name="usesig" value="1" checked="checked" />
          <input type="checkbox" name="isanonymous" value="1" />
          <input type="submit" name="replysubmit" value="提交" />
        </form>
        """
        let info = try XCTUnwrap(Parser.replyFloorInfo(from: quoteHTML))
        XCTAssertEqual(info["formhash"], "abcd1234")
        XCTAssertEqual(info["reppid"], "6600001")
        XCTAssertEqual(info["noticetrimstr"], "[quote]a > b[/quote]")
        XCTAssertEqual(info["noticeauthormsg"], "hello & world")
        XCTAssertEqual(info["usesig"], "1")
        XCTAssertNil(info["isanonymous"])
        XCTAssertNil(info["replysubmit"])

        XCTAssertNil(Parser.replyFloorInfo(from: "<div id='messagetext'>抱歉，您尚未登录</div>"))
    }

    func testNetworkPolicyRewritesAndArchiveFTSQuery() {
        let baseMain = AppEnvironment.current.serverAddress.main
        XCTAssertEqual(
            NetworkSessionPolicy.rewriteDeadStaticURL("https://static.stage1st.com/image/smiley/face2017/001.png"),
            baseMain + "/static/image/smiley/face2017/001.png"
        )
        XCTAssertEqual(
            NetworkSessionPolicy.rewriteDeadStaticURL("http://static.saraba1st.com/image/smiley/face2017/001.png"),
            baseMain + "/static/image/smiley/face2017/001.png"
        )

        let normalized = NetworkSessionPolicy.normalizeForumOriginURL("http://bbs.saraba1st.com/2b/forum.php?mod=viewthread&tid=1")
        XCTAssertTrue(normalized.hasPrefix("https://"))
        XCTAssertTrue(normalized.contains("/2b/forum.php?mod=viewthread&tid=1"))

        XCTAssertEqual(S1ArchiveListViewModel.buildFTSQuery(searchText: "", isFavoriteOnly: false), "favorite:F*")
        XCTAssertEqual(S1ArchiveListViewModel.buildFTSQuery(searchText: "  ", isFavoriteOnly: true), "favorite:FY")
        XCTAssertEqual(
            S1ArchiveListViewModel.buildFTSQuery(searchText: "塞尔达:王国-之泪 \"攻略\" *test*", isFavoriteOnly: true),
            "favorite:FY title:塞尔达* title:王国* title:之泪* title:攻略* title:test*"
        )
    }

    func testMergedWithTracedPreservesFavoriteAndConvertsWebPage() {
        let base = S1Topic(topicID: 2200001)
        base.title = "测试帖"
        base.favorite = NSNumber(value: true)
        base.lastViewedPage = NSNumber(value: 2)

        let target = S1Topic(topicID: 2200001)
        target.lastViewedPage = NSNumber(value: 5) // Web page 5 (30 ppp -> ~post 121 -> app page 4 at 40 ppp)
        target.locateFloorIDTag = "pid6600001"

        let merged = S1Topic.mergedWithTraced(target, convertWebPageToAppPage: true, tracedOverride: base)
        XCTAssertEqual(merged.favorite?.boolValue, true)
        XCTAssertEqual(merged.locateFloorIDTag, "pid6600001")
        let expectedAppPage = max(1, ((5 - 1) * 30) / max(1, AppEnvironment.current.settings.postPerPage.value) + 1)
        XCTAssertEqual(merged.lastViewedPage?.intValue, expectedAppPage)
    }
}
