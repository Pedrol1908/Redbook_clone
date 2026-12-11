import Foundation

/// 一次签名请求的上下文：路径、方法、body
struct XHSSignContext {
    let path: String
    let method: String
    let body: Data?
}

/// 签名层：把「怎么拿到 x-s / shield / xy-common-params」这件事抽象出来。
protocol XHSSigner: Sendable {
    var summary: String { get }
    func headers(for context: XHSSignContext) async throws -> [String: String]
}

enum XHSSignError: LocalizedError {
    case sidecarUnreachable(String)
    case templateMissingFields([String])

    var errorDescription: String? {
        switch self {
        case .sidecarUnreachable(let detail):
            return "伴生进程连不上：" + detail
        case .templateMissingFields(let fields):
            return "抓包模板缺字段：" + fields.joined(separator: "、")
        }
    }
}

enum SignatureFactory {
    static func native() -> XHSSigner { JSCSignerAdapter() }

    /// 纯 Swift 签名：x-s 由 XhsSigner 现算，x-s-common 按 a1 缓存。
    /// 已在真实接口验证（homefeed code = 0），无需 JavaScriptCore 常驻。
    static func swiftNative() -> XHSSigner { SwiftSignerAdapter() }
}
