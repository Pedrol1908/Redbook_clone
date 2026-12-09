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

enum SearchSort: String, CaseIterable, Hashable {
    case general, latest, hot

    var title: String {
        switch self {
        case .general: return "综合"
        case .latest: return "最新"
        case .hot: return "最热"
        }
    }

    var apiValue: String {
        switch self {
        case .general: return "general"
        case .latest: return "time_descending"
        case .hot: return "popularity_descending"
        }
    }
}

enum MediaFilter: String, CaseIterable, Hashable {
    case all, video, image

    var title: String {
        switch self {
        case .all: return "全部"
        case .video: return "视频"
        case .image: return "图文"
        }
    }
}

@MainActor
@Observable
final class SearchViewModel {
    var keyword: String = ""
    var scope: SearchScope = .notes
    var sort: SearchSort = .general
    var media: MediaFilter = .all
    var notes: [Note] = []
    var users: [UserCard] = []
    var topics: [TopicItem] = []
    var hotWords: [String] = []
    var isSearching = false
    var errorText: String?
    private(set) var requiresLogin = false
    private(set) var searchUnavailable = false
    @ObservationIgnored private var requestID = UUID()
    var suggestions: [String] = []

    /// 历史落 UserDefaults，重启还在
    var history: [String] { SearchHistoryStore.shared.history() }

    func loadHotWords(client: WebViewClient? = nil) async {
        if !hotWords.isEmpty { return }
        if let client {
            let words = await client.hotWords()
            if !words.isEmpty {
                hotWords = words
                SearchHistoryStore.shared.saveHotWords(words)
                return
            }
        }
        hotWords = SearchHistoryStore.shared.hotWords()
    }

    func submit(repository: NoteRepository, telemetry: Telemetry, client: WebViewClient? = nil) async {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        let id = UUID()
        requestID = id
        let requestedScope = scope
        let requestedMedia = media
        notes = []
        users = []
        topics = []
        errorText = nil
        requiresLogin = false
        searchUnavailable = false
        guard requestedScope == .notes || client != nil else {
            isSearching = false
            searchUnavailable = true
            errorText = "当前数据源支持笔记搜索。"
            return
        }

        isSearching = true
        defer {
            if requestID == id { isSearching = false }
        }

        telemetry.track(TrackEvent(pointId: TrackPoint.searchSubmit, moduleId: TrackModule.search, extra: ["keyword": query]))
        SearchHistoryStore.shared.add(query)
        do {
            var resultNotes: [Note] = []
            var resultUsers: [UserCard] = []
            var resultTopics: [TopicItem] = []
            switch requestedScope {
            case .notes:
                resultNotes = try await repository.search(keyword: query, page: 1)
                if requestedMedia == .video { resultNotes = resultNotes.filter { $0.isVideo } }
                if requestedMedia == .image { resultNotes = resultNotes.filter { !$0.isVideo } }
            case .users:
                if let client {
                    resultUsers = try await client.searchUsers(keyword: query)
                }
            case .topics:
                if let client {
                    resultTopics = try await client.searchTopics(keyword: query)
                    resultNotes = try await repository.search(keyword: query, page: 1)
                }
            }
            guard requestID == id, !Task.isCancelled else { return }
            notes = resultNotes
            users = resultUsers
            topics = resultTopics
            if notes.isEmpty, users.isEmpty, topics.isEmpty {
                errorText = "没搜到" + requestedScope.title
            }
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            let failure = BrowseFailure(error, fallback: "站内搜索暂不可用。")
            requiresLogin = failure.requiresLogin
            searchUnavailable = true
            let apiError = error as? APIError
            if case .decoding? = apiError {
                errorText = "搜索返回的数据暂时无法读取。"
            } else {
                switch apiError?.responseCode {
                case 403, 406, -104:
                    errorText = "小红书暂未允许当前浏览会话执行搜索。"
                case let code? where !failure.requiresLogin && code != 429:
                    errorText = "搜索服务返回错误（\(code)）。"
                default:
                    errorText = failure.message
                }
            }
        }
    }

    func updateSuggestions(bridge: XHSWebBridge, keyword: String) async {
        let raw = await bridge.readSearchSuggestions(keyword: keyword)
        guard let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else { return }
        suggestions = list
    }

    func clearHistory() {
        SearchHistoryStore.shared.clearHistory()
    }

    func removeHistory(_ keyword: String) {
        SearchHistoryStore.shared.remove(keyword)
    }
}
