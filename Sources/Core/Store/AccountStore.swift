import Foundation

/// 最近一次读到的账号快照：启动时先把它显示出来，再去网页里刷新。
final class AccountStore {
    private let defaults: UserDefaults
    private let key = "xhs.account.snapshot"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> XHSAccount? {
        guard let data = defaults.data(forKey: key),
              let account = try? JSONDecoder().decode(XHSAccount.self, from: data) else { return nil }
        return account
    }

    func save(_ account: XHSAccount) {
        guard let data = try? JSONEncoder().encode(account) else { return }
        defaults.set(data, forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}
