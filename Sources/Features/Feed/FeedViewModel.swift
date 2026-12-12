import Foundation
import Observation

enum FeedChannel: String, CaseIterable, Hashable {
    case following, recommend, city

    var title: String {
        switch self {
        case .following: return "关注"
        case .recommend: return "发现"
        case .city: return "同城"
        }
    }
}

@MainActor
@Observable
final class FeedViewModel {
    struct Selection: Hashable {
        let channel: FeedChannel
        let topic: String
        let city: String
        let sourceVersion: Int
    }

    private(set) var notes: [Note] = []
    private(set) var isLoading = false
    private(set) var failure: BrowseFailure?
    private(set) var hasMore = false
    private(set) var accountFeedFailure: BrowseFailure?
    private(set) var isLoadingMore = false
    private(set) var paginationFailure: BrowseFailure?
    var channel: FeedChannel = .recommend
    var selectedChannel = "推荐"
    private(set) var channels: [String] = []
    private var hidden: Set<String> = []

    @ObservationIgnored private var activeSelection: Selection?
    @ObservationIgnored private var loadedSelection: Selection?
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var channelsVersion: Int?
    @ObservationIgnored private var nextPage = 2
    /// 推荐流的分页游标；只有 cursor 型数据源会填，为空时自动退化成 page 翻页。
    @ObservationIgnored private var feedCursor: String?

    private static let fallbackKeywords = ["推荐", "穿搭", "美食", "彩妆", "影视", "职场", "情感", "家居", "游戏", "旅行", "健身"]

    var visibleNotes: [Note] {
        notes.filter { !hidden.contains($0.id) }
    }

    func load(
        _ selection: Selection,
        repository: NoteRepository,
        client: WebViewClient?,
        refreshing: Bool = false
    ) async {
        guard !Task.isCancelled else { return }
        if !refreshing, loadedSelection == selection, failure == nil { return }
        if refreshing, isLoading, activeSelection == selection { return }

        if activeSelection != selection {
            notes = []
            loadedSelection = nil
            hasMore = false
            accountFeedFailure = nil
            nextPage = 2
            feedCursor = nil
        }
        activeSelection = selection
        isLoadingMore = false
        paginationFailure = nil
        let id = UUID()
        requestID = id
        failure = nil
        isLoading = true
        defer {
            if requestID == id { isLoading = false }
        }

        do {
            let result = try await fetch(selection, repository: repository, client: client, refreshing: refreshing)
            guard requestID == id, !Task.isCancelled else { return }
            var seen: Set<String> = []
            notes = result.notes.filter { seen.insert($0.id).inserted }
            loadedSelection = selection
            hasMore = result.hasMore && !notes.isEmpty
            accountFeedFailure = result.accountFeedFailure
            nextPage = 2
            feedCursor = result.cursor
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            failure = BrowseFailure(error, fallback: "暂时无法加载信息流，请重试。")
            if client != nil, failure?.requiresLogin == true { clearUnverifiedFeed() }
        }
    }

    private func clearUnverifiedFeed() {
        notes = []
        loadedSelection = nil
        hasMore = false
        feedCursor = nil
    }

    func sessionExpired() {
        requestID = UUID()
        isLoading = false
        isLoadingMore = false
        clearUnverifiedFeed()
        failure = BrowseFailure(APIError.accountSessionUnavailable, fallback: "请重新登录。")
    }

    func loadMore(_ selection: Selection, repository: NoteRepository, client: WebViewClient? = nil) async {
        guard !Task.isCancelled, loadedSelection == selection, hasMore, !isLoading, !isLoadingMore else { return }
        let id = requestID
        let requestedPage = nextPage
        paginationFailure = nil
        isLoadingMore = true
        defer {
            if requestID == id { isLoadingMore = false }
        }

        do {
            // 推荐频道优先走 cursor 型推荐流；拿不到 cursor 时自动退回 page 翻页。
            let result: NotePage
            if let client, Self.usesCursorFeed(selection) {
                result = try await client.homeFeed(cursor: feedCursor, page: requestedPage)
            } else if let client {
                let name = selection.channel == .following ? "关注" : (selection.channel == .city ? selection.city : selection.topic)
                result = try await client.channelFeed(name: name, page: requestedPage)
            } else if Self.usesCursorFeed(selection) {
                result = try await repository.feedPage(cursor: feedCursor, page: requestedPage)
            } else {
                result = try await repository.searchPage(keyword: selection.topic, page: requestedPage)
            }
            guard requestID == id, !Task.isCancelled else { return }
            var seen = Set(notes.map(\.id))
            let additions = result.notes.filter { seen.insert($0.id).inserted }
            guard !additions.isEmpty else {
                hasMore = false
                return
            }
            notes.append(contentsOf: additions)
            nextPage += 1
            hasMore = result.hasMore
            if let next = result.cursor { feedCursor = next }
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            paginationFailure = BrowseFailure(error, fallback: "暂时无法加载更多内容。")
            if client != nil, paginationFailure?.requiresLogin == true {
                clearUnverifiedFeed()
                failure = paginationFailure
            }
        }
    }

    func loadChannels(client: WebViewClient?, sourceVersion: Int) async {
        guard channelsVersion != sourceVersion else { return }
        let list = await client?.channels() ?? []
        guard !Task.isCancelled else { return }
        channels = client == nil ? Self.fallbackKeywords : ["推荐"] + list.filter { $0 != "推荐" }
        if client == nil || !list.isEmpty { channelsVersion = sourceVersion }
    }

    func hide(_ note: Note) {
        hidden.insert(note.id)
        Haptics.warning()
    }

    /// 只有「发现」首屏走 cursor 型推荐流；关注 / 同城 / 话题搜索仍按 page 翻。
    private static func usesCursorFeed(_ selection: Selection) -> Bool {
        selection.channel == .recommend && selection.topic == "推荐"
    }

    private func fetch(
        _ selection: Selection,
        repository: NoteRepository,
        client: WebViewClient?,
        refreshing: Bool
    ) async throws -> NotePage {
        if let client {
            switch selection.channel {
            case .following:
                return try await client.channelFeed(name: "关注", refreshing: refreshing)
            case .city:
                return try await client.channelFeed(name: selection.city, refreshing: refreshing)
            case .recommend:
                if selection.topic != "推荐" { return try await client.channelFeed(name: selection.topic, refreshing: refreshing) }
                if refreshing { return try await client.refreshFeed() }
                return try await client.homeFeed(cursor: nil, page: 1)
            }
        }

        if selection.topic == "推荐" {
            return try await repository.refreshFeedPage()
        }
        return try await repository.searchPage(keyword: selection.topic, page: 1)
    }
}
