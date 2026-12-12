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
    case publicRecommendationUnavailable(accountFailure: BrowseFailure)

    var responseCode: Int? {
        switch self {
        case .http(let code), .business(let code, _): return code
        default: return nil
        }
    }

    var responseStatus: String? {
        switch self {
        case .http(let code): return "HTTP \(code)"
        case .business(let code, _): return "错误码 \(code)"
        default: return nil
        }
    }

    var isBrowseAccessDenied: Bool {
        switch responseCode {
        case 403, 406, -104: return true
        default: return false
        }
    }

    var requiresBrowseLogin: Bool {
        switch self {
        case .signInRequired, .accountSessionUnavailable: return true
        case .publicRecommendationUnavailable(let failure): return failure.requiresLogin
        default: return responseCode == 401 || responseCode == -100 || responseCode == -101
        }
    }

    var errorDescription: String? {
        switch self {
        case .badURL: return "请求地址不合法"
        case .http(let code): return "请求失败（HTTP \(code)）"
        case .business(let code, let message): return message ?? "接口返回错误（code \(code)）"
        case .decoding(let detail): return "数据解析失败：\(detail)"
        case .transport(let detail): return "连接失败：\(detail)"
        case .missingToken: return "未配置中转服务地址或令牌"
        case .signInRequired: return "请登录后继续。"
        case .accountSessionUnavailable: return "本机没有当前账号可用的浏览会话，请重新登录。"
        case .publicRecommendationUnavailable(let failure):
            return "\(failure.message)公开推荐也未能加载。"
        }
    }
}

struct BrowseFailure {
    let message: String
    let requiresLogin: Bool

    init(_ error: Error, fallback: String, accessDenied: String? = nil) {
        let apiError = error as? APIError
        let loginRequired = apiError?.requiresBrowseLogin == true
        requiresLogin = loginRequired

        switch apiError {
        case .signInRequired?, .accountSessionUnavailable?, .publicRecommendationUnavailable?:
            message = apiError?.errorDescription ?? fallback
        case _ where loginRequired:
            message = "浏览会话已失效，请重新登录。"
        case let apiError? where apiError.isBrowseAccessDenied:
            if let accessDenied, let status = apiError.responseStatus {
                message = "\(accessDenied)（\(status)）。"
            } else {
                message = "内容服务暂时无法提供这条内容。"
            }
        case _ where apiError?.responseCode == 429:
            message = "请求过于频繁，请稍后重试。"
        case .http(408)?:
            message = "内容服务请求超时（HTTP 408），请稍后重试。"
        case .http(let code)? where (500..<600).contains(code):
            message = "内容服务暂时不可用（HTTP \(code)），请稍后重试。"
        case .http(let code)?:
            message = "内容服务未能完成请求（HTTP \(code)）。"
        case .transport?:
            message = "暂时无法连接内容服务，请稍后重试。"
        case .missingToken?:
            message = "当前数据源还未配置。"
        default:
            if let urlError = error as? URLError {
                message = Self.connectionMessage(for: urlError.code)
            } else {
                message = fallback
            }
        }
    }

    private static func connectionMessage(for code: URLError.Code) -> String {
        switch code {
        case .notConnectedToInternet:
            return "设备当前未联网，请检查网络后重试。"
        case .timedOut:
            return "连接内容服务超时，请稍后重试。"
        case .cannotFindHost, .dnsLookupFailed:
            return "无法解析内容服务的地址，请稍后重试。"
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .clientCertificateRejected, .clientCertificateRequired:
            return "与内容服务建立安全连接失败，请稍后重试。"
        case .networkConnectionLost:
            return "与内容服务的连接中断，请重试。"
        default:
            return "暂时无法连接内容服务，请稍后重试。"
        }
    }
}
