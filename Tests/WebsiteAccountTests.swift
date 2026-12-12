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
    private func loadPage(_ html: String, bridge: XHSWebBridge) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = bridge.dataStore
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 840), configuration: config)
        bridge.attach(view)
        let base = try XCTUnwrap(URL(string: XHSWebBridge.defaultExploreURL))
        view.loadHTMLString("<!doctype html><meta charset='utf-8'><body>\(html)</body>", baseURL: base)
        let ready = await bridge.waitUntilReady(timeout: 12)
        XCTAssertTrue(ready, bridge.kernelText)
        return view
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
