import Foundation
import CryptoKit

/// 原生手机号登录结果。
struct NativeLoginResult {
    let account: XHSAccount
    let cookies: [HTTPCookie]
    let session: String
    let ssk: String
}

/// 小红书 Web 登录链路的原生实现：
/// send_code → check_code → login/code（X25519 公钥）→ activate → user/me。
/// 全程 URLSession + JSC 签名，不创建 WKWebView。
final class XHSNativeLogin {
    private let baseURL: URL
    private let signer: XHSSigner
    private let session: URLSession
    private var cookies: [HTTPCookie] = []

    init(baseURL: URL = URL(string: "https://edith.xiaohongshu.com")!, signer: XHSSigner) {
        self.baseURL = baseURL
        self.signer = signer
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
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
        _ = try? await activate()
        let account = try await currentUser()
        return NativeLoginResult(account: account, cookies: cookies, session: backendSession, ssk: ssk)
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
        guard let url = URL(string: signedPath, relativeTo: baseURL) else { throw APIError.badURL }

        let bodyData = body.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: []) }
        let signed = try await signer.headers(for: XHSSignContext(path: signedPath, method: method, body: bodyData))

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = bodyData
        request.timeoutInterval = 20
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("https://www.xiaohongshu.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.xiaohongshu.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        for (key, value) in signed {
            request.setValue(value, forHTTPHeaderField: key)
        }
        var requestCookies = NativeSession.cookies(for: "__device__")
        let names = Set(requestCookies.map { $0.name })
        for cookie in cookies where !names.contains(cookie.name) {
            requestCookies.append(cookie)
        }
        let cookieHeader = NativeSession.cookieHeader(requestCookies)
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status >= 400 {
            throw APIError.http(status)
        }
        let headers = (http?.allHeaderFields ?? [:]).reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String, let value = pair.value as? String {
                result[key] = value
            }
        }
        let responseCookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        merge(responseCookies)

        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw APIError.decoding("登录接口返回不是 JSON")
        }
        return (json, responseCookies)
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
        var byKey: [String: HTTPCookie] = [:]
        for cookie in cookies { byKey["\(cookie.domain)|\(cookie.name)|\(cookie.path)"] = cookie }
        for cookie in incoming { byKey["\(cookie.domain)|\(cookie.name)|\(cookie.path)"] = cookie }
        cookies = Array(byKey.values)
    }

    private func makeCookie(name: String, value: String) -> HTTPCookie? {
        guard !value.isEmpty else { return nil }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: ".xiaohongshu.com",
            .path: "/",
            .secure: "TRUE",
        ]
        return HTTPCookie(properties: properties)
    }
}
