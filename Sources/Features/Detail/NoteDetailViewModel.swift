import Foundation
import Observation

@Observable
final class NoteDetailViewModel {
    var detail: NoteDetail?
    var previewComments: [Comment] = []
    var isLoading = false
    var isWorking = false
    var errorText: String?
    var toastText: String?
    var commentText = ""
    var related: [Note] = []

    private var toastTask: Task<Void, Never>?

    func load(note: Note, repository: NoteRepository) async {
        guard detail == nil else { return }
        isLoading = true
        errorText = nil
        do {
            async let detailTask = repository.detail(id: note.id)
            async let commentsTask = repository.comments(noteId: note.id, cursor: nil)
            detail = try await detailTask
            previewComments = Array(try await commentsTask.comments.prefix(3))
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    /// 失败后重试：把 detail 清掉重新拉
    func reload(note: Note, repository: NoteRepository) async {
        detail = nil
        previewComments = []
        await load(note: note, repository: repository)
    }

    func toggleLike(noteId: String, client: WebViewClient) async {
        await run {
            let state = try await client.toggleLike(noteId: noteId)
            apply(state)
            showToast(state.isLiked ? "已点赞" : "已取消点赞")
        }
    }

    func toggleCollect(noteId: String, client: WebViewClient) async {
        await run {
            let state = try await client.toggleCollect(noteId: noteId)
            apply(state)
            showToast(state.isCollected ? "已收藏" : "已取消收藏")
        }
    }

    func toggleFollow(authorId: String, client: WebViewClient) async {
        await run {
            let followed = try await client.toggleFollow(userId: authorId)
            detail?.isFollowed = followed
            showToast(followed ? "已关注" : "已取消关注")
        }
    }

    func sendComment(note: Note, repository: NoteRepository, client: WebViewClient) async {
        let text = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        await run {
            _ = try await client.postComment(noteId: note.id, text: text)
            commentText = ""
            showToast("评论已发布")
            let page = try await repository.comments(noteId: note.id, cursor: nil)
            previewComments = Array(page.comments.prefix(3))
            if let current = detail?.commentCount {
                detail?.commentCount = max(current, page.comments.count)
            }
        }
    }

    private func apply(_ state: InteractionState) {
        detail?.isLiked = state.isLiked
        detail?.isCollected = state.isCollected
        detail?.likeCount = state.likeCount
        detail?.collectCount = state.collectCount
        detail?.commentCount = state.commentCount
    }

    /// 记录本地互动（赞过 / 收藏列表用）
    func syncLocalLog(note: Note, detail: NoteDetail) {
        if detail.isLiked {
            InteractionLog.shared.record(note, kind: .liked)
        } else {
            InteractionLog.shared.remove(note.id, kind: .liked)
        }
        if detail.isCollected {
            InteractionLog.shared.record(note, kind: .collected)
        } else {
            InteractionLog.shared.remove(note.id, kind: .collected)
        }
    }

    /// 相关推荐：用第一篇话题去搜同类笔记
    func loadRelated(note: Note, detail: NoteDetail, client: WebViewClient) async {
        guard related.isEmpty else { return }
        guard let tag = detail.tags.first, !tag.isEmpty else { return }
        let list = (try? await client.searchFiltered(keyword: tag, sort: "general", onlyVideo: false)) ?? []
        related = Array(list.filter { $0.id != note.id }.prefix(6))
    }

    private func run(_ work: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        do {
            try await work()
        } catch {
            showToast((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        isWorking = false
    }

    private func showToast(_ text: String) {
        toastText = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.toastText = nil }
        }
    }
}
