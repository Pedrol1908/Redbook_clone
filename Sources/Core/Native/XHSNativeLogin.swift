import Foundation
import CryptoKit

/// 两种原生登录方式共用同一个账号保存入口。
struct NativeLoginResult {
    let account: XHSAccount
    let cookies: [HTTPCookie]
    let session: String
    let ssk: String
    /// user/me 是否成功；false 时 account 只有占位资料，但 cookie 已可用
    let profileLoaded: Bool
}

/// 小红书 Web 登录链路的原生实现：
/// send_code → check_code → login/code（X25519 公钥）→ activate → user/me。
/// 全程 URLSession + JSC 签名，不创建 WKWebView。
///
/// Cookie 策略：URLSession 的系统 cookie 管理全部关掉，由本类手工维护 cookie jar 并手写 Cookie 头。
/// 之前用 httpShouldSetCookies=true 时，系统会用空 storage 覆盖手写头，请求里没有 a1，服务端稳定 406。
final class XHSNativeLogin {
    private let baseURL: URL
    private let signer: XHSSigner
    private let session: URLSession
    /// 手工 cookie jar（登录过程中的会话 cookie）
    private var jar: [String: HTTPCookie] = [:]
    /// 最近一次请求的完整轨迹，登录失败时直接显示给用户
    private(set) var lastTrace: String = ""

    init(baseURL: URL = URL(string: "https://edith.xiaohongshu.com")!, signer: XHSSigner) {
        self.baseURL = baseURL
        self.signer = signer
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        self.session = URLSession(configuration: config)
    }

    // MARK: - 公开步骤

    struct QRCode {
        let qrID: String
        let code: String
        let url: String
    }

    enum QRStatus {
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
            guard let cookie = responseCookies.last(where: { $0.name == "web_session" }), !cookie.value.isEmpty,
                  (cookie.expiresDate ?? .distantFuture) > .now else { return .scanned }
            return .confirmed
        default: throw APIError.decoding("无法识别扫码状态")
        }
    }

    func finishQRLogin() async throws -> NativeLoginResult {
        try await activate()
        try Task.checkCancellation()
        let account = try await currentUser()
        return NativeLoginResult(
            account: account, cookies: allCookies(), session: "", ssk: "", profileLoaded: account.isLoggedIn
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
        let (json, _) = try await send(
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
        if let webSession = makeCookie(name: "web_session", value: backendSession) {
            put(webSession)
        }
        // 先落一次 cookie：后面 activate / user/me 失败也不至于每次都要重登
        persistCookies()

        _ = try? await activate()

        var profileLoaded = false
        var account = XHSAccount()
        do {
            account = try await currentUser()
            profileLoaded = account.isLoggedIn
        } catch {
            lastTrace += "\nuser/me 失败：\(error.localizedDescription)"
        }

        return NativeLoginResult(
            account: account,
            cookies: allCookies(),
            session: backendSession,
            ssk: ssk,
            profileLoaded: profileLoaded
        )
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
        for cookie in DeviceFingerprint.cookies where !names.contains(cookie.name) {
            merged.append(cookie)
        }
        return merged
    }

    /// 把已有会话 cookie 灌进 jar：校验登录态、续登录都要带上网页会话
    func seed(_ cookies: [HTTPCookie]) {
        for cookie in cookies { jar[cookie.name] = cookie }
    }

    /// 会话是否真的登录了：只有 user/me 返回 guest=false 才算
    func isLoggedIn() async -> Bool {
        do {
            _ = try await currentUser()
            return true
        } catch {
            return false
        }
    }

    /// 把 cookie 写进 AccountVault：有 userId 用 userId，没有就用 web_session 派生临时 id
    func persistCookies(accountId: String? = nil) {
        let cookies = allCookies()
        guard !cookies.isEmpty else { return }
        let id: String
        if let accountId, !accountId.isEmpty {
            id = accountId
        } else if let existing = AccountVault.current(), !existing.isEmpty {
            id = existing
        } else {
            let session = cookies.first(where: { $0.name == "web_session" })?.value ?? UUID().uuidString
            id = "pending-" + String(session.prefix(16))
        }
        NativeSession.saveCookies(cookies, accountId: id)
    }

    // MARK: - HTTP

    private func send(
        path: String,
        method: String,
        query: [(String, String)] = [],
        body: [String: Any]? = nil
    ) async throws -> (JSONValue, [HTTPCookie]) {
        var signedPath = path
        if !query.isEmpty {
            let pairs = query.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.1)" }
            signedPath += "?" + pairs.joined(separator: "&")
        }
        guard let url = URL(string: signedPath, relativeTo: baseURL)?.absoluteURL else {
            throw APIError.badURL
        }

        let bodyData = body.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: []) }
        let signed = try await signer.headers(for: XHSSignContext(path: signedPath, method: method, body: bodyData))

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = bodyData
        request.timeoutInterval = 20
        BrowserHeaders.apply(to: &request, hasBody: bodyData != nil)
        for (key, value) in signed {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // 手写 Cookie 头（系统 cookie 管理已关，不会被覆盖）
        let requestCookies = allCookies()
        let cookieHeader = NativeSession.cookieHeader(requestCookies)
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        let responseCookies = mergeResponseCookies(http, url: url)

        let hasA1 = requestCookies.contains { $0.name == "a1" }
        let cookieNames = requestCookies.map { $0.name }.sorted().joined(separator: ",")
        lastTrace = """
        \(method) \(signedPath)
        status=\(status)
        signed=\(signed.keys.sorted().joined(separator: ","))
        cookie=\(cookieNames)
        a1=\(hasA1 ? "yes" : "NO")
        body=\(String(text.prefix(300)))
        """

        if status >= 400 {
            let detail = text.isEmpty ? "空响应" : String(text.prefix(300))
            throw APIError.business(code: status, message: "HTTP \(status)：\(detail)")
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw APIError.decoding("登录接口返回不是 JSON：\(String(text.prefix(200)))")
        }
        return (json, responseCookies)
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
        jar[cookie.name] = cookie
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
