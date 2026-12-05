import Foundation

/// 搜索历史与热搜缓存：落 UserDefaults，重启还在。
final class SearchHistoryStore {
    static let shared = SearchHistoryStore()

    private let defaults: UserDefaults
    private let historyKey = "xhs.search.history"
    private let hotKey = "xhs.search.hot"

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
