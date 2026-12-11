import Foundation

/// 仓储层为界面提供笔记、推荐与评论的读取接口。
final class NoteRepository {
    private let api: any XHSAPI

    init(api: any XHSAPI) {
        self.api = api
    }

    @MainActor
    func search(keyword: String, page: Int) async throws -> [Note] {
        try await searchPage(keyword: keyword, page: page).notes
    }

    @MainActor
    func searchPage(keyword: String, page: Int) async throws -> NotePage {
        try await api.searchNotes(keyword: keyword, page: page)
    }

    @MainActor
    func refreshFeedPage() async throws -> NotePage {
        try await api.refreshFeed()
    }

    /// 首页翻页：cursor 传上一页的 cursor_score，首屏传 nil。
    @MainActor
    func feedPage(cursor: String?, page: Int) async throws -> NotePage {
        try await api.homeFeed(cursor: cursor, page: page)
    }

    @MainActor
    func detail(id: String) async throws -> NoteDetail {
        try await api.noteDetail(id: id)
    }

    @MainActor
    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        try await api.comments(noteId: noteId, cursor: cursor)
    }
}
