import Foundation
import Observation

enum CommentSort: String, CaseIterable, Hashable {
    case hot, latest

    var title: String {
        switch self {
        case .hot: return "最热"
        case .latest: return "最新"
        }
    }
}

@Observable
final class CommentsViewModel {
    var comments: [Comment] = []
    var cursor: String?
    var hasMore = false
    var isLoading = false
    var errorText: String?
    var sort: CommentSort = .hot
    var expanded: Set<String> = []
    var liking: Set<String> = []

    /// 排序只影响展示顺序，不重新请求
    var sorted: [Comment] {
        switch sort {
        case .hot:
            return comments.sorted { $0.likeCount > $1.likeCount }
        case .latest:
            return comments.sorted { $0.sortKey > $1.sortKey }
        }
    }

    func loadFirst(noteId: String, repository: NoteRepository) async {
        guard comments.isEmpty else { return }
        await load(noteId: noteId, repository: repository, reset: true)
    }

    func loadMore(noteId: String, repository: NoteRepository) async {
        guard hasMore, !isLoading else { return }
        await load(noteId: noteId, repository: repository, reset: false)
    }

    func toggleExpand(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        Haptics.selection()
    }

    /// 评论点赞：点官方页面该条评论的 like 按钮
    func toggleLike(_ comment: Comment, client: WebViewClient) async {
        guard !liking.contains(comment.id) else { return }
        liking.insert(comment.id)
        Haptics.tap()
        let ok = await client.toggleCommentLike(commentId: comment.id)
        if ok, let index = comments.firstIndex(where: { $0.id == comment.id }) {
            comments[index].isLiked.toggle()
            comments[index].likeCount += comments[index].isLiked ? 1 : -1
            if comments[index].likeCount < 0 { comments[index].likeCount = 0 }
        }
        liking.remove(comment.id)
    }

    private func load(noteId: String, repository: NoteRepository, reset: Bool) async {
        isLoading = true
        errorText = nil
        do {
            let page = try await repository.comments(noteId: noteId, cursor: reset ? nil : cursor)
            comments = reset ? page.comments : comments + page.comments
            cursor = page.cursor
            hasMore = page.hasMore && page.cursor != nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}
