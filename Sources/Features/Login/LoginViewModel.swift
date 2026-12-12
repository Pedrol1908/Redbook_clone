import Foundation
import Observation

@MainActor
@Observable
final class LoginViewModel {
    enum OfficialPanel: Hashable {
        case phone, scan
    }

    private(set) var officialPanel: OfficialPanel?
    var phone = "" {
        didSet {
            if Self.phoneNumber(from: oldValue) != validPhone {
                sentPhone = nil
                code = ""
                statusText = ""
                errorText = nil
            }
        }
    }
    var code = ""
    let zone = "86"
    private(set) var countdown = 0
    private(set) var isSending = false
    private(set) var isLoggingIn = false
    var errorText: String?
    private(set) var statusText = ""

    private var sentPhone: String?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?

    var isBusy: Bool { isSending || isLoggingIn }
    var canSendCode: Bool { validPhone != nil && countdown == 0 && !isBusy }
    var canLogin: Bool {
        guard let phone = validPhone else { return false }
        return sentPhone == phone && validCode != nil && !isBusy
    }

    func beginSending() -> String? {
        guard canSendCode, let phone = validPhone else { return nil }
        isSending = true
        begin("正在发送验证码…")
        return phone
    }

    func sentCode(to phone: String) {
        guard phone == validPhone else { return }
        sentPhone = phone
        code = ""
        statusText = "验证码已发送"
        countdownTask?.cancel()
        countdown = 60
        let deadline = Date.now.addingTimeInterval(60)
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                guard let self else { return }
                countdown = Int(max(0, min(60, ceil(deadline.timeIntervalSinceNow))))
                if countdown == 0 { return }
            }
        }
    }

    func endSending() {
        isSending = false
    }

    func beginLogin() -> (phone: String, code: String)? {
        guard canLogin, let phone = validPhone, let code = validCode else { return nil }
        isLoggingIn = true
        begin("正在登录…")
        return (phone, code)
    }

    func endLogin() {
        isLoggingIn = false
        statusText = ""
    }

    func reportPhoneError(_ error: Error, sendingCode: Bool, step: String = "登录") {
        statusText = ""
        let api = error as? APIError
        let code = api?.responseCode
        let message: String? = if case .business(_, let message)? = api { message } else { nil }
        let status = api?.responseStatus.map { "（\($0)）" } ?? ""
        if code == 403 || code == 412 || code == 461 || message?.contains("安全验证") == true {
            errorText = "\(step)需要安全验证\(status)，请点「官方验证登录」。"
        } else if code == 406 {
            errorText = "\(step)请求未被接受\(status)。"
        } else if code == 429 {
            errorText = "请求过于频繁，请稍后再试。"
        } else if !sendingCode, message?.contains("验证码") == true {
            self.code = ""
            errorText = "请检查验证码，过期后可以重新获取。"
        } else {
            errorText = "\(step)失败\(status)，请稍后重试。"
        }
    }

    func showOfficialPanel(_ panel: OfficialPanel) {
        errorText = nil
        statusText = ""
        officialPanel = panel
    }

    func returnToPhoneForm() {
        errorText = nil
        officialPanel = nil
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
    }

    private var validPhone: String? { Self.phoneNumber(from: phone) }

    private var validCode: String? {
        guard let digits = Self.digits(in: code, separators: ""), (4...8).contains(digits.count) else { return nil }
        return digits
    }

    private func begin(_ status: String) {
        statusText = status
        errorText = nil
    }

    private static func phoneNumber(from value: String) -> String? {
        guard let digits = digits(in: value, separators: "+-()（）＋－"), digits.count <= 13 else { return nil }
        let number = digits.count == 13 && digits.hasPrefix("86") ? String(digits.dropFirst(2)) : digits
        return number.count == 11 && number.hasPrefix("1") ? number : nil
    }

    private static func digits(in value: String, separators: String) -> String? {
        var result = ""
        for character in value {
            if character.isWhitespace || separators.contains(character) { continue }
            guard let digit = character.wholeNumberValue, (0...9).contains(digit) else { return nil }
            result.append(String(digit))
        }
        return result
    }
}
