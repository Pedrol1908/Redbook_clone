import Foundation
import Security

/// 网页登录态的持久化（多账号）。
///
/// 小红书网页版的 web_session 等 cookie 有一部分是「会话 cookie」（响应里没有过期时间），
/// WKWebView 只把它们放在内存里，App 一退就丢 —— 所以每次打开都要重新登录。
/// 这里把每个账号的 cookie 快照 + 资料一起存进钥匙串，启动时再塞回 WKWebsiteDataStore。
struct StoredCookie: Codable, Hashable {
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

/// 一个已保存的账号：cookie 快照 + 显示用的资料
struct StoredAccount: Codable, Identifiable, Hashable {
    var id: String
    var nickname: String
    var avatar: String
    var redId: String
    var cookies: [StoredCookie]
    var addedAt: Date
    var lastUsedAt: Date

    var avatarURL: URL? { URL(xhsSafe: avatar) }
}

enum AccountVault {
    private static let service = "com.example.xhsclone.accounts"
    private static let account = "all"
    private static let currentKey = "xhs.accounts.current"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func readAll() -> [StoredAccount] {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let list = try? JSONDecoder().decode([StoredAccount].self, from: data) else { return [] }
        return list
    }

    private static func writeAll(_ list: [StoredAccount]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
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

    static func list() -> [StoredAccount] {
        readAll().sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    /// 旧版本（单账号）把 cookie 存在另一个钥匙串条目里。
    /// 升级后第一次启动把它搬过来，避免「升级即掉登录」——掉登录后官方网页版不给看笔记正文。
    static func migrateLegacyIfNeeded() {
        guard readAll().isEmpty else { return }
        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.example.xhsclone.webcookies",
            kSecAttrAccount as String: "xiaohongshu.com"
        ]
        var lookup = legacyQuery
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let cookies = try? JSONDecoder().decode([StoredCookie].self, from: data),
              !cookies.isEmpty else { return }

        let legacy = StoredAccount(
            id: "legacy",
            nickname: "已保存的账号",
            avatar: "",
            redId: "",
            cookies: cookies,
            addedAt: Date(),
            lastUsedAt: Date()
        )
        writeAll([legacy])
        setCurrent("legacy")
    }

    static func upsert(_ account: StoredAccount) {
        var all = readAll()
        if let index = all.firstIndex(where: { $0.id == account.id }) {
            all[index] = account
        } else {
            all.append(account)
        }
        writeAll(all)
    }

    static func updateCookies(_ cookies: [StoredCookie], for id: String) {
        var all = readAll()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].cookies = cookies
        all[index].lastUsedAt = Date()
        writeAll(all)
    }

    static func remove(id: String) {
        var all = readAll()
        all.removeAll { $0.id == id }
        writeAll(all)
    }

    static func cookies(for id: String) -> [HTTPCookie] {
        guard let stored = readAll().first(where: { $0.id == id }) else { return [] }
        let now = Date()
        return stored.cookies.compactMap { entry in
            if let expires = entry.expiresDate, expires <= now { return nil }
            return entry.cookie
        }
    }

    static func current() -> String? {
        UserDefaults.standard.string(forKey: currentKey)
    }

    static func setCurrent(_ id: String?) {
        if let id {
            UserDefaults.standard.set(id, forKey: currentKey)
        } else {
            UserDefaults.standard.removeObject(forKey: currentKey)
        }
    }
}
