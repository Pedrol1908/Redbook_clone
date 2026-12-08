import Foundation

/// 原生会话：当前账号 cookie 的统一入口。
/// 全部落 AccountVault（钥匙串），不依赖 WKWebsiteDataStore / WKWebView。
enum NativeSession {
    static func currentAccountId() -> String? {
        AccountVault.current()
    }

    static func cookies(for accountId: String? = nil) -> [HTTPCookie] {
        var result: [HTTPCookie] = []
        if let id = accountId ?? AccountVault.current() {
            result = AccountVault.cookies(for: id)
        }
        // 未登录也要带设备身份 a1 / webId / b1。
        // 设备身份以 DeviceFingerprint 为准：签名用的 a1 必须与 Cookie 里的 a1 是同一个值，
        // 否则服务端把「签名设备」和「会话设备」判成两台，homefeed 稳定 406。
        let deviceNames = Set(DeviceFingerprint.cookies.map { $0.name })
        result.removeAll { deviceNames.contains($0.name) }
        let names = Set(result.map { $0.name })
        for cookie in DeviceFingerprint.cookies where !names.contains(cookie.name) {
            result.append(cookie)
        }
        return result
    }

    static func cookieHeader(_ cookies: [HTTPCookie]) -> String {
        cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// 把登录成功后的账号资料 + cookie 写入钥匙串，并设为当前账号。
    static func save(account: XHSAccount, cookies: [HTTPCookie]) {
        guard !account.userId.isEmpty else { return }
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
        if !cookies.isEmpty { stored.cookies = cookies.map(StoredCookie.init) }
        stored.lastUsedAt = Date()
        AccountVault.upsert(stored)
        AccountVault.setCurrent(account.userId)
    }

    /// 只写 cookie，不要求账号资料已经读到。登录中途也能保住会话。
    static func saveCookies(_ cookies: [HTTPCookie], accountId: String) {
        guard !cookies.isEmpty, !accountId.isEmpty else { return }
        var stored = AccountVault.list().first { $0.id == accountId } ?? StoredAccount(
            id: accountId,
            nickname: "",
            avatar: "",
            redId: "",
            cookies: [],
            addedAt: Date(),
            lastUsedAt: Date()
        )
        stored.cookies = cookies.map(StoredCookie.init)
        stored.lastUsedAt = Date()
        AccountVault.upsert(stored)
        AccountVault.setCurrent(accountId)
        DeviceFingerprint.adopt(from: cookies)
    }

    static func clearCurrent() {
        if let id = AccountVault.current() { AccountVault.remove(id: id) }
        AccountVault.setCurrent(nil)
    }
}
