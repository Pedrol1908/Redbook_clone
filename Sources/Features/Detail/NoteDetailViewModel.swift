import Foundation
import Observation

@Observable
final class NoteDetailViewModel {
    var detail: NoteDetail?
    var previewComments: [Comment] = []
    var isLoading = false
    var errorText: String?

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
}
