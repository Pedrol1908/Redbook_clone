import Foundation
import CoreGraphics

struct Note: Identifiable, Hashable {
    let id: String
    let title: String
    let authorName: String
    let authorAvatarURL: URL?
    let coverURL: URL?
    /// 封面宽高比，瀑布流用它算高度；拿不到时给 3:4。
    let aspectRatio: CGFloat
    var likeCount: Int
    let isVideo: Bool
    /// 作者 userId（DOM 卡片从作者链接里取）
    var authorId: String = ""
    /// 地点标签（官方卡片左下角那个「📍全球数贸中心 961m」）
    var poiName: String = ""
    var poiDistance: String = ""
    var isFromPublicFeed = false
    var isLiked = false
}

struct NoteDetail: Identifiable {
    let id: String
    let title: String
    let body: String
    let author: NoteAuthor
    let images: [URL]
    var videoURL: URL?
    /// 备用线路：主地址过期或 403 时换一条
    var videoBackupURLs: [URL] = []
    /// 秒
    var videoDuration: Double = 0
    var likeCount: Int
    var collectCount: Int
    var commentCount: Int
    var shareCount: Int = 0
    var isLiked: Bool = false
    var isCollected: Bool = false
    var isFollowed: Bool = false
    let tags: [String]

    var isVideo: Bool { videoURL != nil }
}

struct NoteAuthor: Hashable {
    let id: String
    let name: String
    let avatarURL: URL?
}

struct Comment: Identifiable, Hashable {
    let id: String
    let author: NoteAuthor
    let text: String
    var likeCount: Int
    let subCommentCount: Int
    let createdAt: String
    var isLiked: Bool = false
    /// 楼中楼
    var replies: [Comment] = []
    /// 排序用：官方 createTime（毫秒）
    var sortKey: Double = 0
}

struct CommentPage {
    let comments: [Comment]
    let cursor: String?
    let hasMore: Bool
}

struct NotePage {
    let notes: [Note]
    let page: Int
    let hasMore: Bool
    /// 首页推荐流的分页游标（服务端返回的 cursor_score）。首屏为 nil。
    /// 只有 cursor 型数据源（XHSNativeClient）会填；fixture / 中转服务保持 nil，
    /// UI 因此可以统一用「cursor 优先、page 兜底」的翻页策略。
    var cursor: String? = nil
    var accountFeedFailure: BrowseFailure? = nil
}

// MARK: - 从 JSONValue 映射（字段名按候选键兜底）

extension Note {
    init?(json: JSONValue) {
        let id = json.first("noteId", "note_id", "id")?.stringValue
            ?? json.first("noteCard", "note", "note_card")?.first("noteId", "note_id", "id")?.stringValue
        guard let id, !id.isEmpty else { return nil }
        let card = json["noteCard"] ?? json["note_card"] ?? json["note"] ?? json
        let user = card.first("user", "author") ?? .null
        let cover = card.first("cover", "image", "coverUrl", "cover_url")
        let w = cover?.first("width")?.doubleValue
        let h = cover?.first("height")?.doubleValue
        let ratio: CGFloat = {
            if let w, let h, w > 0, h > 0 { return CGFloat(w / h) }
            return 0.75
        }()
        self.id = id
        self.title = card.first("title", "displayTitle", "display_title", "desc")?.stringValue ?? ""
        self.authorName = user.first("nickname", "nickName", "name")?.stringValue ?? "未知用户"
        self.authorAvatarURL = user.first("avatar", "image", "avatarUrl", "avatar_url")?.urlValue
        self.authorId = user.first("userId", "id", "user_id")?.stringValue ?? ""
        // SSR 卡片的 cover.url 是空串，真地址在 infoList 里（WB_DFT 原图 / WB_PRV 预览）
        var coverCandidate = cover?.first("url", "urlDefault", "url_default", "urlPre")?.urlValue
        if coverCandidate == nil, let infoList = cover?.first("infoList", "info_list")?.arrayValue {
            let preferred = infoList.first { $0.first("imageScene", "image_scene")?.stringValue == "WB_DFT" } ?? infoList.first
            coverCandidate = preferred?.first("url")?.urlValue
        }
        self.coverURL = coverCandidate ?? cover?.urlValue
        self.aspectRatio = ratio
        let interact = card.first("interactInfo", "interact_info")
        self.likeCount = CountParser.parse(interact?.first("likedCount", "liked_count", "likeCount", "likes") ?? card.first("likedCount", "liked_count", "likeCount", "likes"))
        self.isVideo = card.first("type")?.stringValue == "video"
        self.isLiked = interact?.first("liked", "isLiked")?.boolValue ?? false
        let poi = card.first("poi", "location", "poiInfo") ?? .null
        self.poiName = poi.first("name", "poiName", "title")?.stringValue
            ?? card.first("poiName")?.stringValue ?? ""
        self.poiDistance = poi.first("distance", "distanceText")?.stringValue
            ?? card.first("poiDistance")?.stringValue ?? ""
    }
}

extension NoteDetail {
    init?(json: JSONValue) {
        let note = json.first("note", "noteDetail", "note_card", "noteCard") ?? json
        guard let id = note.first("noteId", "note_id", "id")?.stringValue else { return nil }
        let user = note.first("user", "author") ?? .null
        let imageList = note.first("imageList", "images")?.arrayValue ?? []
        let images: [URL] = imageList.compactMap { item in
            item.first("urlDefault", "url", "urlPre")?.urlValue ?? item.urlValue
        }
        self.id = id
        self.title = note.first("title")?.stringValue ?? ""
        self.body = note.first("desc", "content", "body")?.stringValue ?? ""
        self.author = NoteAuthor(
            id: user.first("userId", "user_id", "id")?.stringValue ?? "",
            name: user.first("nickname", "nickName")?.stringValue ?? "未知用户",
            avatarURL: user.first("avatar", "avatarUrl")?.urlValue
        )
        self.images = images

        // 视频：官方状态里是 note.video.media.stream.h264[].masterUrl（带签名，http 协议）
        let stream = note.first("video")?.first("media")?.first("stream")
        let candidates = (stream?.first("h264")?.arrayValue ?? [])
            + (stream?.first("h265")?.arrayValue ?? [])
            + (stream?.first("av1")?.arrayValue ?? [])
        func upgrade(_ url: URL?) -> URL? {
            guard let url else { return nil }
            guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
            if comps.scheme == "http" { comps.scheme = "https" }
            return comps.url ?? url
        }
        self.videoURL = upgrade(candidates.first?.first("masterUrl")?.urlValue)
        var backups: [URL] = []
        if let first = candidates.first, let list = first.first("backupUrls")?.arrayValue {
            backups.append(contentsOf: list.compactMap { upgrade($0.urlValue) })
        }
        for item in candidates.dropFirst() {
            if let url = upgrade(item.first("masterUrl")?.urlValue) { backups.append(url) }
        }
        self.videoBackupURLs = backups
        let rawDuration = candidates.first?.first("videoDuration")?.doubleValue
            ?? note.first("video")?.first("capa")?.first("duration")?.doubleValue
            ?? 0
        // 官方给的是毫秒
        self.videoDuration = rawDuration > 1000 ? rawDuration / 1000 : rawDuration

        let interact = note.first("interactInfo", "interact_info")
        self.likeCount = CountParser.parse(interact?.first("likedCount", "liked_count", "likeCount") ?? note.first("likedCount", "liked_count", "likeCount"))
        self.collectCount = CountParser.parse(interact?.first("collectedCount", "collected_count", "collectCount") ?? note.first("collectedCount", "collected_count", "collectCount"))
        self.commentCount = CountParser.parse(interact?.first("commentCount", "comment_count") ?? note.first("commentCount", "comment_count"))
        self.shareCount = CountParser.parse(interact?.first("shareCount", "share_count"))
        self.isLiked = interact?.first("liked")?.boolValue ?? false
        self.isCollected = interact?.first("collected")?.boolValue ?? false
        self.isFollowed = FollowFlag.parse(interact?.first("followed"))

        var tags = note.first("tagList", "tags")?.arrayValue?.compactMap { $0.first("name")?.stringValue ?? $0.stringValue } ?? []
        if tags.isEmpty { tags = TopicExtractor.topics(in: self.body) }
        self.tags = tags
    }
}

extension Comment {
    init?(json: JSONValue) {
        let id = json.first("commentId", "comment_id", "id")?.stringValue
        guard let id, !id.isEmpty else { return nil }
        let user = json.first("user", "author", "userInfo", "user_info") ?? .null
        self.id = id
        self.author = NoteAuthor(
            id: user.first("userId", "user_id", "id")?.stringValue ?? "",
            name: user.first("nickname", "nickName")?.stringValue ?? "未知用户",
            avatarURL: user.first("avatar", "avatarUrl")?.urlValue
        )
        self.text = json.first("content", "text")?.stringValue ?? ""
        let interact = json.first("interactInfo", "interact_info")
        self.likeCount = CountParser.parse(interact?.first("likedCount", "likeCount") ?? json.first("likedCount", "likeCount", "like_count"))
        self.subCommentCount = CountParser.parse(json.first("subCommentCount", "sub_comment_count", "replyCount"))
        self.isLiked = interact?.first("liked")?.boolValue ?? json.first("liked")?.boolValue ?? false
        self.createdAt = Self.timeText(json.first("createTime", "create_time", "time"))
        self.sortKey = json.first("createTime", "create_time", "time")?.doubleValue ?? 0
        let sub = json.first("subComments", "sub_comments", "replies")?.arrayValue ?? []
        self.replies = sub.compactMap(Comment.init(json:))
    }

    private static func timeText(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let text = value.stringValue, !text.isEmpty, Double(text) == nil { return text }
        guard let number = value.doubleValue else { return value.stringValue ?? "" }
        let seconds = number > 1_000_000_000_000 ? number / 1000 : number
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.localizedString(for: Date(timeIntervalSince1970: seconds), relativeTo: Date())
    }
}
