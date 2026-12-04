import Foundation

protocol TokenProviding {
    /// 中转服务地址（App 只认自己的域名）。
    var baseURL: URL { get }
    /// 中转服务要求的 x-app-key（可选；JustOneAPI Token 只在中转服务里）。
    var appKey: String? { get }
}

/// 生产环境：读 Info.plist 里的 RelayBaseURL / RelayAppKey。
struct RelayTokenProvider: TokenProviding {
    let settings: AppSettings

    var baseURL: URL { settings.relayBaseURL }

    var appKey: String? {
        let key = settings.relayAppKey
        return key.isEmpty ? nil : key
    }
}
