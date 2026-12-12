import Foundation

/// 官方网页数据源：让常驻的隐藏 WKWebView 加载官方页面，页面自己带签名拉数据，
/// 我们读它的 __INITIAL_STATE__（状态没跟上时退回读渲染好的 DOM），再映射成现有的 Note / NoteDetail / Comment。
/// 写操作（点赞 / 收藏 / 关注 / 评论）在同一个页面上下文里点官方按钮完成。
final class WebViewClient: XHSAPI {
    private let bridge: XHSWebBridge

    init(bridge: XHSWebBridge) {
        self.bridge = bridge
    }

    func homeFeed(cursor: String?, page: Int) async throws -> NotePage {
        // 频道切换有时不改变 URL。回到推荐时重新打开官网首页，翻页时继续滚动同一页。
        guard await bridge.loadPage(XHSWebBridge.defaultExploreURL, forceReload: page == 1) else {
            throw APIError.transport(bridge.kernelText)
        }
        return try await currentRecommendations(page: page)
    }

    func refreshFeed() async throws -> NotePage {
        try await homeFeed(cursor: nil, page: 1)
    }

    func currentRecommendations(page: Int) async throws -> NotePage {
        let isGuest = bridge.expectedUserID == nil
        try await bridge.verifyFeedOwner()
        try Task.checkCancellation()
        // 官网会在页面渲染后更新推荐顺序，优先采用页面中实际展示的笔记。
        var cards = await bridge.readDOMCards(timeoutMs: 6000, scrollPasses: page > 1 ? 1 : 0)
        if page == 1, cards == "[]" {
            cards = await bridge.readFeedCards(timeoutMs: 1500)
        }
        try Task.checkCancellation()
        try await bridge.verifyFeedOwner()
        var notes = Self.notes(fromCards: cards)
        guard !notes.isEmpty else {
            if isGuest { throw APIError.signInRequired }
            throw APIError.decoding("官网暂未显示推荐笔记")
        }
        if isGuest {
            for index in notes.indices { notes[index].isFromPublicFeed = true }
        }
        return NotePage(notes: notes, page: page, hasMore: !isGuest)
    }

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        if keyword.isEmpty { return try await homeFeed(cursor: nil, page: page) }
        guard let url = URL.xhsOfficialSearch(keyword: keyword) else { throw APIError.badURL }
        guard await bridge.loadPage(url.absoluteString) else { throw APIError.transport(bridge.kernelText) }
        var notes = Self.notes(fromCards: await bridge.readSearchCards(timeoutMs: 2500))
        if notes.isEmpty {
            notes = Self.notes(fromCards: await bridge.readDOMCards(timeoutMs: 6000))
        }
        guard !notes.isEmpty else { throw APIError.decoding("未读到搜索结果") }
        return NotePage(notes: notes, page: page, hasMore: false)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        var url = "https://www.xiaohongshu.com/explore/\(id)"
        if let token = NoteTokenStore.shared.token(for: id), !token.isEmpty {
            url += "?xsec_token=\(token)&xsec_source=pc_feed"
        }
        guard await bridge.loadPage(url) else {
            throw APIError.transport("详情页未就绪（\(bridge.kernelText)）")
        }
        var raw = await bridge.readNoteDetailJSON(noteId: id)
        var json = try decode(raw)
        // 拿到的不是这篇（SPA 残留 / 页面还没切过去）就重载一次再读
        if NoteDetail(json: json)?.id != id {
            _ = await bridge.loadPage(url)
            raw = await bridge.readNoteDetailJSON(noteId: id)
            json = try decode(raw)
        }
        guard let detail = NoteDetail(json: json), detail.id == id else {
            throw APIError.decoding("详情解析失败（拿到的不是这篇笔记）：" + raw.prefix(160))
        }
        return detail
    }

    /// 评论点赞：点官方页面该条评论的 like 按钮
    func toggleCommentLike(commentId: String) async -> Bool {
        await bridge.toggleCommentLike(commentId: commentId)
    }

    /// 回复某条评论：点它的「回复」再填内容发送
    func replyToComment(commentId: String, text: String) async -> Bool {
        let raw = await bridge.replyToComment(commentId: commentId, text: text)
        return raw.contains("\"ok\":true")
    }

    /// 热搜词
    func hotWords() async -> [String] {
        await bridge.readHotSearch()
    }

    func followingFeed() async throws -> NotePage {
        try await channelFeed(name: "关注")
    }

    func channels() async -> [String] {
        await bridge.readChannels()
    }

    func channelFeed(name: String) async throws -> NotePage {
        guard await bridge.loadPage(XHSWebBridge.defaultExploreURL) else {
            throw APIError.transport(bridge.kernelText)
        }
        try await bridge.verifyFeedOwner()
        guard await bridge.selectChannel(name) else {
            throw APIError.decoding("官网未提供此频道")
        }
        let raw = await bridge.readDOMCards(timeoutMs: 6500)
        try Task.checkCancellation()
        try await bridge.verifyFeedOwner()
        let notes = Self.notes(fromCards: raw)
        guard !notes.isEmpty else { throw APIError.decoding("此频道还没有内容") }
        return NotePage(notes: notes, page: 1, hasMore: false)
    }

    /// 带排序 / 只看视频的搜索
    func searchFiltered(keyword: String, sort: String, onlyVideo: Bool) async throws -> [Note] {
        let url = await bridge.searchURL(keyword: keyword, sort: sort, onlyVideo: onlyVideo)
        guard await bridge.loadPage(url) else {
            throw APIError.transport("页面未就绪（\(bridge.kernelText)）")
        }
        var notes = Self.notes(fromCards: await bridge.readSearchCards())
        if notes.isEmpty {
            notes = Self.notes(fromCards: await bridge.readDOMCards(timeoutMs: 12000))
        }
        return notes
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        // 确保停在详情页；已经在这就直接复用，不会重复整页加载
        var url = "https://www.xiaohongshu.com/explore/\(noteId)"
        if let token = NoteTokenStore.shared.token(for: noteId), !token.isEmpty {
            url += "?xsec_token=\(token)&xsec_source=pc_feed"
        }
        _ = await bridge.loadPage(url)
        let raw = await bridge.readCommentsWithReplies(
            scrollTimes: cursor == nil ? 3 : 1,
            timeoutMs: cursor == nil ? 12000 : 5000
        )
        let json = try decode(raw)
        let list = json.first("list")?.arrayValue ?? []
        var comments: [Comment] = []
        for item in list {
            // 新结构：{ comment: {...}, replies: [...] }；旧结构直接是评论对象
            if let commentJSON = item.first("comment"), var comment = Comment(json: commentJSON) {
                let replies = item.first("replies")?.arrayValue ?? []
                comment.replies = replies.compactMap(Comment.init(json:))
                comments.append(comment)
            } else if let comment = Comment(json: item) {
                comments.append(comment)
            }
        }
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
            guard let note = Note(json: item) else { continue }
            if let token = item.first("xsecToken", "xsec_token")?.stringValue, !token.isEmpty {
                NoteTokenStore.shared.set(token, for: note.id)
            }
            notes.append(note)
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

    static func parseInteraction(_ raw: String) throws -> InteractionState {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decoding("互动结果解析失败：\(raw.prefix(120))")
        }
        if let ok = obj["ok"] as? Bool, ok == false {
            throw APIError.transport("官方页面没找到操作入口（\(obj["reason"] as? String ?? "unknown")）")
        }
        let state = (obj["state"] as? [String: Any]) ?? obj
        return InteractionState(
            isLiked: (state["liked"] as? Bool) ?? false,
            isCollected: (state["collected"] as? Bool) ?? false,
            isFollowed: (state["followed"] as? Bool) ?? false,
            likeCount: CountParser.parse(state["likedCount"] as? String),
            collectCount: CountParser.parse(state["collectedCount"] as? String),
            commentCount: CountParser.parse(state["commentCount"] as? String)
        )
    }
}

// MARK: - 写操作与扩展读取

extension WebViewClient: XHSWriteAPI {
    func toggleLike(noteId: String) async throws -> InteractionState {
        let raw = await bridge.toggleLike(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId))
        return try Self.parseInteraction(raw)
    }

    func toggleCollect(noteId: String) async throws -> InteractionState {
        let raw = await bridge.toggleCollect(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId))
        // 官方点收藏会弹「选择专辑」，补一次确定，否则收藏不会真正落库
        await bridge.confirmCollectIfNeeded()
        return try Self.parseInteraction(raw)
    }

    func toggleFollow(userId: String) async throws -> Bool {
        let raw = await bridge.toggleFollow(userId: userId)
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decoding("关注结果解析失败：\(raw.prefix(120))")
        }
        if let ok = obj["ok"] as? Bool, ok == false {
            throw APIError.transport("官方页面没找到关注按钮（\(obj["reason"] as? String ?? "unknown")）")
        }
        return (obj["followed"] as? Bool) ?? false
    }

    func postComment(noteId: String, text: String) async throws -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError.transport("评论内容是空的") }
        let raw = await bridge.postComment(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId), text: trimmed)
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decoding("评论结果解析失败：\(raw.prefix(120))")
        }
        if let ok = obj["ok"] as? Bool, ok { return true }
        throw APIError.transport("评论没发出去（\(obj["reason"] as? String ?? "unknown")）")
    }

    func searchUsers(keyword: String) async throws -> [UserCard] {
        let raw = await bridge.readUserSearchCards(keyword: keyword)
        guard let data = raw.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let items = json.arrayValue else { return [] }
        return items.compactMap(UserCard.init(json:))
    }

    /// 话题：从搜索结果笔记的正文 / 标题里抽 #名字[话题]#，按出现次数排序
    func searchTopics(keyword: String) async throws -> [TopicItem] {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        guard await bridge.loadPage("https://www.xiaohongshu.com/search_result?keyword=\(encoded)") else { return [] }
        let raw = await bridge.readSearchCards()
        guard let data = raw.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let items = json.arrayValue else { return [] }

        var counts: [String: Int] = [:]
        var order: [String] = []
        for item in items {
            let card = item.first("noteCard") ?? item
            let text = (card.first("desc")?.stringValue ?? "")
                + " "
                + (card.first("displayTitle", "title")?.stringValue ?? "")
            for name in TopicExtractor.topics(in: text) {
                if counts[name] == nil { order.append(name) }
                counts[name, default: 0] += 1
            }
        }
        return order
            .map { TopicItem(name: $0, noteCount: counts[$0] ?? 0) }
            .sorted { $0.noteCount > $1.noteCount }
    }
}
