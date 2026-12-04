import Foundation
import Observation

/// 登录页状态。
/// 原生直连接口需要站点签名（裸 fetch 会被网关拒绝：HTTP 500 create invoker failed），
/// 所以手机号 / 扫码登录都改走官方网页；这里只保留输入状态与提示文案。
@Observable
final class LoginViewModel {
    var phone = ""
    var code = ""
    var zone = "86"
    var countdown = 0
    var isSending = false
    var isLoggingIn = false
    var errorText: String?
    var successText: String?
    /// 最近一次接口原始返回，界面上直接显示，方便定位问题
    var lastRaw = ""
    var agreed = false

    var qrContent: String?
    var qrId: String?
    var qrStatusText = ""
    var isPollingQr = false

    var canSendCode: Bool { phone.count >= 11 && countdown == 0 && !isSending }
    var canLogin: Bool { phone.count >= 11 && code.count >= 4 && !isLoggingIn }

    static let nativeBlocked = "小红书登录接口需要站点签名，原生直连会被网关拒绝（HTTP 500）。请点「打开官方登录页」，在官方网页里完成手机号或微信登录。"

    func sendCode(bridge _: XHSWebBridge) async {
        errorText = Self.nativeBlocked
    }

    func login(bridge _: XHSWebBridge) async -> Bool {
        errorText = Self.nativeBlocked
        return false
    }

    func createQr(bridge _: XHSWebBridge) async {
        qrStatusText = "扫码接口同样需要站点签名，请改用官方网页登录"
    }

    func pollQr(bridge _: XHSWebBridge) async -> Bool {
        false
    }

    // MARK: - 解析

    struct Parsed {
        let status: Int
        let text: String
    }

    static func parse(_ raw: String) -> Parsed? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return Parsed(status: obj["status"] as? Int ?? -1, text: obj["text"] as? String ?? "")
    }

    static func businessCode(_ text: String) -> Int? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["code"] as? Int
    }
}
