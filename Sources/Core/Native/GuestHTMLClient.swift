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
            throw APIError.business(code: -1, message: "游客只能看推荐流，搜索要登录")
        }
        guard page <= 1 else {
            throw APIError.business(code: -1, message: "游客只能看第一屏，登录后可以一直翻")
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
        let cookieHeader = NativeSession.cookieHeader(NativeSession.cookies())
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let html = String(data: data, encoding: .utf8) ?? ""
        guard status < 400 else {
            throw APIError.business(code: status, message: "游客页面 HTTP \(status)")
        }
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

/// 混合数据源：有登录态走官方 JSON 接口，没有就走游客 HTML；登录后接口报错也回落到 HTML。
final class HybridBrowseAPI: XHSAPI {
    private let native: XHSNativeClient
    private let guest: GuestHTMLClient

    init(native: XHSNativeClient, guest: GuestHTMLClient = GuestHTMLClient()) {
        self.native = native
        self.guest = guest
    }

    private var hasSession: Bool {
        NativeSession.cookies().contains { $0.name == "web_session" }
    }

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        if hasSession {
            do {
                return try await native.searchNotes(keyword: keyword, page: page)
            } catch {
                return try await guest.searchNotes(keyword: keyword, page: page)
            }
        }
        return try await guest.searchNotes(keyword: keyword, page: page)
    }

    func refreshFeed() async throws -> NotePage {
        if hasSession, let page = try? await native.refreshFeed(), !page.notes.isEmpty {
            return page
        }
        return try await guest.refreshFeed()
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        if hasSession, let detail = try? await native.noteDetail(id: id) {
            return detail
        }
        return try await guest.noteDetail(id: id)
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        if hasSession, let page = try? await native.comments(noteId: noteId, cursor: cursor) {
            return page
        }
        return try await guest.comments(noteId: noteId, cursor: cursor)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        if hasSession, let page = try? await native.replies(noteId: noteId, commentId: commentId, cursor: cursor) {
            return page
        }
        return try await guest.replies(noteId: noteId, commentId: commentId, cursor: cursor)
    }
}
