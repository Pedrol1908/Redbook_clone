import Foundation

/// 互动状态（点赞 / 收藏 / 关注 + 计数），写操作后从官方页面状态里读回来。
struct InteractionState: Equatable {
    var isLiked: Bool = false
    var isCollected: Bool = false
    var isFollowed: Bool = false
    var likeCount: Int = 0
    var collectCount: Int = 0
    var commentCount: Int = 0
}

/// 官方关注字段有 true/false、"none"/"follows"/"both" 几种写法
enum FollowFlag {
    static func parse(_ value: JSONValue?) -> Bool {
        guard let value else { return false }
        if let flag = value.boolValue { return flag }
        if let text = value.stringValue?.lowercased() {
            return !(text.isEmpty || text == "none" || text == "unfollow" || text == "0" || text == "false")
        }
        return false
    }
}

/// 用户搜索结果 / 用户卡片
struct UserCard: Identifiable, Hashable {
    var id: String
    var nickname: String
    var avatarURL: URL?
    var desc: String
    var redId: String
    var fans: Int
    var follows: Int
    var isFollowed: Bool
}

extension UserCard {
    init?(json: JSONValue) {
        let user = json.first("userCard", "user", "userInfo") ?? json
        guard let id = user.first("userId", "id", "user_id")?.stringValue, !id.isEmpty else { return nil }
        self.id = id
        self.nickname = user.first("nickname", "nickName", "name")?.stringValue ?? "小红书用户"
        self.avatarURL = user.first("avatar", "avatarUrl", "image")?.urlValue
        self.desc = user.first("desc", "description", "bio")?.stringValue ?? ""
        self.redId = user.first("redId", "red_id", "xhsId")?.stringValue ?? ""
        self.fans = CountParser.parse(user.first("fans", "fansCount", "followerCount"))
        self.follows = CountParser.parse(user.first("follows", "followsCount", "followCount"))
        self.isFollowed = FollowFlag.parse(user.first("followed", "isFollowed", "followStatus"))
    }
}

/// 话题（从正文里的 #名字[话题]# 抽出来）
struct TopicItem: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var noteCount: Int = 0
}

enum TopicExtractor {
    /// 正文里的官方写法：#父爱无声父爱如山[话题]#
    static func topics(in text: String) -> [String] {
        var result: [String] = []
        var rest = Substring(text)
        while let start = rest.firstIndex(of: "#") {
            let after = rest[rest.index(after: start)...]
            guard let end = after.firstIndex(of: "#") else { break }
            let raw = String(after[after.startIndex..<end])
            let name = raw
                .replacingOccurrences(of: "[话题]", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !result.contains(name) { result.append(name) }
            rest = after[after.index(after: end)...]
        }
        return result
    }
}
