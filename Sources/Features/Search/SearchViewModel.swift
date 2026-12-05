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
    var suggestions: [String] = []

    /// 历史落 UserDefaults，重启还在
    var history: [String] { SearchHistoryStore.shared.history() }

    func loadHotWords(client: WebViewClient) async {
        if !hotWords.isEmpty { return }
        let words = await client.hotWords()
        if !words.isEmpty {
            hotWords = words
            SearchHistoryStore.shared.saveHotWords(words)
        } else {
            hotWords = SearchHistoryStore.shared.hotWords()
        }
    }

    func submit(repository: NoteRepository, telemetry: Telemetry, client: WebViewClient? = nil) async {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        errorText = nil
        telemetry.track(TrackEvent(pointId: TrackPoint.searchSubmit, moduleId: TrackModule.search, extra: ["keyword": query]))
        SearchHistoryStore.shared.add(query)
        do {
            switch scope {
            case .notes:
                let onlyVideo = media == .video
                if let client, sort != .general || media != .all {
                    notes = try await client.searchFiltered(keyword: query, sort: sort.apiValue, onlyVideo: onlyVideo)
                } else {
                    notes = try await repository.search(keyword: query, page: 1)
                }
                if media == .image {
                    notes = notes.filter { !$0.isVideo }
                }
                users = []
                topics = []
                if notes.isEmpty { errorText = "没搜到笔记" }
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
        SearchHistoryStore.shared.clearHistory()
    }

    func removeHistory(_ keyword: String) {
        SearchHistoryStore.shared.remove(keyword)
    }
}
