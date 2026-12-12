import Foundation

/// 网页版 JSON 接口端点。
/// 这一组是「网页命名空间」，签名函数就在页面里，不需要越狱、不需要逆 KasaSDK。
/// 来源：官方前端 bundle 里的 62 条 /api/sns/web/ 路径。
enum XHSEndpoints {
    static let homeFeed = "/api/sns/web/v1/homefeed"
    static let searchNotes = "/api/sns/web/v1/search/notes"
    static let noteFeed = "/api/sns/web/v1/feed"
    static let commentPage = "/api/sns/web/v2/comment/page"
    static let commentSubPage = "/api/sns/web/v2/comment/sub/page"
}

/// 原生 JSON 数据源：用页面内签名 + URLSession 直连官方 Web API。
/// 相比 DOM 抓取的好处：返回结构化 JSON，字段完整（含 POI、xsec_token），不受页面改版影响。
/// 相比 App 原生接口的好处：签名就在页面里，不需要越狱设备、不需要逆 KasaSDK。
final class XHSNativeClient: XHSAPI {
    private let baseURL: URL
    private let signer: XHSSigner
    private let cookieProvider: () async -> [HTTPCookie]
    private let session: URLSession

    init(
        baseURL: URL = URL(string: "https://edith.xiaohongshu.com")!,
        signer: XHSSigner,
        configuration: URLSessionConfiguration = .ephemeral,
        cookieProvider: @escaping () async -> [HTTPCookie]
    ) {
        self.baseURL = baseURL
        self.signer = signer
        self.cookieProvider = cookieProvider
        self.session = NativeSession.makeSession(configuration: configuration)
    }

    var signerSummary: String { signer.summary }

    // MARK: - XHSAPI

    /// 首页推荐流：首屏 cursor 传 nil，翻页把上一页返回的 cursor_score 原样带回。
    /// 网页端固定 refresh_type = 1，翻页只靠 cursor_score + note_index 推进。
    static func homeFeedPayload(cursor: String?, page: Int) -> [String: Any] {
        [
            "cursor_score": cursor ?? "",
            "num": 20,
            "refresh_type": 1,
            "note_index": max(page - 1, 0) * 20,
            "unread_begin_note_id": "",
            "unread_end_note_id": "",
            "unread_note_count": 0,
            "category": "homefeed_recommend",
            "search_key": "",
            "need_num": 20,
            "image_formats": ["jpg", "webp", "avif"],
            "need_filter_image": false
        ]
    }

    func homeFeed(cursor: String?, page: Int) async throws -> NotePage {
        let json = try await post(path: XHSEndpoints.homeFeed, payload: Self.homeFeedPayload(cursor: cursor, page: page))
        let data = json.first("data") ?? json
        guard let items = data.first("items")?.arrayValue else { throw APIError.decoding("账号推荐列表缺失") }
        let notes = try Self.decodeNotes(items)
        let next = data.first("cursor_score", "cursorScore")?.stringValue ?? ""
        let hasMore = !notes.isEmpty && !next.isEmpty && next != cursor && data.first("has_more", "hasMore")?.boolValue != false
        return NotePage(notes: notes, page: page, hasMore: hasMore, cursor: hasMore ? next : nil)
    }

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        // 首页走 cursor 版实现，别再借用"关键词为空的搜索"
        if keyword.isEmpty || keyword == "推荐" {
            return try await homeFeed(cursor: nil, page: page)
        }
        let path = XHSEndpoints.searchNotes
        let payload: [String: Any] = [
            "num": 20,
            "image_formats": ["jpg", "webp", "avif"],
            "keyword": keyword,
            "page": page,
            "page_size": 20,
            "search_id": UUID().uuidString,
            "sort": "general",
            "note_type": 0
        ]

        let json = try await post(path: path, payload: payload)
        let data = json.first("data") ?? json
        guard let items = data.first("items", "feeds", "notes")?.arrayValue else {
            throw APIError.decoding("笔记列表缺失")
        }
        let notes = try Self.decodeNotes(items)
        let hasMore = data.first("has_more", "hasMore")?.boolValue ?? !notes.isEmpty
        return NotePage(notes: notes, page: page, hasMore: hasMore && !notes.isEmpty)
    }

    static func decodeNote(_ item: JSONValue) -> Note? {
        let card = item.first("note_card", "noteCard")
        return card.flatMap(Note.init(json:)) ?? Note(json: item)
    }

    private static func decodeNotes(_ items: [JSONValue]) throws -> [Note] {
        let notes = items.compactMap { item -> Note? in
            guard let note = decodeNote(item) else { return nil }
            // 推荐和搜索返回的详情凭据都挂在外层，笔记 ID 可能只在内层。
            if let token = item.first("xsec_token", "xsecToken")?.stringValue {
                NoteTokenStore.shared.set(token, for: note.id)
            }
            return note
        }
        if !items.isEmpty, notes.isEmpty { throw APIError.decoding("笔记列表格式无法读取") }
        return notes
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        var payload: [String: Any] = [
            "source_note_id": id,
            "image_formats": ["jpg", "webp", "avif"],
            "extra": ["need_body_topic": 1]
        ]
        if let token = NoteTokenStore.shared.token(for: id), !token.isEmpty {
            payload["xsec_token"] = token
            payload["xsec_source"] = "pc_feed"
        }
        let json = try await post(path: XHSEndpoints.noteFeed, payload: payload)
        let data = json.first("data") ?? json
        let items = data.first("items")?.arrayValue ?? []
        let card = items.first?.first("note_card", "noteCard") ?? items.first ?? data
        guard let detail = NoteDetail(json: card) else {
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
        return CommentPage(comments: comments, cursor: next, hasMore: next != nil && !next!.isEmpty)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        let json = try await post(path: XHSEndpoints.commentSubPage, payload: [
            "note_id": noteId,
            "comment_id": commentId,
            "cursor": cursor ?? "",
            "image_formats": ["jpg", "webp", "avif"]
        ])
        let data = json.first("data") ?? json
        let list = data.first("comments", "list")?.arrayValue ?? []
        return CommentPage(comments: list.compactMap(Comment.init(json:)), cursor: nil, hasMore: false)
    }

    // MARK: - 请求

    private func post(path: String, payload: [String: Any]) async throws -> JSONValue {
        try await send(path: path, method: "POST", payload: payload)
    }

    private func send(path: String, method: String, payload: [String: Any]?) async throws -> JSONValue {
        let cookies = await cookieProvider()
        guard NativeSession.webSession(in: cookies) != nil else { throw APIError.accountSessionUnavailable }
        var request = try await NativeSession.request(
            baseURL: baseURL, path: path, method: method, body: payload, cookies: cookies, signer: signer
        )
        request.setValue("https://www.xiaohongshu.com/explore", forHTTPHeaderField: "Referer")

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode) }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw APIError.decoding("原生接口返回不是 JSON")
        }
        if let businessCode = json.first("code")?.intValue, businessCode != 0 {
            throw APIError.business(code: businessCode, message: nil)
        }
        return json
    }
}
