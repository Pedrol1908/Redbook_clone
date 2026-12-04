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
    let likeCount: Int
    let isVideo: Bool
}

struct NoteDetail: Identifiable {
    let id: String
    let title: String
    let body: String
    let author: NoteAuthor
    let images: [URL]
    let videoURL: URL?
    let likeCount: Int
    let collectCount: Int
    let commentCount: Int
    let tags: [String]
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
    let likeCount: Int
    let subCommentCount: Int
    let createdAt: String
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
}

// MARK: - 从 JSONValue 映射（字段名按候选键兜底）

extension Note {
    init?(json: JSONValue) {
        let id = json.first("noteId", "note_id", "id")?.stringValue
            ?? json.first("noteCard", "note")?.first("noteId", "id")?.stringValue
        guard let id, !id.isEmpty else { return nil }
        let card = json["noteCard"] ?? json["note"] ?? json
        let user = card.first("user", "author") ?? .null
        let cover = card.first("cover", "image", "coverUrl", "cover_url")
        let w = cover?.first("width")?.doubleValue
        let h = cover?.first("height")?.doubleValue
        let ratio: CGFloat = {
            if let w, let h, w > 0, h > 0 { return CGFloat(w / h) }
            return 0.75
        }()
        self.id = id
        self.title = card.first("title", "displayTitle", "desc")?.stringValue ?? ""
        self.authorName = user.first("nickname", "nickName", "name")?.stringValue ?? "未知用户"
        self.authorAvatarURL = user.first("avatar", "image", "avatarUrl")?.urlValue
        self.coverURL = cover?.first("url", "urlDefault", "urlPre")?.urlValue ?? cover?.urlValue
        self.aspectRatio = ratio
        let interact = card.first("interactInfo")
        self.likeCount = interact?.first("likedCount", "likeCount", "likes")?.intValue
            ?? card.first("likedCount", "likeCount", "likes")?.intValue ?? 0
        self.isVideo = card.first("type")?.stringValue == "video"
    }
}

extension NoteDetail {
    init?(json: JSONValue) {
        let note = json.first("note", "noteDetail", "noteCard") ?? json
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
            id: user.first("userId", "id")?.stringValue ?? "",
            name: user.first("nickname", "nickName")?.stringValue ?? "未知用户",
            avatarURL: user.first("avatar", "avatarUrl")?.urlValue
        )
        self.images = images
        self.videoURL = note.first("video", "videoUrl")?.first("url", "masterUrl")?.urlValue
        let interact = note.first("interactInfo")
        self.likeCount = interact?.first("likedCount", "likeCount")?.intValue
            ?? note.first("likedCount", "likeCount")?.intValue ?? 0
        self.collectCount = interact?.first("collectedCount", "collectCount")?.intValue
            ?? note.first("collectedCount", "collectCount")?.intValue ?? 0
        self.commentCount = interact?.first("commentCount")?.intValue
            ?? note.first("commentCount")?.intValue ?? 0
        self.tags = note.first("tagList", "tags")?.arrayValue?.compactMap { $0.first("name")?.stringValue ?? $0.stringValue } ?? []
    }
}

extension Comment {
    init?(json: JSONValue) {
        let id = json.first("commentId", "id")?.stringValue
        guard let id else { return nil }
        let user = json.first("user", "author") ?? .null
        self.id = id
        self.author = NoteAuthor(
            id: user.first("userId", "id")?.stringValue ?? "",
            name: user.first("nickname", "nickName")?.stringValue ?? "未知用户",
            avatarURL: user.first("avatar", "avatarUrl")?.urlValue
        )
        self.text = json.first("content", "text")?.stringValue ?? ""
        let interact = json.first("interactInfo")
        self.likeCount = interact?.first("likedCount", "likeCount")?.intValue
            ?? json.first("likedCount", "likeCount")?.intValue ?? 0
        self.subCommentCount = json.first("subCommentCount", "replyCount")?.intValue ?? 0
        self.createdAt = json.first("createTime", "time")?.stringValue ?? ""
    }
}
