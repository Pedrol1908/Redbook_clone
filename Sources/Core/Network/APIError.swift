import Foundation

enum APIError: LocalizedError {
    case badURL
    case http(Int)
    case business(code: Int, message: String?)
    case decoding(String)
    case transport(String)
    case missingToken

    var responseCode: Int? {
        switch self {
        case .http(let code), .business(let code, _): return code
        default: return nil
        }
    }

    var errorDescription: String? {
        switch self {
        case .badURL: return "请求地址不合法"
        case .http(let code): return "网络错误（HTTP \(code)）"
        case .business(let code, let message): return message ?? "接口返回错误（code \(code)）"
        case .decoding(let detail): return "数据解析失败：\(detail)"
        case .transport(let detail): return "连接失败：\(detail)"
        case .missingToken: return "未配置中转服务地址或令牌"
        }
    }
}

struct BrowseFailure {
    let message: String
    let requiresLogin: Bool

    init(_ error: Error, fallback: String) {
        let apiError = error as? APIError
        let code = apiError?.responseCode
        requiresLogin = code == 401

        switch code {
        case 401:
            message = "登录后可以继续查看。"
        case 403, 406:
            message = "内容服务暂时无法提供这条内容。"
        case 429:
            message = "请求过于频繁，请稍后重试。"
        default:
            switch apiError {
            case .transport(_)?:
                message = "连接失败，请检查网络后重试。"
            case .missingToken?:
                message = "当前数据源还未配置。"
            default:
                message = error is URLError ? "连接失败，请检查网络后重试。" : fallback
            }
        }
    }
}
