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
    static let commentPost = "/api/sns/web/v1/comment/post"
    static let noteLike = "/api/sns/web/v1/note/like"
    static let noteCollect = "/api/sns/web/v1/note/collect"
    static let userPosted = "/api/sns/web/v1/user_posted"
    static let youLikes = "/api/sns/web/v1/you/likes"
    static let youConnections = "/api/sns/web/v1/you/connections"
    static let unreadCount = "/api/sns/web/unread_count"
    static let searchTrending = "/api/sns/web/v1/search/trending/query"
}

/// 原生 JSON 数据源：用页面内签名 + URLSession 直连官方 Web API。
/// 相比 DOM 抓取的好处：返回结构化 JSON，字段完整（含 POI、xsec_token），不受页面改版影响。
/// 相比 App 原生接口的好处：签名就在页面里，不需要越狱设备、不需要逆 KasaSDK。
final class XHSNativeClient: XHSAPI {
    private let baseURL: URL
    private let signer: XHSSigner
    private let cookieProvider: () async -> [HTTPCookie]
    private let session: URLSession
    /// 最近一次失败原因，设置页自检会读
    private(set) static var lastError: String = ""

    init(baseURL: URL = URL(string: "https://edith.xiaohongshu.com")!, signer: XHSSigner, cookieProvider: @escaping () async -> [HTTPCookie]) {
        self.baseURL = baseURL
        self.signer = signer
        self.cookieProvider = cookieProvider
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    var signerSummary: String { signer.summary }

    // MARK: - XHSAPI

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        let useFeed = keyword.isEmpty || keyword == "推荐"
        let path = useFeed ? XHSEndpoints.homeFeed : XHSEndpoints.searchNotes
        var payload: [String: Any] = [
            "num": 20,
            "image_formats": ["jpg", "webp", "avif"]
        ]
        if useFeed {
            payload["cursor_score"] = ""
            payload["refresh_type"] = page > 1 ? 2 : 1
            payload["note_index"] = (page - 1) * 20
            payload["unread_begin_note_id"] = ""
            payload["unread_end_note_id"] = ""
            payload["unread_note_count"] = 0
            payload["category"] = "homefeed_recommend"
            payload["search_key"] = ""
            payload["need_num"] = 20
            payload["need_filter_image"] = false
        } else {
            payload["keyword"] = keyword
            payload["page"] = page
            payload["page_size"] = 20
            payload["search_id"] = UUID().uuidString
            payload["sort"] = "general"
            payload["note_type"] = 0
        }

        let json = try await post(path: path, payload: payload)
        let data = json.first("data") ?? json
        let items = data.first("items", "feeds", "notes")?.arrayValue ?? []
        let notes = items.compactMap { item -> Note? in
            let card = item.first("note_card", "noteCard") ?? item
            return Note(json: card)
        }
        guard !notes.isEmpty else {
            throw APIError.decoding("原生接口没返回笔记：\(Self.lastError)")
        }
        // 顺手记录 xsec_token，详情页要用
        for item in items {
            let card = item.first("note_card", "noteCard") ?? item
            if let id = card.first("note_id", "noteId", "id")?.stringValue,
               let token = item.first("xsec_token", "xsecToken")?.stringValue {
                NoteTokenStore.shared.set(token, for: id)
            }
        }
        return NotePage(notes: notes, page: page, hasMore: true)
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
            throw APIError.decoding("详情解析失败：\(Self.lastError)")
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

    // MARK: - 扩展读取（设置页自检 / 后续功能用）

    func unreadCount() async throws -> Int {
        let json = try await get(path: XHSEndpoints.unreadCount)
        return json.first("data")?.first("unread_count", "unreadCount")?.intValue ?? 0
    }

    func likedNotes(cursor: String?) async throws -> [Note] {
        let json = try await post(path: XHSEndpoints.youLikes, payload: [
            "cursor": cursor ?? "",
            "num": 20
        ])
        let items = (json.first("data") ?? json).first("notes", "items")?.arrayValue ?? []
        return items.compactMap { Note(json: $0.first("note_card", "noteCard") ?? $0) }
    }

    // MARK: - 请求

    private func get(path: String) async throws -> JSONValue {
        try await send(path: path, method: "GET", payload: nil)
    }

    private func post(path: String, payload: [String: Any]) async throws -> JSONValue {
        try await send(path: path, method: "POST", payload: payload)
    }

    private func send(path: String, method: String, payload: [String: Any]?) async throws -> JSONValue {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.badURL }
        let bodyData: Data?
        if let payload {
            bodyData = try JSONSerialization.data(withJSONObject: payload, options: [])
        } else {
            bodyData = nil
        }
        let bodyString = bodyData.flatMap { String(data: $0, encoding: .utf8) } ?? ""

        let signed = try await signer.headers(for: XHSSignContext(path: path, method: method, body: bodyData))

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = bodyData
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.xiaohongshu.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.xiaohongshu.com/explore", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")

        for (key, value) in signed {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // Cookie 始终带上（登录态 + a1/webId）；x-s-common 只在签名结果缺失时从 cookie 补
        let cookies = await cookieProvider()
        if request.value(forHTTPHeaderField: "x-s-common") == nil,
           request.value(forHTTPHeaderField: "X-s-common") == nil {
            if let common = cookies.first(where: { $0.name == "x-s-common" })?.value {
                request.setValue(common, forHTTPHeaderField: "x-s-common")
            }
        }
        let cookieHeader = cookies.map { $0.name + "=" + $0.value }.joined(separator: "; ")
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        if code >= 400 {
            // 406 基本等于「请求没带 a1 / 风控拒绝」，把 cookie 名与响应体一起带出来
            let names = cookies.map { $0.name }.sorted().joined(separator: ",")
            let detail = text.isEmpty ? "空响应" : String(text.prefix(200))
            Self.lastError = "HTTP \(code) cookie=\(names) body=\(detail)"
            throw APIError.business(code: code, message: "HTTP \(code)：\(detail)")
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            Self.lastError = "返回不是 JSON：\(text.prefix(120))"
            throw APIError.decoding("原生接口返回不是 JSON")
        }
        if let businessCode = json.first("code")?.intValue, businessCode != 0 {
            Self.lastError = "code \(businessCode)：\(json.first("msg", "message")?.stringValue ?? "")"
            throw APIError.business(code: businessCode, message: json.first("msg", "message")?.stringValue)
        }
        return json
    }
}
