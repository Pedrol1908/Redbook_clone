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

@MainActor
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
    var replyingTo: Comment?
    var replyText = ""
    var isSendingReply = false

    var sorted: [Comment] {
        switch sort {
        case .hot:
            return comments.sorted { $0.likeCount > $1.likeCount }
        case .latest:
            return comments.sorted { $0.sortKey > $1.sortKey }
        }
    }

    func loadFirst(noteId: String, repository: NoteRepository) async {
        guard !isLoading else { return }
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

    func beginReply(_ comment: Comment) {
        replyingTo = comment
        replyText = ""
        Haptics.tap()
    }

    func cancelReply() {
        replyingTo = nil
        replyText = ""
    }

    /// 回复楼中楼：点官方该评论的「回复」再填内容发送
    func sendReply(noteId: String, repository: NoteRepository, client: WebViewClient) async {
        guard let target = replyingTo else { return }
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSendingReply else { return }
        isSendingReply = true
        Haptics.tap()
        let ok = await client.replyToComment(noteId: noteId, commentId: target.id, text: text)
        if ok {
            Haptics.success()
            replyText = ""
            replyingTo = nil
            expanded.insert(target.id)
            await loadFirst(noteId: noteId, repository: repository)
        } else {
            Haptics.warning()
            errorText = "未确认回复，请刷新查看后再试，避免重复发送。"
        }
        isSendingReply = false
    }

    func toggleLike(_ comment: Comment, noteId: String, client: WebViewClient) async {
        guard !liking.contains(comment.id) else { return }
        liking.insert(comment.id)
        Haptics.tap()
        let ok = await client.toggleCommentLike(noteId: noteId, commentId: comment.id)
        if ok, let index = comments.firstIndex(where: { $0.id == comment.id }) {
            comments[index].isLiked.toggle()
            comments[index].likeCount += comments[index].isLiked ? 1 : -1
            if comments[index].likeCount < 0 { comments[index].likeCount = 0 }
        }
        if !ok { errorText = "未确认点赞状态，请刷新评论后查看。" }
        liking.remove(comment.id)
    }

    func merge(_ page: CommentPage, reset: Bool) {
        let previous = reset ? nil : cursor
        if reset { comments.removeAll() }
        var seen = Set(comments.map(\.id))
        let added = page.comments.filter { seen.insert($0.id).inserted }
        comments.append(contentsOf: added)
        hasMore = page.hasMore && !added.isEmpty && page.cursor?.isEmpty == false && page.cursor != previous
        cursor = hasMore ? page.cursor : nil
    }

    private func load(noteId: String, repository: NoteRepository, reset: Bool) async {
        isLoading = true
        errorText = nil
        do {
            let page = try await repository.comments(noteId: noteId, cursor: reset ? nil : cursor)
            try Task.checkCancellation()
            merge(page, reset: reset)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}
