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

enum ChannelScope: String, CaseIterable, Hashable {
    case all, nearby

    var title: String {
        switch self {
        case .all: return "全城"
        case .nearby: return "附近"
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
    private(set) var requiresAccountLogin = false
    private(set) var isLoadingMore = false
    private(set) var paginationFailure: BrowseFailure?
    var channel: FeedChannel = .recommend
    var selectedChannel = "推荐"
    var scope: ChannelScope = .all
    private(set) var channels: [String] = []
    private var hidden: Set<String> = []

    @ObservationIgnored private var activeSelection: Selection?
    @ObservationIgnored private var loadedSelection: Selection?
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var channelsVersion: Int?
    @ObservationIgnored private var nextPage = 2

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
            requiresAccountLogin = false
            nextPage = 2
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
            hasMore = client == nil && result.hasMore && !notes.isEmpty
            requiresAccountLogin = result.requiresAccountLogin
            nextPage = 2
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            failure = BrowseFailure(error, fallback: "暂时无法加载信息流，请重试。")
        }
    }

    func loadMore(_ selection: Selection, repository: NoteRepository) async {
        guard !Task.isCancelled, loadedSelection == selection, hasMore, !isLoading, !isLoadingMore else { return }
        let id = requestID
        let requestedPage = nextPage
        paginationFailure = nil
        isLoadingMore = true
        defer {
            if requestID == id { isLoadingMore = false }
        }

        do {
            let result = try await repository.searchPage(keyword: selection.topic, page: requestedPage)
            guard requestID == id, !Task.isCancelled else { return }
            var seen = Set(notes.map(\.id))
            let additions = result.notes.filter { seen.insert($0.id).inserted }
            guard result.page == requestedPage, !additions.isEmpty else {
                hasMore = false
                return
            }
            notes.append(contentsOf: additions)
            nextPage += 1
            hasMore = result.hasMore
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            paginationFailure = BrowseFailure(error, fallback: "暂时无法加载更多内容。")
        }
    }

    func loadChannels(client: WebViewClient?, sourceVersion: Int) async {
        guard channelsVersion != sourceVersion else { return }
        let list = await client?.channels() ?? []
        guard !Task.isCancelled else { return }
        channels = list.isEmpty ? Self.fallbackKeywords : list
        channelsVersion = sourceVersion
    }

    func hide(_ note: Note) {
        hidden.insert(note.id)
        Haptics.warning()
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
                return try await client.followingFeed()
            case .city:
                return try await client.channelFeed(name: selection.city)
            case .recommend:
                if selection.topic != "推荐" {
                    let page = try await client.channelFeed(name: selection.topic)
                    if !page.notes.isEmpty { return page }
                }
            }
        }

        if selection.topic == "推荐", client == nil || refreshing {
            return try await repository.refreshFeedPage()
        }
        return try await repository.searchPage(keyword: selection.topic, page: 1)
    }
}
