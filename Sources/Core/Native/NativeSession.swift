import Foundation

/// 原生会话：当前账号 cookie 的统一入口。
/// 全部落 AccountVault（钥匙串），不依赖 WKWebsiteDataStore / WKWebView。
enum NativeSession {
    static var deviceCookies: [HTTPCookie] {
        DeviceFingerprint.cookies.filter { $0.name == "a1" || $0.name == "webId" }
    }

    static func webSession(in cookies: [HTTPCookie]) -> HTTPCookie? {
        cookies.last {
            $0.name == "web_session" && !$0.value.isEmpty && ($0.expiresDate ?? .distantFuture) > .now
        }
    }

    // 钥匙串可能有旧版保存的整份网页快照，原生浏览只取当前账号的有效会话。
    static func cookies(for accountId: String? = nil) -> [HTTPCookie] {
        guard let id = accountId ?? AccountVault.current(),
              let session = webSession(in: AccountVault.cookies(for: id)) else { return deviceCookies }
        return deviceCookies + [session]
    }

    static func cookieHeader(_ cookies: [HTTPCookie]) -> String {
        cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    static func makeSession(configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.timeoutIntervalForRequest = 20
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    static func request(
        baseURL: URL, path: String, method: String, query: [(String, String)] = [],
        body: [String: Any]?, cookies: [HTTPCookie], signer: XHSSigner
    ) async throws -> URLRequest {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: true) else {
            throw APIError.badURL
        }
        components.path = path
        components.queryItems = query.isEmpty ? nil : query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components.url else { throw APIError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        // 公钥的 Base64 可能含斜杠。只编码一次，签名和发送共用这一份字节。
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes, .sortedKeys])
        }
        BrowserHeaders.apply(to: &request, hasBody: request.httpBody != nil)
        let cookie = cookieHeader(cookies)
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let target = components.percentEncodedPath + (components.percentEncodedQuery.map { "?" + $0 } ?? "")
        let context = XHSSignContext(path: target, method: method, body: request.httpBody)
        let headers = try await signer.headers(for: context)
        try Task.checkCancellation()
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }

    static func save(account: XHSAccount, cookies: [HTTPCookie]) -> Bool {
        guard account.isLoggedIn, !account.userId.isEmpty, let session = webSession(in: cookies) else { return false }
        var stored = AccountVault.list().first { $0.id == account.userId } ?? StoredAccount(
            id: account.userId,
            nickname: account.nickname,
            avatar: account.avatar,
            redId: account.redId,
            cookies: [],
            addedAt: Date(),
            lastUsedAt: Date()
        )
        stored.nickname = account.nickname
        stored.avatar = account.avatar
        stored.redId = account.redId
        stored.cookies = cookies.map(StoredCookie.init)
        stored.lastUsedAt = Date()
        AccountVault.upsert(stored)
        // 钥匙串写入失败时不能展示“已登录”却继续请求公开推荐。
        guard webSession(in: AccountVault.cookies(for: account.userId))?.value == session.value else { return false }
        AccountVault.setCurrent(account.userId)
        return true
    }

    static func clearCurrent() {
        if let id = AccountVault.current() { AccountVault.remove(id: id) }
        AccountVault.setCurrent(nil)
    }
}
