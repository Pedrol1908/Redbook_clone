import Foundation

/// 官方网页数据源：让常驻的隐藏 WKWebView 加载官方页面，页面自己带签名拉数据，
/// 我们读它的 __INITIAL_STATE__（状态没跟上时退回读渲染好的 DOM），再映射成现有的 Note / NoteDetail / Comment。
final class WebViewClient: XHSAPI {
    private let bridge: XHSWebBridge

    init(bridge: XHSWebBridge) {
        self.bridge = bridge
    }

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        let useFeed = keyword.isEmpty || keyword == "推荐"
        let url: String
        if useFeed {
            url = XHSWebBridge.defaultExploreURL
        } else {
            let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
            url = "https://www.xiaohongshu.com/search_result?keyword=\(encoded)"
        }
        guard await bridge.loadPage(url) else {
            throw APIError.transport("页面未就绪（\(bridge.kernelText)）")
        }
        var raw = useFeed ? await bridge.readFeedCards() : await bridge.readSearchCards()
        var notes = Self.notes(fromCards: raw)
        if notes.isEmpty {
            // 状态对象不一定随 Vue 页面更新；直接读已经渲染的 note-item。
            raw = await bridge.readDOMCards()
            notes = Self.notes(fromCards: raw)
        }
        guard !notes.isEmpty else {
            throw APIError.decoding("页面已就绪但状态与 DOM 都没读到笔记，请到设置 → 网页数据源探针 → DOM计数 看看选择器是否命中")
        }
        return NotePage(notes: notes, page: page, hasMore: !notes.isEmpty)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        var url = "https://www.xiaohongshu.com/explore/\(id)"
        if let token = NoteTokenStore.shared.token(for: id), !token.isEmpty {
            url += "?xsec_token=\(token)&xsec_source=pc_feed"
        }
        guard await bridge.loadPage(url) else {
            throw APIError.transport("详情页未就绪（\(bridge.kernelText)）")
        }
        let raw = await bridge.readNoteDetailJSON()
        let json = try decode(raw)
        guard let detail = NoteDetail(json: json) else {
            throw APIError.decoding("详情解析失败：\(raw.prefix(200))")
        }
        return detail
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        let raw = await bridge.readCommentsJSON(scrollTimes: cursor == nil ? 3 : 2)
        let json = try decode(raw)
        let list = json.first("list")?.arrayValue ?? []
        let comments = list.compactMap(Comment.init(json:))
        let next = json.first("cursor")?.stringValue
        return CommentPage(comments: comments, cursor: next, hasMore: next != nil)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        CommentPage(comments: [], cursor: nil, hasMore: false)
    }

    /// 把桥读到的卡片数组（状态或 DOM）映射成 Note，并登记 xsec_token。
    /// 「我」页的主页笔记也走这里。
    static func notes(fromCards raw: String) -> [Note] {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let items = json.arrayValue else { return [] }
        var notes: [Note] = []
        for item in items {
            if let id = item.first("id")?.stringValue ?? item.first("noteId")?.stringValue,
               let token = item.first("xsecToken")?.stringValue, !token.isEmpty {
                NoteTokenStore.shared.set(token, for: id)
            }
            let card = item.first("noteCard") ?? item
            if let note = Note(json: card) { notes.append(note) }
        }
        return notes
    }

    private func decode(_ raw: String) throws -> JSONValue {
        guard let data = raw.data(using: .utf8) else {
            throw APIError.decoding("空响应")
        }
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw APIError.decoding("JSON 解析失败：\(raw.prefix(200))")
        }
    }
}
