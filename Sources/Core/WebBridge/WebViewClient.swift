import Foundation

protocol SearchProviding {
    func searchPage(keyword: String, sort: String, onlyVideo: Bool, page: Int) async throws -> NotePage
    func searchUsers(keyword: String) async throws -> [UserCard]
    func searchTopics(keyword: String) async throws -> [TopicItem]
}

final class WebViewClient: XHSAPI, SearchProviding {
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
        return try await searchPage(keyword: keyword, sort: "general", onlyVideo: false, page: page)
    }

    func searchPage(keyword: String, sort: String, onlyVideo: Bool, page: Int) async throws -> NotePage {
        let url = bridge.searchURL(keyword: keyword, sort: sort, onlyVideo: onlyVideo)
        guard !url.isEmpty else { throw APIError.badURL }
        guard await bridge.loadPage(url, forceReload: page == 1) else {
            throw APIError.transport(bridge.kernelText)
        }
        try Task.checkCancellation()
        // 筛选后页面可能只更新了列表，启动时的状态仍是综合结果。
        let cards = await bridge.readDOMCards(timeoutMs: 5500, scrollPasses: page > 1 ? 1 : 0)
        var notes = Self.notes(fromCards: cards)
        if page == 1, notes.isEmpty {
            notes = Self.notes(fromCards: await bridge.readSearchCards(timeoutMs: 1500))
        }
        try Task.checkCancellation()
        if page == 1, notes.isEmpty { throw APIError.decoding("未读到搜索结果") }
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
            _ = await bridge.loadPage(url, forceReload: true)
            raw = await bridge.readNoteDetailJSON(noteId: id)
            json = try decode(raw)
        }
        guard let detail = NoteDetail(json: json), detail.id == id else {
            throw APIError.decoding("详情解析失败（拿到的不是这篇笔记）：" + raw.prefix(160))
        }
        return detail
    }

    private func verifyNote(_ noteID: String) async throws {
        guard bridge.expectedUserID != nil else { throw APIError.signInRequired }
        guard await bridge.ensureNotePage(noteId: noteID, token: NoteTokenStore.shared.token(for: noteID)) else {
            throw APIError.transport("笔记尚未加载")
        }
        try await bridge.verifyFeedOwner()
    }

    func toggleCommentLike(noteId: String, commentId: String) async -> Bool {
        do { try await verifyNote(noteId) } catch { return false }
        return await bridge.toggleCommentLike(noteId: noteId, commentId: commentId)
    }

    func replyToComment(noteId: String, commentId: String, text: String) async -> Bool {
        do { try await verifyNote(noteId) } catch { return false }
        let raw = await bridge.postComment(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId),
                                           text: text, replyTo: commentId)
        return raw.contains("\"ok\":true")
    }

    func relatedNotes(excluding id: String) async -> [Note] {
        let raw = await bridge.readDOMCards(timeoutMs: 0)
        return Self.notes(fromCards: raw).filter { $0.id != id }
    }

    /// 热搜词
    func hotWords() async -> [String] {
        await bridge.readHotSearch()
    }

    func channels() async -> [String] {
        await bridge.readChannels()
    }

    func channelFeed(name: String, page: Int = 1, refreshing: Bool = false) async throws -> NotePage {
        guard await bridge.loadPage(XHSWebBridge.defaultExploreURL, forceReload: refreshing) else {
            throw APIError.transport(bridge.kernelText)
        }
        try await bridge.verifyFeedOwner()
        if page == 1, !(await bridge.selectChannel(name)) {
            throw APIError.decoding("官网未提供此频道")
        }
        let raw = await bridge.readDOMCards(timeoutMs: 6500, scrollPasses: page == 1 ? 0 : 1)
        try Task.checkCancellation()
        try await bridge.verifyFeedOwner()
        let notes = Self.notes(fromCards: raw)
        guard !notes.isEmpty else { throw APIError.decoding("此频道还没有内容") }
        return NotePage(notes: notes, page: page, hasMore: bridge.expectedUserID != nil)
    }

    /// 带排序 / 只看视频的搜索
    func searchFiltered(keyword: String, sort: String, onlyVideo: Bool) async throws -> [Note] {
        try await searchPage(keyword: keyword, sort: sort, onlyVideo: onlyVideo, page: 1).notes
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        guard await bridge.ensureNotePage(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId)) else {
            throw APIError.transport("笔记未加载")
        }
        let raw = await bridge.readCommentsWithReplies(noteId: noteId, cursor: cursor)
        try Task.checkCancellation()
        return try Self.commentPage(raw, previous: cursor)
    }

    static func commentPage(_ raw: String, previous: String?) throws -> CommentPage {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
        guard let list = json.first("list")?.arrayValue else { throw APIError.decoding("无法读取此笔记的评论") }
        var seen = Set<String>()
        var comments: [Comment] = []
        for item in list {
            guard var comment = Comment(json: item.first("comment") ?? item),
                  seen.insert(comment.id).inserted else { continue }
            var replies = Set<String>()
            let nested = item.first("replies")?.arrayValue?.compactMap(Comment.init(json:)) ?? []
            comment.replies = (nested + comment.replies).filter { replies.insert($0.id).inserted }
            comments.append(comment)
        }
        let next = json.first("cursor")?.stringValue
        let more = json.first("hasMore", "has_more")?.boolValue != false && !comments.isEmpty &&
            next?.isEmpty == false && next != previous
        return CommentPage(comments: comments, cursor: more ? next : nil, hasMore: more)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        let page = try await comments(noteId: noteId, cursor: nil)
        let nested = page.comments.first { $0.id == commentId }?.replies ?? []
        return CommentPage(comments: nested, cursor: nil, hasMore: false)
    }

    /// 把桥读到的卡片数组（状态或 DOM）映射成 Note，并登记 xsec_token。
    /// 「我」页的主页笔记也走这里。
    static func notes(fromCards raw: String) -> [Note] {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let items = json.arrayValue else { return [] }
        var notes: [Note] = []
        var seen = Set<String>()
        for item in items {
            guard let note = Note(json: item), seen.insert(note.id).inserted else { continue }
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
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)),
              json.first("ok")?.boolValue == true, json.first("changed")?.boolValue == true,
              let state = json.first("state"), let liked = state.first("liked")?.boolValue,
              let collected = state.first("collected")?.boolValue else {
            throw APIError.transport("官网暂未确认此次操作，请刷新后查看。")
        }
        return InteractionState(
            isLiked: liked, isCollected: collected,
            isFollowed: state.first("followed")?.boolValue ?? false,
            likeCount: CountParser.parse(state.first("likedCount")),
            collectCount: CountParser.parse(state.first("collectedCount")),
            commentCount: CountParser.parse(state.first("commentCount"))
        )
    }
}

// MARK: - 写操作与扩展读取

extension WebViewClient: XHSWriteAPI {
    func toggleLike(noteId: String) async throws -> InteractionState {
        try await verifyNote(noteId)
        let raw = await bridge.toggleLike(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId))
        return try Self.parseInteraction(raw)
    }

    func toggleCollect(noteId: String) async throws -> InteractionState {
        try await verifyNote(noteId)
        let raw = await bridge.toggleCollect(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId))
        return try Self.parseInteraction(raw)
    }

    func toggleFollow(userId: String) async throws -> Bool {
        guard let expected = bridge.expectedUserID, userId != expected else { throw APIError.signInRequired }
        guard await bridge.loadPage("https://www.xiaohongshu.com/user/profile/\(userId)") else {
            throw APIError.transport("无法打开个人主页")
        }
        try await bridge.verifyFeedOwner()
        let raw = await bridge.toggleFollow(userId: userId)
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)),
              json.first("ok")?.boolValue == true, json.first("changed")?.boolValue == true,
              let followed = json.first("followed")?.boolValue else {
            throw APIError.transport("官网暂未确认关注状态，请刷新后查看。")
        }
        return followed
    }

    func postComment(noteId: String, text: String) async throws -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError.transport("请输入评论") }
        try await verifyNote(noteId)
        let raw = await bridge.postComment(noteId: noteId, token: NoteTokenStore.shared.token(for: noteId), text: trimmed)
        guard raw.contains("\"ok\":true") else {
            throw APIError.transport("官网暂未确认评论，请先刷新查看，避免重复发送。")
        }
        return true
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
        guard let url = URL.xhsOfficialSearch(keyword: keyword),
              await bridge.loadPage(url.absoluteString) else { return [] }
        let raw = await bridge.readSearchCards(timeoutMs: 3000)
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
