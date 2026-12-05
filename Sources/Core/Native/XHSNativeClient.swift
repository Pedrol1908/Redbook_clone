import Foundation

/// 原生接口端点表。
/// 路径来自逆向产物（Docs/native-api-map.md，845 条里的关键几条），
/// 参数结构需要在抓包后按实际请求补齐——所以集中放这里，改一处就够。
enum XHSEndpoints {
    static let homeFeed = "/api/sns/v6/homefeed"
    static let searchNotes = "/api/sns/v10/search/notes"
    static let searchUsers = "/api/sns/v1/search/user"
    static let noteDetail = "/api/sns/v1/note/detail"
    static let commentPage = "/api/sns/v2/comment/page"
    static let noteLike = "/api/sns/v1/note/like"
    static let noteCollect = "/api/sns/v1/note/collect"
    static let userFollow = "/api/sns/v1/user/follow"
    static let commentPost = "/api/sns/web/v1/comment/post"
}

/// 原生 API 数据源。
/// 现在只是骨架：签名由 XHSSigner 提供，参数结构等抓包确认后补齐。
/// 默认不启用（AppSettings.useNativeAPI = false），不影响现有网页数据源。
final class XHSNativeClient: XHSAPI {
    private let baseURL: URL
    private let signer: XHSSigner
    private let cookieProvider: () async -> [HTTPCookie]
    private let session: URLSession

    init(baseURL: URL, signer: XHSSigner, cookieProvider: @escaping () async -> [HTTPCookie]) {
        self.baseURL = baseURL
        self.signer = signer
        self.cookieProvider = cookieProvider
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config)
    }

    var signerSummary: String { signer.summary }

    // MARK: - XHSAPI

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        let useFeed = keyword.isEmpty || keyword == "推荐"
        let path = useFeed ? XHSEndpoints.homeFeed : XHSEndpoints.searchNotes
        var payload: [String: Any] = [
            "cursor_score": "",
            "num": 20,
            "refresh_type": page > 1 ? 2 : 1,
            "note_index": (page - 1) * 20
        ]
        if !useFeed {
            payload["keyword"] = keyword
            payload["page"] = page
            payload["page_size"] = 20
            payload["search_id"] = UUID().uuidString
        }
        let json = try await post(path: path, payload: payload)
        let items = json.first("data")?.first("items", "notes", "list")?.arrayValue ?? []
        let notes = items.compactMap { item -> Note? in
            let card = item.first("note_card", "noteCard") ?? item
            return Note(json: card)
        }
        guard !notes.isEmpty else {
            throw APIError.decoding("原生接口没有返回笔记（签名或参数不对）")
        }
        return NotePage(notes: notes, page: page, hasMore: true)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        let json = try await post(path: XHSEndpoints.noteDetail, payload: [
            "note_id": id,
            "xsec_token": NoteTokenStore.shared.token(for: id) ?? "",
            "xsec_source": "pc_feed"
        ])
        guard let detail = NoteDetail(json: json.first("data") ?? json) else {
            throw APIError.decoding("详情解析失败")
        }
        return detail
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        let json = try await post(path: XHSEndpoints.commentPage, payload: [
            "note_id": noteId,
            "cursor": cursor ?? "",
            "top_comment_id": "",
            "image_formats": ["jpg", "webp", "avif"]
        ])
        let data = json.first("data") ?? json
        let list = data.first("comments", "list")?.arrayValue ?? []
        let comments = list.compactMap(Comment.init(json:))
        let next = data.first("cursor")?.stringValue
        return CommentPage(comments: comments, cursor: next, hasMore: next != nil)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        let json = try await post(path: XHSEndpoints.commentPage, payload: [
            "note_id": noteId,
            "comment_id": commentId,
            "cursor": cursor ?? ""
        ])
        let data = json.first("data") ?? json
        let list = data.first("comments", "list")?.arrayValue ?? []
        return CommentPage(comments: list.compactMap(Comment.init(json:)), cursor: nil, hasMore: false)
    }

    // MARK: - 请求

    private func post(path: String, payload: [String: Any]) async throws -> JSONValue {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.badURL }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let context = XHSSignContext(path: path, method: "POST", body: body)
        let signed = try await signer.headers(for: context)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.xiaohongshu.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.xiaohongshu.com/", forHTTPHeaderField: "Referer")

        for (key, value) in signed {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let cookies = await cookieProvider()
        let cookieHeader = cookies.map { $0.name + "=" + $0.value }.joined(separator: "; ")
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.http(http.statusCode)
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw APIError.decoding("原生接口返回不是 JSON")
        }
        if let code = json.first("code")?.intValue, code != 0 {
            throw APIError.business(code: code, message: json.first("msg", "message")?.stringValue)
        }
        return json
    }
}
