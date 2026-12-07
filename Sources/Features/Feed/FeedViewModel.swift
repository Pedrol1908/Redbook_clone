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

@Observable
final class FeedViewModel {
    var notes: [Note] = []
    var isLoading = false
    var errorText: String?
    var keyword: String = "推荐"
    var hasLoadedOnce = false
    var channel: FeedChannel = .recommend
    /// 官方首页顶部频道（推荐 / 穿搭 / 美食 …）
    var channels: [String] = []
    var selectedChannel: String = "推荐"
    var scope: ChannelScope = .all
    /// 「不感兴趣」的笔记，本地过滤
    var hidden: Set<String> = []

    static let fallbackKeywords = ["推荐", "穿搭", "美食", "彩妆", "影视", "职场", "情感", "家居", "游戏", "旅行", "健身"]

    var visibleNotes: [Note] {
        notes.filter { !hidden.contains($0.id) }
    }

    func load(repository: NoteRepository, force: Bool = false) async {
        if hasLoadedOnce && !force { return }
        isLoading = true
        errorText = nil
        do {
            notes = try await repository.search(keyword: keyword, page: 1)
            hasLoadedOnce = true
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func refresh(repository: NoteRepository) async {
        guard !isLoading else { return }
        isLoading = true
        errorText = nil
        do {
            var fresh = try await repository.refreshFeed()
            if fresh.isEmpty {
                fresh = try await repository.search(keyword: keyword, page: 1)
            }
            if !fresh.isEmpty {
                notes = fresh
                hasLoadedOnce = true
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    /// 关注流：走官方首页的「关注」频道
    func loadFollowing(client: WebViewClient) async {
        guard !isLoading else { return }
        isLoading = true
        errorText = nil
        do {
            let page = try await client.followingFeed()
            notes = page.notes
            hasLoadedOnce = true
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    /// 同城：官方首页有同城频道就用它，没有就回落推荐
    func loadCity(client: WebViewClient, cityName: String) async {
        guard !isLoading else { return }
        isLoading = true
        errorText = nil
        do {
            let page = try await client.channelFeed(name: cityName)
            notes = page.notes
            hasLoadedOnce = true
        } catch {
            do {
                let page = try await client.channelFeed(name: "同城")
                notes = page.notes
                hasLoadedOnce = true
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }

    func loadChannels(client: WebViewClient? = nil) async {
        var list: [String] = []
        if let client { list = await client.channels() }
        if !list.isEmpty {
            channels = list
        } else if channels.isEmpty {
            channels = Self.fallbackKeywords
        }
    }

    func selectChannel(_ name: String, repository: NoteRepository, client: WebViewClient? = nil) async {
        guard name != selectedChannel else { return }
        selectedChannel = name
        keyword = name
        isLoading = true
        errorText = nil
        do {
            if let client, let page = try? await client.channelFeed(name: name), !page.notes.isEmpty {
                notes = page.notes
            } else {
                notes = try await repository.search(keyword: name, page: 1)
            }
            hasLoadedOnce = true
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func hide(_ note: Note) {
        hidden.insert(note.id)
        Haptics.warning()
    }

    func select(keyword: String, repository: NoteRepository) async {
        guard keyword != self.keyword else { return }
        self.keyword = keyword
        notes = []
        hasLoadedOnce = false
        await load(repository: repository, force: true)
    }
}
