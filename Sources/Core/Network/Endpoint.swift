import Foundation

/// 四个只读接口（对应 justoneapi-labs/xiaohongshu-api）。
enum Endpoint {
    case searchNotes(keyword: String, page: Int)
    case noteDetail(noteId: String)
    case noteComments(noteId: String, cursor: String?)
    case noteSubComments(noteId: String, commentId: String, cursor: String?)

    var path: String {
        switch self {
        case .searchNotes: return "/api/xiaohongshu/search-note/v4"
        case .noteDetail: return "/api/xiaohongshu/get-note-detail/v6"
        case .noteComments: return "/api/xiaohongshu/get-note-comment/v4"
        case .noteSubComments: return "/api/xiaohongshu/get-note-sub-comment/v2"
        }
    }

    var query: [String: String] {
        switch self {
        case .searchNotes(let keyword, let page):
            return ["keyword": keyword, "page": String(page)]
        case .noteDetail(let noteId):
            return ["noteId": noteId]
        case .noteComments(let noteId, let cursor):
            var q = ["noteId": noteId]
            if let cursor { q["cursor"] = cursor }
            return q
        case .noteSubComments(let noteId, let commentId, let cursor):
            var q = ["noteId": noteId, "commentId": commentId]
            if let cursor { q["cursor"] = cursor }
            return q
        }
    }

    func url(base: URL) -> URL? {
        guard var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { return nil }
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return comps.url
    }
}
