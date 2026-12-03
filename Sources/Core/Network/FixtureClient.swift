import Foundation

/// 本地 fixture 实现：读 Resources/Fixtures/*.json，结构与真实响应一致。
/// 好处：UI 开发、截图、单元测试都不消耗接口额度。
struct FixtureClient: XHSAPI {
    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        let json = try load("search")
        let envelope = APIEnvelope(json: json)
        let items = envelope.data.first("items", "notes", "list", "data")?.arrayValue ?? []
        let notes = items.compactMap(Note.init(json:))
        return NotePage(notes: notes, page: page, hasMore: page < 2)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        let json = try load("detail")
        let envelope = APIEnvelope(json: json)
        guard let detail = NoteDetail(json: envelope.data) else {
            throw APIError.decoding("fixture detail invalid")
        }
        return detail
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        let json = try load("comments")
        let envelope = APIEnvelope(json: json)
        let items = envelope.data.first("comments", "items", "list", "data")?.arrayValue ?? []
        return CommentPage(comments: items.compactMap(Comment.init(json:)), cursor: nil, hasMore: false)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        try await comments(noteId: noteId, cursor: cursor)
    }

    private func load(_ name: String) throws -> JSONValue {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.main.url(forResource: name, withExtension: "json") else {
            throw APIError.decoding("fixture \(name).json missing")
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}
