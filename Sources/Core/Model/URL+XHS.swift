import Foundation

extension URL {
    static func xhsOfficialSearch(keyword: String) -> URL? {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.xiaohongshu.com"
        components.path = "/search_result"
        components.queryItems = [URLQueryItem(name: "keyword", value: query)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    /// 官方 CDN 的图片地址里会带 `|`（imageMogr2 参数）。
    /// iOS 17+ 的 URL 解析按 RFC 3986 走，遇到 `|` 直接判非法返回 nil，
    /// 于是头像/封面会「有地址但加载不出来」。这里只把真正非法的字符做百分号编码，
    /// 不动 `:` `/` `?` `&` 这些结构字符。
    init?(xhsSafe string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 官方 CDN 给的是 http，ATS 默认拦 http；CDN 同时支持 https，直接升级
        let upgraded = trimmed.hasPrefix("http://") ? "https://" + String(trimmed.dropFirst(7)) : trimmed
        let normalized = upgraded.hasPrefix("//") ? "https:" + upgraded : upgraded
        if let url = URL(string: normalized) {
            self = url
            return
        }
        let illegal = CharacterSet(charactersIn: " \"<>\\^`{|}")
        guard let encoded = normalized.addingPercentEncoding(withAllowedCharacters: illegal.inverted),
              let url = URL(string: encoded) else { return nil }
        self = url
    }
}
