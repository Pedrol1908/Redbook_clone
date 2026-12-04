import Foundation
import Observation

enum SearchScope: String, CaseIterable, Hashable {
    case notes, users, topics

    var title: String {
        switch self {
        case .notes: return "笔记"
        case .users: return "用户"
        case .topics: return "话题"
        }
    }
}

@Observable
final class SearchViewModel {
    var keyword: String = ""
    var scope: SearchScope = .notes
    var notes: [Note] = []
    var users: [UserCard] = []
    var topics: [TopicItem] = []
    var isSearching = false
    var errorText: String?
    var history: [String] = ["咖啡", "露营", "通勤穿搭"]
    /// 输入联想（来自官方搜索页状态）
    var suggestions: [String] = []

    func submit(repository: NoteRepository, telemetry: Telemetry, client: WebViewClient? = nil) async {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        errorText = nil
        telemetry.track(TrackEvent(pointId: TrackPoint.searchSubmit, moduleId: TrackModule.search, extra: ["keyword": query]))
        do {
            switch scope {
            case .notes:
                notes = try await repository.search(keyword: query, page: 1)
                users = []
                topics = []
            case .users:
                guard let client else { throw APIError.transport("用户搜索需要官方网页数据源") }
                users = try await client.searchUsers(keyword: query)
                notes = []
                topics = []
                if users.isEmpty { errorText = "没搜到用户" }
            case .topics:
                guard let client else { throw APIError.transport("话题搜索需要官方网页数据源") }
                topics = try await client.searchTopics(keyword: query)
                notes = try await repository.search(keyword: query, page: 1)
                users = []
                if topics.isEmpty && notes.isEmpty { errorText = "没搜到话题" }
            }
            if !history.contains(query) {
                history.insert(query, at: 0)
                if history.count > 10 { history.removeLast() }
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isSearching = false
    }

    func updateSuggestions(bridge: XHSWebBridge, keyword: String) async {
        let raw = await bridge.readSearchSuggestions(keyword: keyword)
        guard let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else { return }
        suggestions = list
    }

    func clearHistory() {
        history.removeAll()
    }
}
