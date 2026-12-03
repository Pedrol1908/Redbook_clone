import Foundation

protocol TokenProviding {
    /// 中转服务地址（App 只认自己的域名）。
    var baseURL: URL { get }
    /// 中转服务要求的鉴权头（可选）。
    var authorization: String? { get }
}

/// 生产环境：读 Info.plist 里的 RelayBaseURL，Token 只存在中转服务里。
struct RelayTokenProvider: TokenProviding {
    let settings: AppSettings
    var baseURL: URL { settings.relayBaseURL }
    var authorization: String? { nil }
}

