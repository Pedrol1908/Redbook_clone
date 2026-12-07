import Foundation

/// JSCSigner → XHSSigner 适配器。
/// 全程 JavaScriptCore 内执行官方 fe-login 签名，不创建 WKWebView。
struct JSCSignerAdapter: XHSSigner {
    var summary: String { "官方 fe-login JS（JavaScriptCore）" }

    func headers(for context: XHSSignContext) async throws -> [String: String] {
        let body = context.body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return try await JSCSigner.shared.sign(path: context.path, body: body)
    }
}
