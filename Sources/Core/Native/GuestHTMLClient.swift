import Foundation

/// 游客内核：不登录也能刷首页。
///
/// 官方 Web API 对游客是硬拒（homefeed 406、search/notes -104），但 /explore 页面是 SSR 的，
/// HTML 里带 window.__INITIAL_STATE__，23 条笔记、作者、封面、点赞数都在里面。
/// 全程 URLSession 取 HTML + JSON 解析，不创建 WKWebView。
final class GuestHTMLClient: XHSAPI {
    private let session: URLSession
    private let origin = "https://www.xiaohongshu.com"

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    // MARK: - XHSAPI

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFeed = trimmed.isEmpty || trimmed == "推荐" || trimmed == "发现"
        guard isFeed else {
            throw APIError.signInRequired
        }
        guard page <= 1 else {
            return NotePage(notes: [], page: page, hasMore: false)
        }
        let state = try await fetchState(path: "/explore", query: [])
        let feeds = state.first("feed")?.first("feeds")?.arrayValue ?? []
        var notes: [Note] = []
        for item in feeds {
            if let id = item.first("id", "noteId", "note_id")?.stringValue,
               let token = item.first("xsecToken", "xsec_token")?.stringValue, !token.isEmpty {
                NoteTokenStore.shared.set(token, for: id)
            }
            if let note = Note(json: item) { notes.append(note) }
        }
        guard !notes.isEmpty else { throw APIError.decoding("游客首页没解析到笔记") }
        return NotePage(notes: notes, page: page, hasMore: false)
    }

    func refreshFeed() async throws -> NotePage {
        try await searchNotes(keyword: "", page: 1)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        let token = NoteTokenStore.shared.token(for: id) ?? ""
        var query: [(String, String)] = []
        if !token.isEmpty {
            query = [("xsec_token", token), ("xsec_source", "pc_feed")]
        }
        let state = try await fetchState(path: "/explore/\(id)", query: query)
        let entry = detailEntry(in: state, noteId: id)
        let note = entry?.first("note") ?? entry
        guard let note, let detail = NoteDetail(json: note) else {
            throw APIError.decoding("游客详情页没解析到笔记")
        }
        return detail
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        let token = NoteTokenStore.shared.token(for: noteId) ?? ""
        var query: [(String, String)] = []
        if !token.isEmpty {
            query = [("xsec_token", token), ("xsec_source", "pc_feed")]
        }
        let state = try await fetchState(path: "/explore/\(noteId)", query: query)
        let list = detailEntry(in: state, noteId: noteId)?
            .first("comments")?
            .first("list")?
            .arrayValue ?? []
        let comments = list.compactMap(Comment.init(json:))
        return CommentPage(comments: comments, cursor: nil, hasMore: false)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        CommentPage(comments: [], cursor: nil, hasMore: false)
    }

    // MARK: - 内部

    private func detailEntry(in state: JSONValue, noteId: String) -> JSONValue? {
        let map = state.first("note")?.first("noteDetailMap")
        if let entry = map?.first(noteId) { return entry }
        if let first = map?.arrayValue?.first { return first }
        return state.first("note")
    }

    private func fetchState(path: String, query: [(String, String)]) async throws -> JSONValue {
        var urlString = origin + path
        if !query.isEmpty {
            let pairs = query.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.1)" }
            urlString += "?" + pairs.joined(separator: "&")
        }
        guard let url = URL(string: urlString) else { throw APIError.badURL }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        BrowserHeaders.apply(to: &request, hasBody: false)
        // SSR 页面要求像一次真实导航：少了这些头会被重定向到登录页或验证码页
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8", forHTTPHeaderField: "accept")
        request.setValue("document", forHTTPHeaderField: "sec-fetch-dest")
        request.setValue("navigate", forHTTPHeaderField: "sec-fetch-mode")
        request.setValue("none", forHTTPHeaderField: "sec-fetch-site")
        request.setValue("?1", forHTTPHeaderField: "sec-fetch-user")
        request.setValue("1", forHTTPHeaderField: "upgrade-insecure-requests")
        request.setValue("https://www.xiaohongshu.com/", forHTTPHeaderField: "Referer")
        let cookieHeader = NativeSession.cookieHeader(NativeSession.deviceCookies)
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let html = String(data: data, encoding: .utf8) ?? ""
        guard status < 400 else { throw APIError.http(status) }
        if html.contains("/website-login/captcha") || html.contains("login?redirectPath") {
            throw APIError.business(code: -1, message: "游客页面被要求验证，稍后重试或登录")
        }
        guard let state = extractState(html) else {
            throw APIError.decoding("游客页面没找到 __INITIAL_STATE__（\(html.count) 字节）")
        }
        return state
    }

    /// 从 HTML 里抠出 window.__INITIAL_STATE__ = {...}
    private func extractState(_ html: String) -> JSONValue? {
        guard let marker = html.range(of: "__INITIAL_STATE__") else { return nil }
        guard let assign = html.range(of: "=", range: marker.upperBound..<html.endIndex) else { return nil }
        guard let close = html.range(of: "</script>", range: assign.upperBound..<html.endIndex) else { return nil }
        var json = String(html[assign.upperBound..<close.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasSuffix(";") { json.removeLast() }
        // SSR 里会混进 undefined，JSONDecoder 不认
        json = json.replacingOccurrences(of: "undefined", with: "null")
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }
}

/// 根据当前账号状态选择浏览数据源。
final class HybridBrowseAPI: XHSAPI {
    enum Access {
        case guest
        case account
        case sessionUnavailable
    }

    private let accountClient: any XHSAPI
    private let guestClient: any XHSAPI
    private let access: () -> Access

    init(accountClient: any XHSAPI, guestClient: any XHSAPI = GuestHTMLClient(), access: @escaping () -> Access) {
        self.accountClient = accountClient
        self.guestClient = guestClient
        self.access = access
    }

    private func client() throws -> any XHSAPI {
        switch access() {
        case .guest: return guestClient
        case .account: return accountClient
        case .sessionUnavailable: throw APIError.accountSessionUnavailable
        }
    }

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        try await client().searchNotes(keyword: keyword, page: page)
    }

    // 协议默认实现会把推荐分页改成空关键词搜索，导致上一页的游标丢失。
    func homeFeed(cursor: String?, page: Int) async throws -> NotePage {
        if page == 1, cursor == nil { return try await refreshFeed() }
        return try await client().homeFeed(cursor: cursor, page: page)
    }

    func refreshFeed() async throws -> NotePage {
        switch access() {
        case .guest:
            return try await publicFeed()
        case .sessionUnavailable:
            return try await publicPreview(after: .accountSessionUnavailable)
        case .account:
            do {
                return try await accountClient.refreshFeed()
            } catch let error as APIError {
                guard error.requiresBrowseLogin || error.isBrowseAccessDenied else { throw error }
                return try await publicPreview(after: error)
            }
        }
    }

    private func publicPreview(after error: APIError) async throws -> NotePage {
        let failure = BrowseFailure(
            error,
            fallback: "账号推荐暂不可用。",
            accessDenied: "小红书拒绝了本次账号推荐请求"
        )
        let unavailable = APIError.publicRecommendationUnavailable(accountFailure: failure)
        try Task.checkCancellation()
        do {
            var page = try await publicFeed()
            guard !page.notes.isEmpty else { throw unavailable }
            page.accountFeedFailure = failure
            return page
        } catch {
            try Task.checkCancellation()
            throw unavailable
        }
    }

    private func publicFeed() async throws -> NotePage {
        let page = try await guestClient.refreshFeed()
        let notes = page.notes.map { entry in
            var note = entry
            note.isFromPublicFeed = true
            return note
        }
        return NotePage(notes: notes, page: page.page, hasMore: false)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        try await client().noteDetail(id: id)
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        try await client().comments(noteId: noteId, cursor: cursor)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        try await client().replies(noteId: noteId, commentId: commentId, cursor: cursor)
    }
}
