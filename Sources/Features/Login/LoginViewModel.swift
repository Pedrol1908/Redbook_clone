import Foundation
import Observation

/// 登录页状态机：原生手机号 / 原生扫码 / 官方网页兜底。
@Observable
final class LoginViewModel {
    enum Step: Equatable {
        case phone, qr, web
    }

    var step: Step = .phone
    var phone = ""
    var code = ""
    var zone = "86"
    var countdown = 0
    var isSending = false
    var isLoggingIn = false
    var errorText: String?
    var statusText = ""
    /// 原生与隐藏网页都没过：只给一个手动入口，不自动把网页顶上来
    var needsManualWeb = false
    /// 扫码页的二维码（base64 或 URL）
    var qrImage = ""
    var qrState = "正在获取二维码…"

    var canSendCode: Bool { phone.count >= 11 && countdown == 0 && !isSending }
    var canLogin: Bool { phone.count >= 11 && code.count >= 4 && !isLoggingIn }

    func startCountdown() {
        countdown = 60
        Task {
            while countdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                countdown -= 1
            }
        }
    }
}
