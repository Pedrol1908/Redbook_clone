import Foundation

/// 远端实现：所有请求打到自己的中转服务，由中转服务附加 JustOneAPI Token。
struct XHSClient: XHSAPI {
    let transport: HTTPTransport
    let tokenProvider: TokenProviding

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        let data = try await get(.searchNotes(keyword: keyword, page: page))
        let envelope = APIEnvelope(json: try decode(data))
        try validate(envelope)
        let items = envelope.data.first("items", "notes", "list", "data")?.arrayValue ?? []
        let notes = items.compactMap(Note.init(json:))
        let hasMore = envelope.data.first("has_more", "hasMore")?.boolValue ?? !notes.isEmpty
        return NotePage(notes: notes, page: page, hasMore: hasMore && !notes.isEmpty)
    }

    func refreshFeed() async throws -> NotePage {
        try await searchNotes(keyword: "推荐", page: 1)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        let data = try await get(.noteDetail(noteId: id))
        let envelope = APIEnvelope(json: try decode(data))
        try validate(envelope)
        guard let detail = NoteDetail(json: envelope.data) else {
            throw APIError.decoding("note detail missing id")
        }
        return detail
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        let data = try await get(.noteComments(noteId: noteId, cursor: cursor))
        let envelope = APIEnvelope(json: try decode(data))
        try validate(envelope)
        return makeCommentPage(envelope.data)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        let data = try await get(.noteSubComments(noteId: noteId, commentId: commentId, cursor: cursor))
        let envelope = APIEnvelope(json: try decode(data))
        try validate(envelope)
        return makeCommentPage(envelope.data)
    }

    // MARK: - Private

    private func get(_ endpoint: Endpoint) async throws -> Data {
        guard let url = endpoint.url(base: tokenProvider.baseURL) else { throw APIError.badURL }
        var headers: [String: String] = [:]
        if let appKey = tokenProvider.appKey { headers["x-app-key"] = appKey }
        return try await transport.get(url, headers: headers)
    }

    private func decode(_ data: Data) throws -> JSONValue {
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func validate(_ envelope: APIEnvelope) throws {
        guard envelope.isSuccess else {
            throw APIError.business(code: envelope.code, message: envelope.message)
        }
    }

    private func makeCommentPage(_ data: JSONValue) -> CommentPage {
        let items = data.first("comments", "items", "list", "data")?.arrayValue ?? []
        let comments = items.compactMap(Comment.init(json:))
        let cursor = data.first("cursor", "nextCursor", "next_cursor")?.stringValue
        let hasMore = data.first("hasMore", "has_more")?.intValue.map { $0 != 0 } ?? (cursor != nil)
        return CommentPage(comments: comments, cursor: cursor, hasMore: hasMore)
    }
}
