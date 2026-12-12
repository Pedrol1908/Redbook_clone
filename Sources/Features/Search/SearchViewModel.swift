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
    private(set) var isPaging = false
    private(set) var hasNext = false
    private(set) var pageError: String?
    private(set) var submittedQuery = ""
    private var loadedIDs: Set<String> = []
    private var page = 1

    func editing(_ text: String) {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines) != submittedQuery else { return }
        requestID = UUID()
        submittedQuery = ""
        isSearching = false
        isPaging = false
        hasNext = false
        notes = []
        users = []
        topics = []
        suggestions = []
        errorText = nil
        pageError = nil
        searchUnavailable = false
        requiresLogin = false
    }

    private func append(_ result: NotePage, media: MediaFilter) {
        let fresh = result.notes.filter { loadedIDs.insert($0.id).inserted }
        notes += fresh.filter { media == .all || ($0.isVideo ? media == .video : media == .image) }
        hasNext = result.hasMore && !fresh.isEmpty
        page = result.page
        if !notes.isEmpty { errorText = nil }
    }

    func loadMore(client: any SearchProviding) async {
        guard hasNext, scope == .notes, !isSearching, !isPaging, !submittedQuery.isEmpty else { return }
        let id = requestID
        let filter = media
        isPaging = true
        pageError = nil
        defer { if requestID == id { isPaging = false } }
        do {
            let result = try await client.searchPage(keyword: submittedQuery, sort: sort.apiValue,
                                                     onlyVideo: filter == .video, page: page + 1)
            guard !Task.isCancelled, requestID == id else { return }
            append(result, media: filter)
        } catch {
            guard !Task.isCancelled, requestID == id else { return }
            pageError = "暂时无法加载更多结果"
        }
    }

    @ObservationIgnored private var historyStore: SearchHistoryStore?
    private(set) var history: [String] = []

    func useHistory(_ store: SearchHistoryStore) {
        historyStore = store
        history = store.history()
        hotWords = []
    }

    func loadHotWords(client: WebViewClient? = nil) async {
        if !hotWords.isEmpty { return }
        let store = historyStore
        if let client {
            let words = await client.hotWords()
            guard !Task.isCancelled, store === historyStore else { return }
            if !words.isEmpty {
                hotWords = words
                store?.saveHotWords(words)
                return
            }
        }
        hotWords = store?.hotWords() ?? []
    }

    func submit(repository: NoteRepository, telemetry: Telemetry, client: (any SearchProviding)? = nil) async {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        let id = UUID()
        requestID = id
        let requestedScope = scope
        let requestedMedia = media
        let requestedSort = sort
        submittedQuery = query
        suggestions = []
        loadedIDs = []
        hasNext = false
        page = 1
        pageError = nil
        isPaging = false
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
        historyStore?.add(query)
        history = historyStore?.history() ?? []
        do {
            var resultNotes: [Note] = []
            var firstPage: NotePage?
            var resultUsers: [UserCard] = []
            var resultTopics: [TopicItem] = []
            switch requestedScope {
            case .notes:
                if let client {
                    firstPage = try await client.searchPage(keyword: query, sort: requestedSort.apiValue,
                                                            onlyVideo: requestedMedia == .video, page: 1)
                } else {
                    let items = try await repository.search(keyword: query, page: 1)
                    firstPage = NotePage(notes: items, page: 1, hasMore: false)
                }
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
            if let firstPage { append(firstPage, media: requestedMedia) }
            else { notes = resultNotes }
            users = resultUsers
            topics = resultTopics
            if notes.isEmpty, users.isEmpty, topics.isEmpty {
                errorText = "没搜到" + requestedScope.title
            }
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            let fallback: String
            switch error as? APIError {
            case .decoding?:
                fallback = "搜索返回的数据暂时无法读取。"
            case .business(let code, _)?:
                fallback = "搜索服务返回错误（\(code)）。"
            default:
                fallback = "站内搜索暂不可用。"
            }
            let failure = BrowseFailure(error, fallback: fallback, accessDenied: "小红书拒绝了本次搜索请求")
            requiresLogin = failure.requiresLogin
            searchUnavailable = true
            errorText = failure.message
        }
    }

    func updateSuggestions(bridge: XHSWebBridge, keyword: String) async {
        let raw = await bridge.readSearchSuggestions(keyword: keyword)
        guard let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else { return }
        guard !Task.isCancelled, keyword == self.keyword.trimmingCharacters(in: .whitespacesAndNewlines),
              submittedQuery.isEmpty, !isSearching else { return }
        suggestions = list
    }

    func clearHistory() {
        historyStore?.clearHistory()
        history = []
    }

    func removeHistory(_ keyword: String) {
        historyStore?.remove(keyword)
        history.removeAll { $0 == keyword }
    }
}
