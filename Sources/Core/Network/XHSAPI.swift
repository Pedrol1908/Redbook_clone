import Foundation

/// 数据源抽象：远端（中转服务）与本地 fixture 共用同一接口，
/// M1 期间 UI 全部跑在 fixture 上，避免烧 Token。
protocol XHSAPI {
    func searchNotes(keyword: String, page: Int) async throws -> NotePage
    func noteDetail(id: String) async throws -> NoteDetail
    func comments(noteId: String, cursor: String?) async throws -> CommentPage
    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage
    /// 下拉刷新：默认退化成重新拉首页
    func refreshFeed() async throws -> NotePage
}

extension XHSAPI {
    func refreshFeed() async throws -> NotePage {
        try await searchNotes(keyword: "", page: 1)
    }
}
