import Foundation
import Observation

@MainActor
@Observable
final class NoteDetailViewModel {
    var detail: NoteDetail?
    var previewComments: [Comment] = []
    var isLoading = false
    var isWorking = false
    private(set) var failure: BrowseFailure?
    private(set) var previewUnavailable = false
    var toastText: String?
    var commentText = ""
    var related: [Note] = []

    private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var requestedNoteID: String?
    @ObservationIgnored private var repositoryID: ObjectIdentifier?
    @ObservationIgnored private var finishedPreview = false

    func load(note: Note, repository: NoteRepository, retrying: Bool = false) async {
        guard !Task.isCancelled else { return }
        let source = ObjectIdentifier(repository)
        let changed = repositoryID != source || requestedNoteID != note.id
        if !changed {
            if retrying, isLoading { return }
            if !retrying, detail != nil, finishedPreview { return }
        } else {
            repositoryID = source
            requestedNoteID = note.id
            detail = nil
            previewComments = []
            related = []
            previewUnavailable = false
            finishedPreview = false
        }

        let id = UUID()
        requestID = id
        isLoading = true
        failure = nil
        defer {
            if requestID == id { isLoading = false }
        }

        if detail == nil {
            do {
                let result = try await repository.detail(id: note.id)
                guard requestID == id, !Task.isCancelled else { return }
                detail = result
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                failure = BrowseFailure(error, fallback: "暂时无法加载帖子详情，请重试。")
                return
            }
        }

        do {
            let page = try await repository.comments(noteId: note.id, cursor: nil)
            guard requestID == id, !Task.isCancelled else { return }
            previewComments = Array(page.comments.prefix(3))
            previewUnavailable = false
            if detail?.commentCount == 0 {
                detail?.commentCount = page.comments.count
            }
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            previewUnavailable = true
        }
        finishedPreview = true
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
        guard !note.isFromPublicFeed else { return }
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
        let id = requestID
        let list = (try? await client.searchFiltered(keyword: tag, sort: "general", onlyVideo: false)) ?? []
        guard requestID == id, !Task.isCancelled else { return }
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
