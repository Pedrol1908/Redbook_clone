import Foundation

/// 启动看门狗：判断上一次启动是不是「没走完就没了」。
///
/// 启动时先把 inProgress 置 true，等启动流程（挂载 WebView、恢复 cookie、读登录态）
/// 真正跑完再置 false。如果下次启动发现它还是 true，说明上次在这段流程里崩了，
/// 这一次就进「安全模式」：先不挂隐藏 WebView，让界面能起来，
/// 再由用户决定要不要重试网页内核。
enum LaunchGuard {
    private static let key = "xhs.launch.inProgress"

    static var didLastLaunchFail: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func begin() {
        UserDefaults.standard.set(true, forKey: key)
    }

    static func finish() {
        UserDefaults.standard.set(false, forKey: key)
    }
}
