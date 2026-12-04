import Foundation
import SwiftData

/// 仓储层：网络 + 缓存。UI 只跟它打交道，不直接碰 XHSAPI。
/// init 保持 nonisolated（便于在依赖容器里构造），只有读写 SwiftData 的方法标注 @MainActor。
final class NoteRepository {
    private let api: any XHSAPI
    private let persistence: Persistence

    init(api: any XHSAPI, persistence: Persistence) {
        self.api = api
        self.persistence = persistence
    }

    @MainActor
    func search(keyword: String, page: Int) async throws -> [Note] {
        let result = try await api.searchNotes(keyword: keyword, page: page)
        cache(result.notes)
        return result.notes
    }

    @MainActor
    func detail(id: String) async throws -> NoteDetail {
        try await api.noteDetail(id: id)
    }

    @MainActor
    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        try await api.comments(noteId: noteId, cursor: cursor)
    }

    @MainActor
    func cachedNotes(limit: Int = 60) -> [Note] {
        let descriptor = FetchDescriptor<CachedNote>(
            sortBy: [SortDescriptor(\.cachedAt, order: .reverse)]
        )
        var d = descriptor
        d.fetchLimit = limit
        let rows = (try? persistence.container.mainContext.fetch(d)) ?? []
        return rows.map(\.asNote)
    }

    @MainActor
    private func cache(_ notes: [Note]) {
        let context = persistence.container.mainContext
        for note in notes {
            let id = note.id
            let existing = try? context.fetch(FetchDescriptor<CachedNote>(predicate: #Predicate { $0.id == id }))
            if let row = existing?.first {
                row.title = note.title
                row.likeCount = note.likeCount
                row.authorAvatarURLString = note.authorAvatarURL?.absoluteString
                row.cachedAt = Date()
            } else {
                context.insert(CachedNote(note: note))
            }
        }
        try? context.save()
    }
}
