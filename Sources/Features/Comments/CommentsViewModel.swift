import Foundation
import Observation

@Observable
final class CommentsViewModel {
    var comments: [Comment] = []
    var cursor: String?
    var hasMore = false
    var isLoading = false
    var errorText: String?

    func loadFirst(noteId: String, repository: NoteRepository) async {
        guard comments.isEmpty else { return }
        await load(noteId: noteId, repository: repository, reset: true)
    }

    func loadMore(noteId: String, repository: NoteRepository) async {
        guard hasMore, !isLoading else { return }
        await load(noteId: noteId, repository: repository, reset: false)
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
