import UIKit
import WebKit
import XCTest
@testable import XHSClone

final class WebsiteAccountTests: XCTestCase {
    func testNavigationRejectsLookalikeHostsAndUntrustedSchemes() {
        XCTAssertTrue(XHSWebBridge.isOfficialPage(URL(string: XHSWebBridge.defaultExploreURL)))
        for value in ["https://www.xiaohongshu.com.example.org", "https://otherxiaohongshu.com",
                      "https://www.xiaohongshu.com@other.example", "http://www.xiaohongshu.com", "file:///tmp/example"] {
            XCTAssertFalse(XHSWebBridge.isOfficialPage(URL(string: value)))
        }
    }

    func testLocalSignatureRegression() {
        XCTAssertTrue(XhsSigner.selfTest().hasPrefix("PASS"))
    }

    func testCardUsesWrapperIDAndKeepsWebsiteOrder() {
        let raw = """
        [{"id":"b","note_card":{"display_title":"第二篇"}},{"id":"a","noteCard":{"displayTitle":"第一篇"}}]
        """
        let notes = WebViewClient.notes(fromCards: raw)
        XCTAssertEqual(notes.map(\.id), ["b", "a"])
        XCTAssertEqual(notes.map(\.title), ["第二篇", "第一篇"])
    }

    @MainActor
    func testWebsiteProfilesShareOnlyTheirOwnStoreAndVerifyAfterRelaunch() throws {
        let suite = "web-profile-test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let environment = AppEnvironment(settings: settings, defaults: defaults)
        XCTAssertEqual(environment.kernel.kind, .web)
        XCTAssertNil(environment.currentAccountId)
        let first = WKWebsiteDataStore(forIdentifier: UUID())
        let second = WKWebsiteDataStore(forIdentifier: UUID())
        let viewer = XHSAccount(userId: "first", nickname: "一", isLoggedIn: true)
        environment.selectedTab = .profile
        XCTAssertFalse(environment.completeWebsiteLogin(XHSAccount(userId: "guest"), store: first))
        XCTAssertFalse(environment.completeWebsiteLogin(viewer, store: .nonPersistent()))
        XCTAssertTrue(environment.completeWebsiteLogin(viewer, store: first))
        XCTAssertEqual(environment.selectedTab, .feed)
        XCTAssertTrue(environment.feedBridge.dataStore === first)
        XCTAssertTrue(environment.webBridge.dataStore === first)
        environment.searchHistory.add("第一位用户的搜索")
        let note = try XCTUnwrap(WebViewClient.notes(fromCards: #"[{"id":"history-note"}]"#).first)
        environment.interactions.record(note, kind: .history)
        let oldFeed = environment.feedBridge
        XCTAssertTrue(environment.completeWebsiteLogin(XHSAccount(userId: "second", isLoggedIn: true), store: second))
        oldFeed.accountChanged?(viewer)
        XCTAssertEqual(environment.account?.userId, "second")
        XCTAssertEqual(environment.feedBridge.expectedUserID, "second")
        XCTAssertTrue(environment.webBridge.dataStore === second)
        XCTAssertTrue(environment.searchHistory.history().isEmpty)
        XCTAssertTrue(environment.interactions.list(.history).isEmpty)
        let restored = AppEnvironment(settings: settings, defaults: defaults)
        XCTAssertEqual(restored.currentAccountId, "second")
        XCTAssertNil(restored.account)
        restored.switchAccount(to: "first")
        XCTAssertNil(restored.account)
        XCTAssertTrue(restored.interactions.list(.history).isEmpty)
        XCTAssertEqual(restored.feedBridge.dataStore.identifier, first.identifier)
        XCTAssertEqual(restored.webBridge.dataStore.identifier, first.identifier)
        restored.feedBridge.accountChanged?(viewer)
        XCTAssertEqual(restored.account?.userId, "first")
        XCTAssertEqual(restored.searchHistory.history(), ["第一位用户的搜索"])
        XCTAssertEqual(restored.interactions.list(.history).map(\.id), ["history-note"])
        restored.removeAccount("second")
        restored.logout()
        XCTAssertTrue(restored.savedAccounts.isEmpty)
        XCTAssertNil(restored.currentAccountId)
        XCTAssertNil(restored.feedBridge.dataStore.identifier)
    }

    @MainActor
    private func loadPage(_ html: String, bridge: XHSWebBridge, path: String = "/explore") async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = bridge.dataStore
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 840), configuration: config)
        bridge.attach(view)
        let base = try XCTUnwrap(URL(string: "https://www.xiaohongshu.com" + path))
        view.loadHTMLString("<!doctype html><meta charset='utf-8'><body>\(html)</body>", baseURL: base)
        let ready = await bridge.waitUntilReady(timeout: 12)
        XCTAssertTrue(ready, bridge.kernelText)
        return view
    }

    @MainActor
    func testProfileUsesTargetStatisticsAndWaitsForNewCollection() async throws {
        let bridge = XHSWebBridge(dataStore: .nonPersistent())
        let view = try await loadPage("""
        <script>
          window.__INITIAL_STATE__={user:{
            userInfo:{userId:'viewer',nickname:'我',redId:'private'},
            userPageData:{basicInfo:{userId:'author',nickname:'作者'},interactions:[
              {type:'fans',count:'1.2万'}, {type:'follows',count:36}
            ]}
          }};
        </script>
        <button role="tab" onclick="document.querySelector('section').dataset.noteId='saved'">收藏</button>
        <section class="note-item" data-note-id="published"><a class="title">主页笔记</a></section>
        """, bridge: bridge, path: "/user/profile/author")
        defer { bridge.detach(view) }
        let profile = await bridge.currentProfile(userID: "author")
        XCTAssertEqual(profile?.nickname, "作者")
        XCTAssertEqual(profile?.fans, 12_000)
        XCTAssertEqual(profile?.follows, 36)
        XCTAssertEqual(profile?.redId, "")
        let other = await bridge.currentProfile(userID: "viewer")
        XCTAssertNil(other)
        let missing = await bridge.openProfileSection(.liked, userID: "author")
        XCTAssertFalse(missing)
        let changed = await bridge.openProfileSection(.collect, userID: "author")
        XCTAssertTrue(changed)
        let raw = await bridge.readDOMCards(timeoutMs: 100)
        XCTAssertEqual(WebViewClient.notes(fromCards: raw).map(\.id), ["saved"])
    }

    @MainActor
    func testCommentPageUsesOnlyRequestedNoteAndPreservesReplies() async throws {
        let bridge = XHSWebBridge(dataStore: .nonPersistent())
        let view = try await loadPage("""
        <script>
        window.__INITIAL_STATE__={note:{noteDetailMap:{
          old:{comments:{list:[{id:'other',content:'另一篇的评论'}]}},
          current:{comments:{list:[{id:'one',content:'正文',like_count:'21',user_info:{nickname:'作者'},
             sub_comments:[{id:'two',content:'回复'}]}],cursor:'next',hasMore:false}}
        }}};
        </script>
        """, bridge: bridge, path: "/explore/current")
        defer { bridge.detach(view) }
        let raw = await bridge.readCommentsWithReplies(noteId: "current", cursor: nil, timeoutMs: 100)
        let result = try WebViewClient.commentPage(raw, previous: nil)
        XCTAssertEqual(result.comments.map(\.id), ["one"])
        XCTAssertEqual(result.comments.first?.replies.map(\.id), ["two"])
        XCTAssertEqual(result.comments.first?.likeCount, 21)
        XCTAssertEqual(result.comments.first?.author.name, "作者")
        XCTAssertFalse(result.hasMore)
        let stale = await bridge.readCommentsWithReplies(noteId: "old", cursor: nil, timeoutMs: 100)
        XCTAssertThrowsError(try WebViewClient.commentPage(stale, previous: nil))
    }

    @MainActor
    func testCommentPagingStopsOnRepeatAndRefreshReplacesOldRows() throws {
        let model = CommentsViewModel()
        let first = try WebViewClient.commentPage(#"{"list":[{"id":"a"},{"id":"a"}],"cursor":"1","hasMore":true}"#, previous: nil)
        let next = try WebViewClient.commentPage(#"{"list":[{"id":"a"},{"id":"b"}],"cursor":"2","hasMore":true}"#, previous: "1")
        model.merge(first, reset: true)
        model.merge(next, reset: false)
        XCTAssertEqual(model.comments.map(\.id), ["a","b"])
        model.merge(next, reset: false)
        XCTAssertFalse(model.hasMore)
        model.merge(first, reset: true)
        XCTAssertEqual(model.comments.map(\.id), ["a"])
        XCTAssertTrue(model.hasMore)
    }

    func testCountUnitsAreNotPartOfTheDecimalNumber() {
        XCTAssertEqual(CountParser.parse("1.2万"), 12_000)
        XCTAssertEqual(CountParser.parse("1.5万"), 15_000)
        XCTAssertEqual(CountParser.parse("3.6千"), 3_600)
        XCTAssertEqual(CountParser.parse("2.5亿"), 250_000_000)
        XCTAssertEqual(CountParser.parse("１．２萬"), 12_000)
        XCTAssertEqual(CountParser.parse("1,234"), 1_234)
        XCTAssertEqual(CountParser.parse("0"), 0)
        XCTAssertEqual(CountParser.parse("赞"), 0)
    }

    func testUnchangedOrMissingReactionIsNotSuccess() throws {
        XCTAssertThrowsError(try WebViewClient.parseInteraction("{}"))
        XCTAssertThrowsError(try WebViewClient.parseInteraction(#"{"ok":true,"changed":false,"state":{"liked":true,"collected":false}}"#))
        let state = try WebViewClient.parseInteraction(#"{"ok":true,"changed":true,"state":{"liked":true,"collected":false,"likedCount":"1.5万","collectedCount":14}}"#)
        XCTAssertTrue(state.isLiked)
        XCTAssertEqual(state.likeCount, 15_000)
        XCTAssertEqual(state.collectCount, 14)
    }

    @MainActor
    func testSearchForwardsFiltersAndPagesWithoutDuplicates() async throws {
        let model = SearchViewModel()
        let provider = TestSearchProvider()
        let environment = AppEnvironment.preview()
        model.keyword = "C++ & 猫"
        model.media = .video
        model.sort = .latest
        await model.submit(repository: environment.repository, telemetry: environment.telemetry, client: provider)
        await model.loadMore(client: provider)
        XCTAssertEqual(provider.pages, [1,2])
        XCTAssertEqual(model.notes.map(\.id), ["v1","v2"])
        XCTAssertEqual(provider.sort, "time_descending")
        XCTAssertTrue(provider.video)
        XCTAssertFalse(model.hasNext)
        let url = environment.webBridge.searchURL(keyword: model.keyword, sort: provider.sort, onlyVideo: provider.video)
        let parts = try XCTUnwrap(URLComponents(string: url)?.queryItems)
        XCTAssertEqual(parts.first { $0.name == "keyword" }?.value, "C++ & 猫")
        XCTAssertEqual(parts.first { $0.name == "sort" }?.value, "time_descending")
        XCTAssertEqual(parts.first { $0.name == "type" }?.value, "51")
        model.editing("")
        XCTAssertTrue(model.notes.isEmpty)
    }

    @MainActor
    func testRenderedFeedMustBelongToSelectedViewer() async throws {
        let bridge = XHSWebBridge(dataStore: .nonPersistent(), expectedUserID: "reader")
        let view = try await loadPage("""
        <aside><a href="/user/profile/reader">我</a></aside>
        <section class="note-item"><a class="title" href="/explore/n1">第一篇</a></section>
        <section class="note-item" data-note-id="n2"><span class="title">第二篇</span></section>
        """, bridge: bridge)
        defer { bridge.detach(view) }
        let client = WebViewClient(bridge: bridge)
        let page = try await client.currentRecommendations(page: 1)
        XCTAssertEqual(page.notes.map(\.id), ["n1", "n2"])
        XCTAssertEqual(page.notes.first?.isFromPublicFeed, false)
        XCTAssertTrue(page.hasMore)
        try await view.evaluateJavaScript("document.querySelector('aside a').href = '/user/profile/other'")
        do {
            _ = try await client.currentRecommendations(page: 1)
            XCTFail("不能在原账号下展示其他账号的推荐")
        } catch APIError.accountSessionUnavailable {}
    }

    @MainActor
    func testWebsitePagingKeepsOrderWhenTheSiteReusesCards() async throws {
        let bridge = XHSWebBridge(dataStore: .nonPersistent(), expectedUserID: "reader")
        let view = try await loadPage("""
        <script>window.__INITIAL_STATE__ = {user:{loggedIn:true,userInfo:{userId:'reader'}}};</script>
        <div id="list" style="overflow-y:auto;height:180px">
          <section class="note-item" data-note-id="before"><span class="title">第一批</span></section>
          <div style="height:1200px"></div>
        </div>
        <script>
        document.querySelector('#list').addEventListener('scroll', () => {
          document.querySelector('section').dataset.noteId = 'after';
          document.querySelector('.title').innerText = '第二批';
        });
        </script>
        """, bridge: bridge)
        // WebKit 在离屏时可以暂停分发滚动事件，使用和正式页面一样的可见视口。
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        scene?.keyWindow?.addSubview(view)
        defer {
            view.removeFromSuperview()
            bridge.detach(view)
        }
        let client = WebViewClient(bridge: bridge)
        let page = try await client.currentRecommendations(page: 2)
        XCTAssertEqual(page.notes.map(\.id), ["before", "after"])
    }

    @MainActor
    func testGuestIdentityCannotUnlockAccountFeedOrSubmitAForm() async throws {
        let bridge = XHSWebBridge(dataStore: .nonPersistent())
        let view = try await loadPage("""
        <script>window.__INITIAL_STATE__ = {user:{userInfo:{userId:'anon',nickname:'访客',guest:true}}};</script>
        <form><button type="submit" class="login-btn">登录</button></form>
        <section class="note-item" data-note-id="public1"><span class="title">公开</span></section>
        """, bridge: bridge)
        defer { bridge.detach(view) }
        let viewer = await bridge.accountOnPage()
        XCTAssertNil(viewer)
        let opened = await bridge.openLoginModal()
        XCTAssertFalse(opened)
        let page = try await WebViewClient(bridge: bridge).currentRecommendations(page: 1)
        XCTAssertEqual(page.notes.first?.isFromPublicFeed, true)
        XCTAssertFalse(page.hasMore)
        try await view.evaluateJavaScript("window.__INITIAL_STATE__.user = {loggedIn:true, userInfo:{value:{userId:'reader'}}}")
        let verified = await bridge.accountOnPage()
        XCTAssertEqual(verified?.userId, "reader")
    }
}

private final class TestSearchProvider: SearchProviding {
    var pages: [Int] = []
    var sort = ""
    var video = false
    func searchPage(keyword: String, sort: String, onlyVideo: Bool, page: Int) async throws -> NotePage {
        pages.append(page)
        self.sort = sort
        video = onlyVideo
        let raw = page == 1 ? #"[{"id":"v1","type":"video"},{"id":"image"}]"# : #"[{"id":"v1","type":"video"},{"id":"v2","type":"video"}]"#
        return NotePage(notes: WebViewClient.notes(fromCards: raw), page: page, hasMore: page == 1)
    }

    func searchUsers(keyword: String) async throws -> [UserCard] { [] }
    func searchTopics(keyword: String) async throws -> [TopicItem] { [] }
}
