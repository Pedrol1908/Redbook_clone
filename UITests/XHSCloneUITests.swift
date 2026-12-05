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

    /// 五个 Tab 都切一遍
    func testTabs() throws {
        let app = launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "App 没起来")
        for name in ["搜索", "发布", "消息", "我", "首页"] {
            let tab = app.tabBars.buttons[name]
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "没有 \(name) Tab")
            tab.tap()
            XCTAssertEqual(app.state, .runningForeground, "切到 \(name) 后崩了")
        }
    }
}
