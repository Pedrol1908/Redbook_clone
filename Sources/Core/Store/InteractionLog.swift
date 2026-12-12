import Foundation

/// 本地点赞 / 收藏 / 浏览历史。
/// 官方网页版没有「我的收藏」「我赞过的」列表接口，这里在本地记一份：
/// 每次在 App 内点赞 / 收藏成功、每次打开详情，就把这条笔记记下来。
struct InteractionEntry: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var authorName: String
    var authorAvatar: String
    var authorId: String
    var cover: String
    var aspectRatio: Double
    var likeCount: Int
    var isVideo: Bool
    var isFromPublicFeed: Bool?
    var isLiked: Bool?
    var savedAt: Date

    init(note: Note, savedAt: Date = Date()) {
        id = note.id
        title = note.title
        authorName = note.authorName
        authorAvatar = note.authorAvatarURL?.absoluteString ?? ""
        authorId = note.authorId
        cover = note.coverURL?.absoluteString ?? ""
        aspectRatio = Double(note.aspectRatio)
        likeCount = note.likeCount
        isVideo = note.isVideo
        isFromPublicFeed = note.isFromPublicFeed ? true : nil
        isLiked = note.isLiked
        self.savedAt = savedAt
    }

    var asNote: Note {
        Note(
            id: id,
            title: title,
            authorName: authorName,
            authorAvatarURL: URL(xhsSafe: authorAvatar),
            coverURL: URL(xhsSafe: cover),
            aspectRatio: CGFloat(aspectRatio),
            likeCount: likeCount,
            isVideo: isVideo,
            authorId: authorId,
            isFromPublicFeed: isFromPublicFeed == true,
            isLiked: isLiked == true
        )
    }
}

extension InteractionLog.Kind: Identifiable {
    var id: String { rawValue }
}

final class InteractionLog {
    enum Kind: String, CaseIterable {
        case liked, collected, history

        var title: String {
            switch self {
            case .liked: return "赞过"
            case .collected: return "收藏"
            case .history: return "浏览历史"
            }
        }
    }

    private let defaults: UserDefaults
    private let scope: String
    private let limit = 300

    init(defaults: UserDefaults = .standard, userID: String?) {
        self.defaults = defaults
        scope = userID.map { "account.\($0)" } ?? "guest"
    }

    private func key(_ kind: Kind) -> String { "xhs.interaction.\(scope).\(kind.rawValue)" }

    func list(_ kind: Kind) -> [InteractionEntry] {
        guard let data = defaults.data(forKey: key(kind)),
              let rows = try? JSONDecoder().decode([InteractionEntry].self, from: data) else { return [] }
        return rows
    }

    func contains(_ noteId: String, kind: Kind) -> Bool {
        list(kind).contains { $0.id == noteId }
    }

    func record(_ note: Note, kind: Kind) {
        var rows = list(kind).filter { $0.id != note.id }
        rows.insert(InteractionEntry(note: note), at: 0)
        if rows.count > limit { rows.removeLast(rows.count - limit) }
        save(rows, kind: kind)
    }

    func remove(_ noteId: String, kind: Kind) {
        save(list(kind).filter { $0.id != noteId }, kind: kind)
    }

    func clear(_ kind: Kind) {
        defaults.removeObject(forKey: key(kind))
    }

    private func save(_ rows: [InteractionEntry], kind: Kind) {
        guard let data = try? JSONEncoder().encode(rows) else { return }
        defaults.set(data, forKey: key(kind))
    }
}
