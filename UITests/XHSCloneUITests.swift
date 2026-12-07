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
    }

    /// 视频笔记：详情页里挂播放器，同样不能崩
    func testOpenVideoNoteDetail() throws {
        let app = launch(extraArguments: ["-xhsclone-uitest-video"])
        openFirstNote(app)
    }

    /// 两个入口都切一遍（Dock 是自绘的，按钮带 accessibilityLabel）
    func testTabs() throws {
        let app = launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "App 没起来")
        for name in ["我", "首页"] {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15), "没有 \(name) 入口")
            button.tap()
            XCTAssertEqual(app.state, .runningForeground, "切到 \(name) 后崩了")
        }
        let search = app.buttons["搜索"].firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap()
            XCTAssertEqual(app.state, .runningForeground, "打开搜索后崩了")
        }
    }

    /// 真实启动路径：隐藏 WebView + 钥匙串 + 磁盘缓存 + 启动恢复，全部都要跑一遍，不能崩。
    /// 之前的冒烟测试只跑 fixture，覆盖不到这条路。
    func testRealLaunchDoesNotCrash() throws {
        let app = XCUIApplication()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "真实启动路径一打开就崩了")
        // 等启动恢复跑完：挂载 WebView、恢复 cookie、读登录态
        sleep(20)
        XCTAssertEqual(app.state, .runningForeground, "启动恢复过程中崩了")
    }
}
