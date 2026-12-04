import Foundation
import Security

/// 网页登录态的持久化。
///
/// 小红书网页版的 web_session 等 cookie 有一部分是「会话 cookie」（响应里没有过期时间），
/// WKWebView 只把它们放在内存里，App 一退就丢 —— 所以每次打开都要重新登录。
/// 这里把 cookie 快照存进钥匙串，启动时再塞回 WKWebsiteDataStore，会话就能跨启动续上。
struct StoredCookie: Codable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expiresDate: Date?
    var isSecure: Bool
    var isHTTPOnly: Bool

    init(_ cookie: HTTPCookie) {
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path
        expiresDate = cookie.expiresDate
        isSecure = cookie.isSecure
        isHTTPOnly = cookie.isHTTPOnly
    }

    /// 还原成 HTTPCookie；没有过期时间的按会话 cookie 还原（进程内有效，够撑到下一次快照）。
    var cookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path,
            .secure: isSecure ? "TRUE" : "FALSE"
        ]
        if let expiresDate {
            properties[.expires] = expiresDate
        }
        return HTTPCookie(properties: properties)
    }
}

enum CookieVault {
    private static let service = "com.example.xhsclone.webcookies"
    private static let account = "xiaohongshu.com"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    static func save(_ cookies: [HTTPCookie]) {
        let mine = cookies.filter { $0.domain.contains("xiaohongshu.com") }
        guard !mine.isEmpty else { return }
        let payload = mine.map(StoredCookie.init)
        guard let data = try? JSONEncoder().encode(payload) else { return }

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            for (key, value) in attributes { insert[key] = value }
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    static func load() -> [HTTPCookie] {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let stored = try? JSONDecoder().decode([StoredCookie].self, from: data) else { return [] }

        let now = Date()
        return stored.compactMap { entry in
            if let expires = entry.expiresDate, expires <= now { return nil }
            return entry.cookie
        }
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
