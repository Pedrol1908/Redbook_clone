import Foundation

/// 仓储层：网络 + 进程内缓存。UI 只跟它打交道，不直接碰 XHSAPI。
/// 不做磁盘持久化：启动路径上不碰数据库，避免 store 损坏或迁移失败导致一打开就崩。
final class NoteRepository {
    private let api: any XHSAPI
    /// 进程内缓存：翻回首页时先有东西可看，重启即失效
    private var recent: [Note] = []

    init(api: any XHSAPI) {
        self.api = api
    }

    @MainActor
    func search(keyword: String, page: Int) async throws -> [Note] {
        let result = try await api.searchNotes(keyword: keyword, page: page)
        if !result.notes.isEmpty {
            recent = result.notes
        }
        return result.notes
    }

    /// 下拉刷新：走数据源自己的刷新路径（网页数据源会滚动加载更新的内容）
    @MainActor
    func refreshFeed() async throws -> [Note] {
        let result = try await api.refreshFeed()
        if !result.notes.isEmpty {
            recent = result.notes
        }
        return result.notes
    }

    @MainActor
    func detail(id: String) async throws -> NoteDetail {
        try await api.noteDetail(id: id)
    }

    @MainActor
    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        try await api.comments(noteId: noteId, cursor: cursor)
    }

    /// 最近一次成功加载的首页/搜索结果（进程内）
    @MainActor
    func recentNotes() -> [Note] {
        recent
    }
}
