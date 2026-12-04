import Foundation

/// noteId -> xsec_token：详情页 URL 需要它。
/// 放在进程级单例里，数据源重建（切换数据源 / 重新登录）后 token 不会丢。
final class NoteTokenStore {
    static let shared = NoteTokenStore()

    private var tokens: [String: String] = [:]
    private let lock = NSLock()

    private init() {}

    func set(_ token: String, for noteId: String) {
        guard !token.isEmpty, !noteId.isEmpty else { return }
        lock.lock()
        tokens[noteId] = token
        lock.unlock()
    }

    func token(for noteId: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return tokens[noteId]
    }

    func clear() {
        lock.lock()
        tokens.removeAll()
        lock.unlock()
    }
}
