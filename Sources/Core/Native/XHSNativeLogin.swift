import Foundation
import CryptoKit

/// 原生手机号登录结果。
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
final class XHSNativeLogin {
    private let baseURL: URL
    private let signer: XHSSigner
    private let session: URLSession
    private let cookieStorage: HTTPCookieStorage
    /// 最近一次请求的原始响应，供诊断使用
    private(set) var lastTrace: String = ""

    init(baseURL: URL = URL(string: "https://edith.xiaohongshu.com")!, signer: XHSSigner) {
        self.baseURL = baseURL
        self.signer = signer
        let storage = HTTPCookieStorage()
        self.cookieStorage = storage
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        // 交给系统解析 Set-Cookie：多个 Set-Cookie 合并成一行时手写解析会丢 cookie
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = storage
        self.session = URLSession(configuration: config)
    }

    // MARK: - 公开步骤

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
            merge([webSession])
        }
        // 先落一次 cookie：后面 activate / user/me 失败也不至于每次都要重登
        persistCookies()

        // activate 失败不阻断：部分账号本来就不需要
        _ = try? await activate()

        var profileLoaded = false
        var account: XHSAccount
        do {
            account = try await currentUser()
            profileLoaded = account.isLoggedIn
        } catch {
            lastTrace += "\nuser/me 失败：\(error.localizedDescription)"
            account = XHSAccount()
            account.isLoggedIn = false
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
        guard let account = XHSAccount(nativeJSON: json) else {
            throw APIError.decoding("user/me 响应缺少用户字段")
        }
        return account
    }

    /// 把设备身份与已保存会话写进 storage，让 URLSession 自己拼 Cookie 头。
    private func seedCookies() {
        for cookie in DeviceFingerprint.cookies {
            cookieStorage.setCookie(cookie)
        }
        if let id = AccountVault.current() {
            for cookie in AccountVault.cookies(for: id) {
                cookieStorage.setCookie(cookie)
            }
        }
    }

    /// 当前会话里的全部 cookie（系统 storage + 手工合并的）
    func allCookies() -> [HTTPCookie] {
        var merged = cookieStorage.cookies ?? []
        let names = Set(merged.map { "\($0.domain)|\($0.name)" })
        for cookie in DeviceFingerprint.cookies where !names.contains("\(cookie.domain)|\(cookie.name)") {
            merged.append(cookie)
        }
        return merged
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
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("https://www.xiaohongshu.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.xiaohongshu.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        if bodyData != nil {
            request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        }
        for (key, value) in signed {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // Cookie 全部交给 HTTPCookieStorage：httpShouldSetCookies=true 时手写 Cookie 头会被系统覆盖，
        // 结果就是请求里没有 a1，服务端直接 406。
        seedCookies()

        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        lastTrace = "\(method) \(signedPath)\nstatus=\(status)\nheaders=\(signed.keys.sorted().joined(separator: ","))\nbody=\(String(text.prefix(400)))"

        if status >= 400 {
            // 406/461 等风控响应体必须带出来，否则永远只能看到状态码
            let detail = text.isEmpty ? "空响应" : String(text.prefix(300))
            throw APIError.business(code: status, message: "HTTP \(status)：\(detail)")
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw APIError.decoding("登录接口返回不是 JSON：\(String(text.prefix(200)))")
        }
        return (json, allCookies())
    }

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

    private func merge(_ incoming: [HTTPCookie]) {
        for cookie in incoming { cookieStorage.setCookie(cookie) }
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
