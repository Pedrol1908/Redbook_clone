import Foundation

/// 官方网页数据源：让常驻的隐藏 WKWebView 加载官方页面，页面自己带签名拉数据，
/// 我们读它的 __INITIAL_STATE__（状态没跟上时退回读渲染好的 DOM），再映射成现有的 Note / NoteDetail / Comment。
/// 写操作（点赞 / 收藏 / 关注 / 评论）在同一个页面上下文里点官方按钮完成。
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

    /// 消息列表滚到底，触发加载更多
    func scrollNotifications() async {
        await bridge.scrollNotifications()
    }

    /// 关注流
    func followingFeed() async throws -> NotePage {
        guard await bridge.loadFollowFeed() else {
            throw APIError.transport("页面未就绪（\(bridge.kernelText)）")
        }
        var notes = Self.notes(fromCards: await bridge.readDOMCards(timeoutMs: 14000, scrollPasses: 1))
        if notes.isEmpty {
            notes = Self.notes(fromCards: await bridge.readFeedCards())
        }
        guard !notes.isEmpty else {
            throw APIError.decoding("关注流没有内容（可能还没关注人，或登录态失效）")
        }
        return NotePage(notes: notes, page: 1, hasMore: true)
    }

    /// 官方首页频道
    func channels() async -> [String] {
        await bridge.readChannels()
    }

    /// 切频道后读卡片
    func channelFeed(name: String) async throws -> NotePage {
        guard await bridge.loadPage(XHSWebBridge.defaultExploreURL) else {
            throw APIError.transport("页面未就绪（\(bridge.kernelText)）")
        }
        _ = await bridge.selectChannel(name)
        var notes = Self.notes(fromCards: await bridge.readDOMCards(timeoutMs: 14000, scrollPasses: 1))
        if notes.isEmpty {
            notes = Self.notes(fromCards: await bridge.readFeedCards())
        }
        guard !notes.isEmpty else {
            throw APIError.decoding("频道「\(name)」没读到内容")
        }
        return NotePage(notes: notes, page: 1, hasMore: true)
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

    /// 刷新首页：整页重载后往下滚几屏，取最新加载的一批卡片
    func refreshFeed() async throws -> NotePage {
        guard await bridge.loadPage(XHSWebBridge.defaultExploreURL) else {
            throw APIError.transport("页面未就绪（\(bridge.kernelText)）")
        }
        var notes = Self.notes(fromCards: await bridge.readDOMCards(timeoutMs: 20000, scrollPasses: 4, takeLast: 24))
        if notes.isEmpty {
            notes = Self.notes(fromCards: await bridge.readFeedCards())
        }
        guard !notes.isEmpty else {
            throw APIError.decoding("刷新没读到笔记，请到设置 → 网页数据源探针 → DOM计数 看看选择器")
        }
        return NotePage(notes: notes, page: 1, hasMore: true)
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

    func notifications(kind: NotificationItem.Kind) async throws -> [NotificationItem] {
        let raw = await bridge.readNotifications(kind: kind.rawValue)
        guard let data = raw.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let list = json.first("list")?.arrayValue else { return [] }
        return list.enumerated().compactMap { index, item in
            NotificationItem(json: item, kind: kind, index: index)
        }
    }
}
