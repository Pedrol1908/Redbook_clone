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
    /// 首页推荐流。cursor 为上一页返回的 cursor_score，首屏传 nil。
    func homeFeed(cursor: String?, page: Int) async throws -> NotePage
}

extension XHSAPI {
    func refreshFeed() async throws -> NotePage {
        try await homeFeed(cursor: nil, page: 1)
    }

    /// 默认实现：不支持 cursor 的数据源退化成"关键词为空的搜索"。
    /// Fixture / 中转服务走这条，UI 不用改。
    func homeFeed(cursor: String?, page: Int) async throws -> NotePage {
        try await searchNotes(keyword: "", page: page)
    }
}
