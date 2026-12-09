import Foundation

enum APIError: LocalizedError {
    case badURL
    case http(Int)
    case business(code: Int, message: String?)
    case decoding(String)
    case transport(String)
    case missingToken
    case signInRequired
    case accountSessionUnavailable
    case publicRecommendationUnavailable

    var responseCode: Int? {
        switch self {
        case .http(let code), .business(let code, _): return code
        default: return nil
        }
    }

    var requiresBrowseReauthentication: Bool {
        if case .accountSessionUnavailable = self { return true }
        return responseCode == 401 || responseCode == -100
    }

    var errorDescription: String? {
        switch self {
        case .badURL: return "请求地址不合法"
        case .http(let code): return "网络错误（HTTP \(code)）"
        case .business(let code, let message): return message ?? "接口返回错误（code \(code)）"
        case .decoding(let detail): return "数据解析失败：\(detail)"
        case .transport(let detail): return "连接失败：\(detail)"
        case .missingToken: return "未配置中转服务地址或令牌"
        case .signInRequired: return "请登录后继续。"
        case .accountSessionUnavailable: return "当前账号的浏览会话不可用，请重新登录。"
        case .publicRecommendationUnavailable: return "账号推荐暂不可用，公开推荐也加载失败。"
        }
    }
}

struct BrowseFailure {
    let message: String
    let requiresLogin: Bool

    init(_ error: Error, fallback: String) {
        let apiError = error as? APIError
        let code = apiError?.responseCode
        switch apiError {
        case .signInRequired?:
            requiresLogin = true
            message = "请登录后继续。"
            return
        case .accountSessionUnavailable?:
            requiresLogin = true
            message = "当前账号的浏览会话不可用，请重新登录。"
            return
        default:
            requiresLogin = apiError?.requiresBrowseReauthentication == true
        }

        switch code {
        case 401, -100:
            message = "浏览会话已失效，请重新登录。"
        case 403, 406, -104:
            message = "内容服务暂时无法提供这条内容。"
        case 429:
            message = "请求过于频繁，请稍后重试。"
        default:
            switch apiError {
            case .transport(_)?:
                message = "连接失败，请检查网络后重试。"
            case .missingToken?:
                message = "当前数据源还未配置。"
            case .publicRecommendationUnavailable?:
                message = "账号推荐暂不可用，公开推荐也加载失败。"
            default:
                message = error is URLError ? "连接失败，请检查网络后重试。" : fallback
            }
        }
    }
}
