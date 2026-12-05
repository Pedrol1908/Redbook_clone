import Foundation

/// UI 冒烟测试用：详情带一条视频地址，把播放器这条路径也跑到。
struct VideoFixtureClient: XHSAPI {
    private let base = FixtureClient()

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        try await base.searchNotes(keyword: keyword, page: page)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        var detail = try await base.noteDetail(id: id)
        detail.videoURL = URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4")
        detail.videoBackupURLs = []
        return detail
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        try await base.comments(noteId: noteId, cursor: cursor)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        try await base.replies(noteId: noteId, commentId: commentId, cursor: cursor)
    }
}
