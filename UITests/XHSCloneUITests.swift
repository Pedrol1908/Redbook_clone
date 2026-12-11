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

        let backButton = app.navigationBars["笔记"].buttons.firstMatch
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

    func testOfficialVerificationAndScanStayInLoginWindow() {
        let app = launch()
        let profile = app.tabBars.buttons["我"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()

        let signIn = app.buttons["登录小红书"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 15))
        signIn.tap()

        let phone = app.textFields["login-phone-field"]
        XCTAssertTrue(phone.waitForExistence(timeout: 15))
        app.buttons["官方验证登录"].tap()

        XCTAssertTrue(app.staticTexts["官方验证面板"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["手机号登录"].exists)
        XCTAssertTrue(app.buttons["完成"].exists)
        app.buttons["返回手机号表单"].tap()
        XCTAssertTrue(phone.waitForExistence(timeout: 10))

        app.buttons["切换到扫码登录"].tap()
        XCTAssertTrue(app.staticTexts["扫码登录"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["当前为样例模式"].exists)
        XCTAssertFalse(app.buttons["完成"].exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.buttons["返回手机号表单"].tap()
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
    }

    /// 真实启动路径：native 内核 + 钥匙串 + 启动恢复，全部都要跑一遍，不能崩。
    /// 之前的冒烟测试只跑 fixture，覆盖不到这条路。
    func testRealLaunchDoesNotCrash() throws {
        let app = XCUIApplication()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "真实启动路径一打开就崩了")
        // 等启动恢复跑完：native 内核恢复 cookie 与本地账号
        sleep(20)
        XCTAssertEqual(app.state, .runningForeground, "启动恢复过程中崩了")
    }
}
