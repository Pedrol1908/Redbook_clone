import Foundation

/// 搜索历史与热搜缓存：落 UserDefaults，重启还在。
final class SearchHistoryStore {
    private let defaults: UserDefaults
    private let historyKey: String
    private let hotKey: String

    init(defaults: UserDefaults = .standard, userID: String?) {
        self.defaults = defaults
        let scope = userID.map { "account.\($0)" } ?? "guest"
        historyKey = "xhs.search.\(scope).history"
        hotKey = "xhs.search.\(scope).hot"
    }

    func history() -> [String] {
        defaults.stringArray(forKey: historyKey) ?? []
    }

    func add(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var rows = history().filter { $0 != trimmed }
        rows.insert(trimmed, at: 0)
        if rows.count > 20 { rows.removeLast(rows.count - 20) }
        defaults.set(rows, forKey: historyKey)
    }

    func remove(_ keyword: String) {
        defaults.set(history().filter { $0 != keyword }, forKey: historyKey)
    }

    func clearHistory() {
        defaults.removeObject(forKey: historyKey)
    }

    func hotWords() -> [String] {
        defaults.stringArray(forKey: hotKey) ?? []
    }

    func saveHotWords(_ words: [String]) {
        guard !words.isEmpty else { return }
        defaults.set(Array(words.prefix(20)), forKey: hotKey)
    }
}
