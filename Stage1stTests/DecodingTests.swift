//
//  DecodingTests.swift
//  Stage1stTests
//
//  Created by Zheng Li on 2019/3/4.
//  Copyright © 2019 Renaissance. All rights reserved.
//

import Foundation
import UIKit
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
        XCTAssertEqual(decoded.message?.key, "thread_nonexistence")
        XCTAssertFalse((decoded.message?.description ?? "").isEmpty)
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
        XCTAssertEqual(topicList.message?.key, "to_login")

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
        XCTAssertEqual(noticeList.list.map { $0.note }, ["note2", "note1"])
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

    func testSearchDesktopTouchRedirectAndChineseQueries() throws {
        // 1) Raw unencoded Chinese characters & spaces in Discuz search/highlight URLs
        let chineseQueries = Parser.extractQuerys(from: "forum.php?mod=viewthread&amp;tid=2250001&amp;highlight=塞尔达 王国之泪")
        XCTAssertEqual(chineseQueries["tid"], "2250001")
        XCTAssertEqual(chineseQueries["highlight"], "塞尔达 王国之泪")

        let chineseNextQueries = Parser.extractQuerys(from: "search.php?mod=forum&amp;searchid=98765&amp;orderby=lastpost&amp;ascdesc=desc&amp;searchsubmit=yes&amp;kw=塞尔达&amp;page=2")
        XCTAssertEqual(chineseNextQueries["searchid"], "98765")
        XCTAssertEqual(chineseNextQueries["page"], "2")

        // 2) Desktop Discuz search HTML
        let desktopHTML = """
        <html><body>
          <div class="slst mtw" id="threadlist">
            <ul>
              <li class="pbw" id="2250001">
                <h3 class="xs3"><a href="thread-2250001-1-1.html" target="_blank">讨论<strong class="xi1">塞尔达</strong>新作</a></h3>
                <p class="xg1">42 个回复 - 1024 次查看</p>
                <p><span>2026-12-18 12:00</span> - <span><a href="space-uid-10086.html">测试用户</a></span> - <span><a href="forum-4-1.html">游戏论坛</a></span></p>
              </li>
            </ul>
          </div>
          <div class="pg"><a href="search.php?mod=forum&amp;searchid=54321&amp;kw=塞尔达&amp;page=2" class="nxt">下一页</a></div>
        </body></html>
        """
        let desktopResp = WebKitHTTPResponse(
            url: URL(string: "https://stage1st.com/2b/search.php?mod=forum&searchid=54321"),
            statusCode: 200,
            contentType: "text/html",
            tengineError: "",
            bodyText: desktopHTML,
            binaryData: nil
        )
        let desktopParsed = try DiscuzClient.parseSearchResponse(desktopResp, page: 1).get()
        XCTAssertEqual(desktopParsed.0.count, 1)
        XCTAssertEqual(desktopParsed.0[0].topicID.intValue, 2250001)
        XCTAssertEqual(desktopParsed.0[0].title, "讨论塞尔达新作")
        XCTAssertEqual(desktopParsed.0[0].fID?.intValue, 4)
        XCTAssertEqual(desktopParsed.0[0].replyCount?.intValue, 42)
        XCTAssertEqual(desktopParsed.1, "54321")

        // 3) Mobile Touch Discuz search HTML (served when iPhone WKWebView hits search.php without mobile=no)
        let touchHTML = """
        <html><body>
          <div class="threadlist">
            <h2 class="thread_tit">结果: 找到 “塞尔达” 相关内容 2 个</h2>
            <ul>
              <li><a href="forum.php?mod=viewthread&amp;tid=2250002&amp;highlight=塞尔达" target="_blank">手机模板<strong class="xi1">塞尔达</strong>帖子A</a></li>
              <li><a href="forum.php?mod=viewthread&amp;tid=2250003&amp;highlight=塞尔达" target="_blank">手机模板帖子B</a></li>
            </ul>
          </div>
          <div class="page"><a href="search.php?mod=forum&amp;searchid=77777&amp;page=2&amp;kw=塞尔达" class="nxt">下一页</a></div>
        </body></html>
        """
        let touchResp = WebKitHTTPResponse(
            url: URL(string: "https://stage1st.com/2b/search.php?mod=forum&searchid=77777"),
            statusCode: 200,
            contentType: "text/html",
            tengineError: "",
            bodyText: touchHTML,
            binaryData: nil
        )
        let touchParsed = try DiscuzClient.parseSearchResponse(touchResp, page: 1).get()
        XCTAssertEqual(touchParsed.0.map { $0.topicID.intValue }, [2250002, 2250003])
        XCTAssertEqual(touchParsed.0[0].title, "手机模板塞尔达帖子A")
        XCTAssertEqual(touchParsed.1, "77777")

        // 4) Mobile Touch error box (<div class="jump_c">) must surface failure, not silent 0 results
        let touchErrHTML = #"<html><body><div class="jump_c"><p>抱歉，您在 15 秒内只能进行一次搜索</p></div></body></html>"#
        let touchErrResp = WebKitHTTPResponse(url: nil, statusCode: 200, contentType: "text/html", tengineError: "", bodyText: touchErrHTML, binaryData: nil)
        switch DiscuzClient.parseSearchResponse(touchErrResp, page: 1) {
        case .success:
            XCTFail("Expected Touch rate-limit error to fail instead of returning empty results")
        case let .failure(err):
            XCTAssertTrue(err.localizedDescription.contains("15 秒"))
        }

        // 5) Genuine zero results must succeed with empty array
        let zeroHTML = #"<html><body><div id="threadlist"><p class="emp xs2 xg2">对不起，没有找到匹配结果。</p></div></body></html>"#
        let zeroResp = WebKitHTTPResponse(url: nil, statusCode: 200, contentType: "text/html", tengineError: "", bodyText: zeroHTML, binaryData: nil)
        let zeroParsed = try DiscuzClient.parseSearchResponse(zeroResp, page: 1).get()
        XCTAssertTrue(zeroParsed.0.isEmpty)
        XCTAssertNil(zeroParsed.1)

        // 6) HTML meta-refresh / JS redirect searchid & formhash extraction
        XCTAssertEqual(
            DiscuzClient.extractRedirectSearchID(from: #"<meta http-equiv="refresh" content="0;url=search.php?mod=forum&amp;searchid=66889&amp;kw=测试">"#),
            "66889"
        )
        XCTAssertEqual(
            DiscuzClient.extractRedirectSearchID(from: #"<script>window.location.href='search.php?mod=forum&searchid=11223&orderby=lastpost';</script>"#),
            "11223"
        )
        XCTAssertEqual(
            DiscuzClient.extractFormhash(from: #"<input type="hidden" name="formhash" value="dead1234" />"#),
            "dead1234"
        )
    }

    func testNewTopicContextExtraction() throws {
        // 1) Forum with required thread types + upload context
        let forumHTML = """
        <html><body>
          <form id="postform" method="post" action="forum.php?mod=post&action=newthread&fid=157">
            <input type="hidden" name="formhash" value="aa11bb22" />
            <input type="hidden" name="uid" value="55667" />
            <input type="hidden" name="hash" value="0123456789abcdef0123456789abcdef" />
            <select name="typeid" id="typeid">
              <option value="0">选择主题分类</option>
              <option value="12">欢乐</option>
              <option value="15">讨论</option>
              <option value="19">求助</option>
            </select>
            <input type="text" name="subject" />
            <textarea name="message"></textarea>
            <script>if (theform.typeid.value == 0) { showDialog('请选择主题对应的分类'); }</script>
            <span>单张图片需小于 2 MB</span>
          </form>
        </body></html>
        """
        let ctx = try DiscuzClient.extractNewTopicContext(from: forumHTML, forumID: 157).get()
        XCTAssertEqual(ctx.forumID, 157)
        XCTAssertEqual(ctx.formhash, "aa11bb22")
        XCTAssertTrue(ctx.requiresTypeID)
        XCTAssertEqual(ctx.threadTypes, [
            ForumThreadType(id: 12, name: "欢乐"),
            ForumThreadType(id: 15, name: "讨论"),
            ForumThreadType(id: 19, name: "求助"),
        ])
        XCTAssertEqual(ctx.uploadContext?.uid, "55667")
        XCTAssertEqual(ctx.uploadContext?.sizeLimitBytes, 2 * 1024 * 1024)

        // 2) Forum without thread types
        let simpleHTML = """
        <html><body>
          <form id="postform">
            <input type="hidden" name="formhash" value="cc33dd44" />
            <input type="text" name="subject" />
            <textarea name="message"></textarea>
          </form>
        </body></html>
        """
        let simpleCtx = try DiscuzClient.extractNewTopicContext(from: simpleHTML, forumID: 4).get()
        XCTAssertEqual(simpleCtx.formhash, "cc33dd44")
        XCTAssertTrue(simpleCtx.threadTypes.isEmpty)
        XCTAssertFalse(simpleCtx.requiresTypeID)

        // 3) No post permission / not logged in
        let deniedHTML = #"<html><body><div id="messagetext" class="alert_error"><p>抱歉，您尚未登录，没有权限在该版块发帖</p></div></body></html>"#
        switch DiscuzClient.extractNewTopicContext(from: deniedHTML, forumID: 157) {
        case .success:
            XCTFail("Expected permission error")
        case let .failure(err):
            XCTAssertTrue(err.localizedDescription.contains("没有权限"))
        }

        // 4) Smoke-test TopicComposeViewController view & Auto Layout hierarchy on Simulator
        let composeVC = TopicComposeViewController(initialForumID: 157)
        composeVC.loadViewIfNeeded()
        XCTAssertTrue(composeVC.title?.contains("发帖") == true)
    }

    func testQuoteFloorBinarySearchAndRedirectResolution() async throws {
        // Simulate a 40-page thread (30 posts/page = 1200 posts, PIDs spaced by 10 starting at 10000).
        // Delete PID 14550 (page 16) to verify deleted-floor early exit.
        let totalPages = 40
        let ppp = 30
        let deletedPID = 14550
        var fetchedPages: [Int] = []

        func makePage(_ page: Int) -> (floors: [Floor], totalReplies: Int?) {
            fetchedPages.append(page)
            guard page >= 1 && page <= totalPages else { return ([], 1200) }
            let startIdx = (page - 1) * ppp
            var floors = [Floor]()
            for i in 0..<ppp {
                let pid = 10000 + (startIdx + i) * 10
                if pid == deletedPID { continue }
                floors.append(Floor(id: pid, author: User(id: 1, name: "u")))
            }
            return (floors, 1200)
        }

        // Case 1: Stale replyCount (highPage=1) dynamically expands via totalReplies and finds floor on page 28
        fetchedPages.removeAll()
        let targetPID = 10000 + (27 * ppp + 12) * 10 // page 28
        let found1 = await QuoteFloorViewModel.binarySearchFloor(
            targetFloorID: targetPID,
            lowPage: 1,
            highPage: 1,
            postPerPage: ppp,
            maxSteps: 10,
            fetchPage: { page in makePage(page) }
        )
        XCTAssertEqual(found1?.id, targetPID)
        XCTAssertLessThanOrEqual(fetchedPages.count, 8)

        // Case 2: Deleted floor strictly inside page 16's PID span returns nil promptly without scanning all pages
        fetchedPages.removeAll()
        let foundDeleted = await QuoteFloorViewModel.binarySearchFloor(
            targetFloorID: deletedPID,
            lowPage: 1,
            highPage: totalPages,
            postPerPage: ppp,
            maxSteps: 10,
            fetchPage: { page in makePage(page) }
        )
        XCTAssertNil(foundDeleted)
        XCTAssertLessThanOrEqual(fetchedPages.count, 6)

        // Case 3: Relative redirect.php quote link resolves to forum URL cleanly
        let relativeRedirect = URL(string: "file:///var/mobile/App/WebTemplate.bundle/html/redirect.php?goto=findpost&amp;ptid=2200001&amp;pid=6600001")!
        let resolved = try XCTUnwrap(AppEnvironment.current.serverAddress.resolveForumURL(from: relativeRedirect))
        let q = Parser.extractQuerys(from: resolved.absoluteString)
        XCTAssertEqual(q["goto"], "findpost")
        XCTAssertEqual(q["ptid"], "2200001")
        XCTAssertEqual(q["pid"], "6600001")
    }

    func testContentToolbarDisplaysThreeAndFourDigitPageNumbersWithoutClipping() {
        for width in [CGFloat(375.0), CGFloat(390.0)] {
            let topic = S1Topic(topicID: 2299999)
            topic.title = "长楼页码布局测试"
            topic.replyCount = NSNumber(value: 15000)
            topic.lastViewedPage = NSNumber(value: 123)

            let vc = ContentViewController(topic: topic)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 812))
            window.rootViewController = vc
            window.makeKeyAndVisible()

            vc.view.frame = window.bounds
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()
            vc.toolBar.layoutIfNeeded()

            // Toolbar items must all be distinct instances (no duplicated flexibleSpace)
            let items = vc.toolBar.items ?? []
            let uniqueItemIDs = Set(items.map(ObjectIdentifier.init))
            XCTAssertEqual(uniqueItemIDs.count, items.count, "Toolbar contains duplicate UIBarButtonItem instances")

            for (page, total) in [(123, 456), (1234, 5678)] {
                vc.viewModel.totalPages.value = total
                vc.viewModel.currentPage.value = page
                vc.view.layoutIfNeeded()
                vc.toolBar.layoutIfNeeded()

                let expectedTitle = "\(page) / \(total)"
                XCTAssertEqual(vc.pageButton.title(for: .normal), expectedTitle)

                let font = vc.pageButton.titleLabel?.font ?? UIFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .medium)
                let textWidth = ceil((expectedTitle as NSString).size(withAttributes: [.font: font]).width)
                let pageFrameInToolbar = vc.pageButton.convert(vc.pageButton.bounds, to: vc.toolBar)
                let forwardFrameInToolbar = vc.forwardButton.convert(vc.forwardButton.bounds, to: vc.toolBar)
                let favoriteFrameInToolbar = vc.favoriteButton.convert(vc.favoriteButton.bounds, to: vc.toolBar)

                XCTAssertGreaterThanOrEqual(
                    pageFrameInToolbar.width,
                    textWidth,
                    "Page button width \(pageFrameInToolbar.width) too narrow for '\(expectedTitle)' (needs \(textWidth)) at viewport width \(width)"
                )
                XCTAssertFalse(pageFrameInToolbar.intersects(forwardFrameInToolbar), "Page button overlaps forward button at width \(width)")
                XCTAssertFalse(pageFrameInToolbar.intersects(favoriteFrameInToolbar), "Page button overlaps favorite button at width \(width)")
                XCTAssertGreaterThanOrEqual(pageFrameInToolbar.minX, 0)
                XCTAssertLessThanOrEqual(pageFrameInToolbar.maxX, vc.toolBar.bounds.width)
            }

            vc.viewModel.cancelRequest()
            window.rootViewController = nil
            window.isHidden = true
        }
    }
}
