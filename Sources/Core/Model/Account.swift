import Foundation

/// 当前登录的小红书账号（从官方页面状态里读出来的字段，读不到就留空）。
struct XHSAccount: Codable, Equatable {
    var userId: String = ""
    var nickname: String = ""
    var avatar: String = ""
    var desc: String = ""
    var redId: String = ""
    var ipLocation: String = ""
    var location: String = ""
    var follows: Int = 0
    var fans: Int = 0
    var interaction: Int = 0
    /// 看别人主页时的关注状态；自己的账号用不到
    var isFollowed: Bool = false
    var isLoggedIn: Bool = false
    var updatedAt: Date = Date()

    var avatarURL: URL? { URL(xhsSafe: avatar) }

    /// 用另一份（字段更全的）账号信息补齐当前这份的空字段。
    func merging(_ other: XHSAccount) -> XHSAccount {
        var result = self
        if !other.userId.isEmpty { result.userId = other.userId }
        if !other.nickname.isEmpty { result.nickname = other.nickname }
        if !other.avatar.isEmpty { result.avatar = other.avatar }
        if !other.desc.isEmpty { result.desc = other.desc }
        if !other.redId.isEmpty { result.redId = other.redId }
        if !other.ipLocation.isEmpty { result.ipLocation = other.ipLocation }
        if !other.location.isEmpty { result.location = other.location }
        if other.follows > 0 { result.follows = other.follows }
        if other.fans > 0 { result.fans = other.fans }
        if other.interaction > 0 { result.interaction = other.interaction }
        return result
    }
}

extension XHSAccount {
    /// 解析桥返回的 JSON：{ href, loggedIn, info: {...}, userKeys: [...] }
    /// 桥报错（{"error": ...}）时返回 nil，调用方保留原有账号，不要把它清掉。
    init?(bridgeJSON raw: String) {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["error"] == nil else { return nil }
        let info = (obj["info"] as? [String: Any]) ?? [:]

        func string(_ keys: String...) -> String {
            for key in keys {
                if let value = info[key] as? String, !value.isEmpty { return value }
                if let number = info[key] as? NSNumber { return number.stringValue }
            }
            return ""
        }

        func number(_ keys: String...) -> Int {
            for key in keys {
                if let value = info[key] as? NSNumber { return value.intValue }
                if let text = info[key] as? String {
                    let digits = text.replacingOccurrences(of: ",", with: "")
                    if let value = Int(digits) { return value }
                }
            }
            return 0
        }

        func avatarString() -> String {
            for key in ["avatar", "avatarUrl", "image", "images"] {
                if let value = info[key] as? String, !value.isEmpty { return value }
                if let dict = info[key] as? [String: Any] {
                    for inner in ["urlDefault", "url", "urlPre"] {
                        if let value = dict[inner] as? String, !value.isEmpty { return value }
                    }
                }
                if let list = info[key] as? [[String: Any]], let first = list.first {
                    for inner in ["urlDefault", "url", "urlPre"] {
                        if let value = first[inner] as? String, !value.isEmpty { return value }
                    }
                }
            }
            return ""
        }

        userId = string("userId", "user_id", "id")
        nickname = string("nickname", "nickName", "nick", "name")
        avatar = avatarString()
        desc = string("desc", "description", "bio", "introduction")
        redId = string("redId", "red_id", "xhsId", "xhs_id")
        ipLocation = string("ipLocation", "ip_location", "ip")
        location = string("location", "city", "address")
        follows = number("follows", "followsCount", "followCount", "following")
        fans = number("fans", "fansCount", "followerCount", "followers")
        interaction = number("interaction", "interactionCount", "likeAndCollect", "likesAndCollects")
        func followedFlag() -> Bool {
            for key in ["followed", "isFollowed", "followStatus"] {
                guard let raw = info[key] else { continue }
                if let flag = raw as? Bool { return flag }
                if let number = raw as? NSNumber { return number.boolValue }
                if let text = raw as? String {
                    let lower = text.lowercased()
                    return !(lower.isEmpty || lower == "none" || lower == "unfollow" || lower == "0" || lower == "false")
                }
            }
            return false
        }

        isFollowed = followedFlag()
        let flag = (obj["loggedIn"] as? Bool) ?? false
        let guest = (obj["guest"] as? Bool) ?? false
        isLoggedIn = !guest && (flag || !nickname.isEmpty)
        updatedAt = Date()
    }

    /// 解析官方 /api/sns/web/v2/user/me 的 JSONValue 响应。
    init?(nativeJSON json: JSONValue) {
        let data = json.first("data") ?? json
        let info = data.first("user_info", "userInfo", "user", "info") ?? data

        func string(_ keys: String...) -> String {
            for key in keys {
                if let value = info.first(key)?.stringValue, !value.isEmpty { return value }
            }
            return ""
        }

        func number(_ keys: String...) -> Int {
            for key in keys {
                if let value = info.first(key)?.intValue { return value }
            }
            return 0
        }

        func avatarString() -> String {
            for key in ["avatar", "image", "avatar_url", "avatarUrl"] {
                if let value = info.first(key)?.stringValue, !value.isEmpty { return value }
                if let dict = info.first(key), let url = dict.first("urlDefault", "url", "urlPre")?.stringValue {
                    return url
                }
            }
            return ""
        }

        userId = string("user_id", "userId", "id")
        nickname = string("nickname", "nickName", "name")
        avatar = avatarString()
        desc = string("desc", "description", "bio")
        redId = string("red_id", "redId", "xhs_id", "xhsId")
        ipLocation = string("ip_location", "ipLocation", "ip")
        location = string("location", "city")
        follows = number("follows", "follow_count", "follows_count", "following")
        fans = number("fans", "fans_count", "follower_count", "followers")
        interaction = number("interaction", "interaction_count", "like_and_collect", "likes_and_collects")
        isFollowed = false
        // 游客会话也会返回 user_id，必须靠 guest 标记排除，否则会把游客当成已登录
        let guest = data.first("guest")?.boolValue ?? false
        isLoggedIn = !guest && !userId.isEmpty
        updatedAt = Date()
    }
}
