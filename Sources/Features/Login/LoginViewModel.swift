import Foundation
import Observation

/// 登录流程状态：手机号验证码登录 + 小红书 App 扫码登录。
/// 所有请求都在 WKWebView 的页面上下文里发（借站点的 cookie 与签名），本层只负责参数与结果解析。
@Observable
final class LoginViewModel {
    var phone = ""
    var code = ""
    var zone = "86"
    var countdown = 0
    var isSending = false
    var isLoggingIn = false
    var errorText: String?
    var agreed = false

    var qrContent: String?
    var qrId: String?
    var qrStatusText = ""
    var isPollingQr = false

    private var countdownTask: Task<Void, Never>?

    var canSendCode: Bool { phone.count >= 11 && countdown == 0 && !isSending }
    var canLogin: Bool { phone.count >= 11 && code.count >= 4 && !isLoggingIn }

    // MARK: - 手机号验证码

    func sendCode(bridge: XHSWebBridge) async {
        guard canSendCode else { return }
        isSending = true
        errorText = nil
        let raw = await bridge.sendLoginCode(phone: phone, zone: zone)
        isSending = false
        let parsed = Self.parse(raw)
        if let parsed, parsed.status == 200, Self.businessCode(parsed.text) == 0 {
            startCountdown()
            errorText = nil
        } else {
            errorText = "发送失败：" + (parsed?.text.prefix(240) ?? raw.prefix(240))
        }
    }

    func login(bridge: XHSWebBridge) async -> Bool {
        guard canLogin else { return false }
        isLoggingIn = true
        errorText = nil
        let raw = await bridge.loginWithCode(phone: phone, code: code, zone: zone)
        isLoggingIn = false
        let parsed = Self.parse(raw)
        if let parsed, parsed.status == 200, Self.businessCode(parsed.text) == 0 {
            errorText = nil
            return true
        }
        errorText = "登录失败：" + (parsed?.text.prefix(240) ?? raw.prefix(240))
        return false
    }

    private func startCountdown() {
        countdownTask?.cancel()
        countdown = 60
        countdownTask = Task { @MainActor in
            while countdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                countdown -= 1
            }
        }
    }

    // MARK: - 扫码登录

    func createQr(bridge: XHSWebBridge) async {
        qrStatusText = "正在获取二维码…"
        let raw = await bridge.createLoginQrCode()
        let parsed = Self.parse(raw)
        guard let parsed else {
            qrStatusText = "获取失败：" + raw.prefix(200)
            return
        }
        guard let data = parsed.text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            qrStatusText = "解析失败：" + parsed.text.prefix(200)
            return
        }
        let payload = (obj["data"] as? [String: Any]) ?? obj
        qrContent = (payload["url"] as? String) ?? (payload["qrcode"] as? String) ?? (payload["content"] as? String)
        qrId = (payload["qr_id"] as? String) ?? (payload["qrId"] as? String) ?? (payload["id"] as? String)
        if qrContent == nil {
            qrStatusText = "未识别二维码字段：" + parsed.text.prefix(240)
        } else {
            qrStatusText = "用小红书 App 扫码登录"
        }
    }

    func pollQr(bridge: XHSWebBridge) async -> Bool {
        guard let qrId, !isPollingQr else { return false }
        isPollingQr = true
        defer { isPollingQr = false }
        let raw = await bridge.pollLoginQrCode(qrId: qrId)
        let parsed = Self.parse(raw)
        guard let parsed else {
            qrStatusText = "轮询失败：" + raw.prefix(160)
            return false
        }
        if let data = parsed.text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let payload = (obj["data"] as? [String: Any]) ?? obj
            let status = (payload["status"] as? Int) ?? (payload["code_status"] as? Int) ?? -1
            let msg = (payload["msg"] as? String) ?? (obj["msg"] as? String) ?? ""
            qrStatusText = "状态 \(status) \(msg)"
            if status == 2 || msg.contains("成功") || msg.contains("已登录") {
                return true
            }
        }
        return false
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
