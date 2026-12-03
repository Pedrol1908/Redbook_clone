import Foundation

enum APIError: LocalizedError {
    case badURL
    case http(Int)
    case business(code: Int, message: String?)
    case decoding(String)
    case transport(String)
    case missingToken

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
