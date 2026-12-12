import Foundation
import CryptoKit

/// 两种原生登录方式共用同一个账号保存入口。
struct NativeLoginResult {
    let account: XHSAccount
    let cookies: [HTTPCookie]
    let session: String
    let ssk: String
    let profileLoaded: Bool
}

/// 每次登录独立维护临时会话，只有账号验证通过后才交给 AppEnvironment。
final class XHSNativeLogin {
    private let baseURL: URL
    private let signer: XHSSigner
    private let querySigner: XHSSigner
    private let session: URLSession
    /// 手工 cookie jar（登录过程中的会话 cookie）
    private var jar: [String: HTTPCookie] = [:]
    private(set) var lastStep = "登录"

    init(
        baseURL: URL = URL(string: "https://edith.xiaohongshu.com")!,
        signer: XHSSigner? = nil,
        configuration: URLSessionConfiguration = .ephemeral
    ) {
        self.baseURL = baseURL
        self.signer = signer ?? SignatureFactory.swiftNative()
        // 短信和轮询的查询串带有一次性凭据，沿用不记录请求路径的登录适配器。
        self.querySigner = signer ?? SignatureFactory.native()
        self.session = NativeSession.makeSession(configuration: configuration)
    }

    // MARK: - 公开步骤

    struct QRCode {
        let qrID: String
        let code: String
        let url: String
    }

    enum QRStatus: Equatable {
        case waiting, scanned, confirmed, expired
    }

    func createQRCode() async throws -> QRCode {
        // 每次换码都从本机设备身份开始，避免把上一张码的会话当作本次确认。
        jar.removeAll()
        let (json, _) = try await send(
            path: "/api/sns/web/v1/login/qrcode/create", method: "POST", body: ["qr_type": 1]
        )
        guard success(json) else { throw loginError(json, fallback: "创建二维码失败") }
        guard let data = json["data"],
              case let .string(id)? = data["qr_id"], !id.isEmpty,
              id.utf8.allSatisfy({ (48...57).contains($0) }),
              case let .string(code)? = data["code"], code.utf8.count == 6,
              code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              case let .string(url)? = data["url"],
              let components = URLComponents(string: url),
              components.scheme == "https", components.host == "www.xiaohongshu.com",
              components.path == "/mobile/login" else {
            throw APIError.decoding("创建接口返回的二维码资料不完整")
        }
        return QRCode(qrID: id, code: code, url: url)
    }

    func pollQRCode(_ qr: QRCode) async throws -> QRStatus {
        let json: JSONValue
        let responseCookies: [HTTPCookie]
        do {
            (json, responseCookies) = try await send(
                path: "/api/sns/web/v1/login/qrcode/status", method: "GET",
                query: [("qr_id", qr.qrID), ("code", qr.code)]
            )
        } catch let error as APIError where error.responseCode == 471 {
            return .expired
        }
        guard success(json) else { throw loginError(json, fallback: "查询扫码状态失败") }
        switch json["data"]?["code_status"]?.intValue {
        case 0: return .waiting
        case 3: return .expired
        case 1, 2:
            // 中间状态的含义未确定，等本次会话凭据到账后再向 user/me 核实账号。
            guard NativeSession.webSession(in: responseCookies) != nil else { return .scanned }
            return .confirmed
        default: throw APIError.decoding("无法识别扫码状态")
        }
    }

    func finishQRLogin() async throws -> NativeLoginResult {
        try await finishLogin(session: "", ssk: "")
    }

    private func finishLogin(session: String, ssk: String) async throws -> NativeLoginResult {
        guard NativeSession.webSession(in: allCookies()) != nil else { throw APIError.accountSessionUnavailable }
        try Task.checkCancellation()
        try await activate()
        try Task.checkCancellation()
        let account = try await currentUser()
        try Task.checkCancellation()
        guard account.isLoggedIn, NativeSession.webSession(in: allCookies()) != nil else {
            throw APIError.accountSessionUnavailable
        }
        return NativeLoginResult(
            account: account, cookies: allCookies(), session: session, ssk: ssk, profileLoaded: true
        )
    }

    func sendCode(phone: String, zone: String = "86") async throws -> String {
        let (json, _) = try await send(
            path: "/api/sns/web/v2/login/send_code",
            method: "GET",
            query: [("phone", phone), ("zone", zone), ("type", "login")]
        )
        guard success(json) else { throw loginError(json, fallback: "验证码发送失败") }
        return json.first("msg", "message")?.stringValue ?? "验证码已发送"
    }

    func checkCode(phone: String, code: String, zone: String = "86") async throws -> String {
        let (json, _) = try await send(
            path: "/api/sns/web/v1/login/check_code",
            method: "GET",
            query: [("phone", phone), ("zone", zone), ("code", code)]
        )
        guard success(json) else { throw loginError(json, fallback: "验证码校验失败") }
        let data = json.first("data") ?? json
        guard let token = data.first("mobile_token", "mobileToken")?.stringValue, !token.isEmpty else {
            throw APIError.decoding("check_code 响应缺少 mobile_token")
        }
        return token
    }

    func login(phone: String, code: String, zone: String = "86") async throws -> NativeLoginResult {
        let mobileToken = try await checkCode(phone: phone, code: code, zone: zone)

        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let publicKey = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let (json, received) = try await send(
            path: "/api/sns/web/v2/login/code",
            method: "POST",
            body: [
                "mobile_token": mobileToken,
                "zone": zone,
                "phone": phone,
                "client_public_key_base64": publicKey,
            ]
        )
        guard success(json) else { throw loginError(json, fallback: "登录失败") }

        let data = json.first("data") ?? json
        let backendSession = data.first("session", "web_session", "webSession")?.stringValue ?? ""
        let ssk = data.first("ssk")?.stringValue ?? ""
        // 登录响应可能同时有业务 session 和 Set-Cookie，后者才是服务端下发的浏览会话。
        if NativeSession.webSession(in: received) == nil,
           let webSession = makeCookie(name: "web_session", value: backendSession) {
            put(webSession)
        }
        return try await finishLogin(session: backendSession, ssk: ssk)
    }

    func activate() async throws {
        let (json, _) = try await send(path: "/api/sns/web/v1/login/activate", method: "POST", body: [:])
        guard success(json) else { throw loginError(json, fallback: "会话激活失败") }
    }

    func currentUser() async throws -> XHSAccount {
        let (json, _) = try await send(path: "/api/sns/web/v2/user/me", method: "GET")
        guard success(json) else { throw loginError(json, fallback: "读取账号资料失败") }
        if (json.first("data") ?? json).first("guest")?.boolValue == true {
            throw APIError.business(code: -1, message: "当前是游客会话，还没有真正登录")
        }
        guard let account = XHSAccount(nativeJSON: json) else {
            throw APIError.decoding("user/me 响应缺少用户字段")
        }
        return account
    }

    /// 当前会话里的全部 cookie（jar + 设备身份）
    func allCookies() -> [HTTPCookie] {
        var merged = Array(jar.values)
        let names = Set(merged.map { $0.name })
        for cookie in NativeSession.deviceCookies where !names.contains(cookie.name) {
            merged.append(cookie)
        }
        return merged
    }

    /// 把已有会话 cookie 灌进 jar：校验登录态、续登录都要带上网页会话
    func seed(_ cookies: [HTTPCookie]) {
        jar.removeAll()
        for cookie in cookies { put(cookie) }
    }

    // MARK: - HTTP

    private func send(
        path: String,
        method: String,
        query: [(String, String)] = [],
        body: [String: Any]? = nil
    ) async throws -> (JSONValue, [HTTPCookie]) {
        switch path.split(separator: "/").last {
        case "create": lastStep = "创建二维码"
        case "status": lastStep = "查询扫码状态"
        case "send_code": lastStep = "发送验证码"
        case "check_code": lastStep = "校验验证码"
        case "code": lastStep = "提交手机号登录"
        case "activate": lastStep = "激活会话"
        case "me": lastStep = "读取账号"
        default: lastStep = "登录"
        }
        let request = try await NativeSession.request(
            baseURL: baseURL, path: path, method: method, query: query,
            body: body, cookies: allCookies(), signer: query.isEmpty ? signer : querySigner
        )
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, let url = request.url else { throw URLError(.badServerResponse) }
        let decoded = try? JSONDecoder().decode(JSONValue.self, from: data)
        let code = decoded?["code"]?.intValue.map { String($0) } ?? "未知"
        SignTrace.record("\(lastStep) HTTP \(http.statusCode) code=\(code) \(NativeDiagnostics.requestSummary(request))")
        guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode) }
        guard let json = decoded else {
            throw APIError.decoding("登录接口响应格式异常")
        }
        return (json, mergeResponseCookies(http, url: url))
    }

    /// 手工解析 Set-Cookie。多个 Set-Cookie 在 allHeaderFields 里会被合并，这里按 "路径;" 边界拆。
    private func mergeResponseCookies(_ response: HTTPURLResponse?, url: URL) -> [HTTPCookie] {
        guard let response else { return [] }
        var received: [HTTPCookie] = []
        var raw: [String] = []
        for (key, value) in response.allHeaderFields {
            guard let k = key as? String, k.lowercased() == "set-cookie", let v = value as? String else { continue }
            raw.append(v)
        }
        for chunk in raw {
            for part in Self.splitSetCookie(chunk) {
                if let cookie = HTTPCookie(properties: Self.parseSetCookie(part, url: url)) {
                    put(cookie)
                    received.append(cookie)
                }
            }
        }
        return received
    }

    /// 把 "a=1; Path=/, b=2; Path=/" 拆成两条
    private static func splitSetCookie(_ raw: String) -> [String] {
        // 以 ", 名字=" 作为切分点，避免切开 Expires 里的 "Wed, 09 Jun..."
        var parts: [String] = []
        var current = ""
        let chars = Array(raw)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "," , i + 1 < chars.count, chars[i + 1] == " " {
                // 向后找是否形如 "name="
                var j = i + 2
                var name = ""
                while j < chars.count, chars[j] != "=", chars[j] != ";", chars[j] != ",", name.count < 40 {
                    name.append(chars[j]); j += 1
                }
                if j < chars.count, chars[j] == "=", !name.isEmpty, !name.contains(" ") {
                    parts.append(current)
                    current = ""
                    i += 2
                    continue
                }
            }
            current.append(c)
            i += 1
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    private static func parseSetCookie(_ part: String, url: URL) -> [HTTPCookiePropertyKey: Any] {
        var properties: [HTTPCookiePropertyKey: Any] = [:]
        let segments = part.split(separator: ";")
        for (index, segment) in segments.enumerated() {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if index == 0 {
                if let eq = trimmed.firstIndex(of: "=") {
                    properties[.name] = String(trimmed[trimmed.startIndex..<eq])
                    properties[.value] = String(trimmed[trimmed.index(after: eq)...])
                }
                continue
            }
            let pair = trimmed.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let key = pair[0].lowercased()
            let value = pair.count > 1 ? pair[1] : ""
            switch key {
            case "path": properties[.path] = value
            case "domain": properties[.domain] = value
            case "expires":
                if let date = Self.cookieDateFormatter.date(from: value) { properties[.expires] = date }
            case "secure": properties[.secure] = "TRUE"
            case "httponly": properties[.discard] = "FALSE"
            default: break
            }
        }
        if properties[.domain] == nil { properties[.domain] = ".xiaohongshu.com" }
        if properties[.path] == nil { properties[.path] = "/" }
        return properties
    }

    private static let cookieDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    private func success(_ json: JSONValue) -> Bool {
        if let value = json.first("success")?.boolValue { return value }
        if let code = json.first("code")?.intValue { return code == 0 }
        return true
    }

    private func loginError(_ json: JSONValue, fallback: String) -> APIError {
        let message = json.first("msg", "message")?.stringValue ?? fallback
        let code = json.first("code")?.intValue ?? -1
        return APIError.business(code: code, message: message)
    }

    private func put(_ cookie: HTTPCookie) {
        if cookie.value.isEmpty || (cookie.expiresDate ?? .distantFuture) <= .now {
            jar.removeValue(forKey: cookie.name)
        } else {
            jar[cookie.name] = cookie
        }
    }

    private func makeCookie(name: String, value: String) -> HTTPCookie? {
        guard !value.isEmpty else { return nil }
        let properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: ".xiaohongshu.com",
            .path: "/",
            .secure: "TRUE",
        ]
        return HTTPCookie(properties: properties)
    }
}
