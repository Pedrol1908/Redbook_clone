import XCTest

/// 冒烟测试：在模拟器里真的把 App 跑起来，点进详情、切 Tab，确认不崩。
/// 交付前跑一遍，避免「编译通过但一打开就闪退」。
final class XHSCloneUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-xhsclone-uitest"] + extraArguments
        app.launch()
        return app
    }

    private func openFirstNote(_ app: XCUIApplication) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "App 没起来")
        let card = app.descendants(matching: .any)["note-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "首页没有出卡片")
        card.tap()
        let detail = app.descendants(matching: .any)["note-detail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 30), "详情页没出来")
        XCTAssertEqual(app.state, .runningForeground, "详情页把 App 搞崩了")
    }

    /// 首页 → 第一张卡片 → 详情页
    func testOpenNoteDetail() throws {
        let app = launch()
        openFirstNote(app)

        let comments = app.buttons["评论"].firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 15))
        comments.tap()
        let sheet = app.navigationBars["评论"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["路过的猫"].firstMatch.waitForExistence(timeout: 15))
        sheet.buttons["关闭"].tap()
        let backButton = app.navigationBars["笔记"].buttons.matching(NSPredicate(format: "label != %@", "分享笔记")).firstMatch
        XCTAssertTrue(backButton.waitForExistence(timeout: 15))
        backButton.tap()
        XCTAssertTrue(app.tabBars.buttons["首页"].waitForExistence(timeout: 15))
    }

    /// 视频笔记：详情页里挂播放器，同样不能崩
    func testOpenVideoNoteDetail() throws {
        let app = launch(extraArguments: ["-xhsclone-uitest-video"])
        openFirstNote(app)
    }

    func testBrowseTabsAndSearch() throws {
        let app = launch()
        let tabs = app.tabBars.firstMatch
        let home = tabs.buttons["首页"]
        XCTAssertTrue(home.waitForExistence(timeout: 15))
        XCTAssertFalse(tabs.buttons["购物"].exists)
        XCTAssertFalse(tabs.buttons["发布"].exists)
        XCTAssertFalse(tabs.buttons["消息"].exists)

        let profile = tabs.buttons["我"]
        XCTAssertTrue(profile.exists)
        profile.tap()
        XCTAssertTrue(app.buttons["登录小红书"].firstMatch.waitForExistence(timeout: 15))

        home.tap()
        let search = app.navigationBars["首页"].buttons["搜索"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()

        let searchBar = app.navigationBars["搜索"]
        XCTAssertTrue(searchBar.waitForExistence(timeout: 15))
        searchBar.buttons["关闭"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 15))
    }

    func testOfficialLoginSupportsPageSwitchAndCancel() {
        let app = XCUIApplication()
        app.launch()
        let profile = app.tabBars.buttons["我"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()

        let signIn = app.buttons["登录小红书"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 15))
        signIn.tap()

        let navigation = app.navigationBars["小红书官方登录"]
        XCTAssertTrue(navigation.waitForExistence(timeout: 15))
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.textFields["login-phone-field"].exists)
        XCTAssertFalse(navigation.buttons["完成"].exists)
        let mobile = app.buttons["手机版"].firstMatch
        XCTAssertTrue(mobile.waitForExistence(timeout: 10))
        mobile.tap()
        let desktop = app.buttons["桌面版"].firstMatch
        XCTAssertTrue(desktop.waitForExistence(timeout: 10))
        desktop.tap()
        XCTAssertTrue(mobile.waitForExistence(timeout: 10))
        navigation.buttons["关闭"].tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        XCTAssertFalse(navigation.exists)
    }

    /// 覆盖正式启动时的 WebKit 挂载和账号恢复。
    func testRealLaunchDoesNotCrash() throws {
        let app = XCUIApplication()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "真实启动路径一打开就崩了")
        sleep(20)
        XCTAssertEqual(app.state, .runningForeground, "启动恢复过程中崩了")
    }
}
