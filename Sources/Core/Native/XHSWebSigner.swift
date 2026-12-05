import Foundation

/// 网页签名器：不越狱、不逆 KasaSDK。
///
/// 原理：小红书网页版自己的签名函数就活在页面里（signConfig 那个混淆脚本注册的全局函数）。
/// 我们把它找出来、直接调用，拿到 X-s / X-t，再用 URLSession 发原生请求。
/// 签名永远和官方页面同版本，不需要复刻算法。
struct WebSigner: XHSSigner {
    /// 由桥提供：给定 path 和 body，返回签名头
    let sign: (String, String) async -> [String: String]
    /// 桥是否已就绪
    let isReady: () async -> Bool

    var summary: String { "网页签名（页面内函数）" }

    func headers(for context: XHSSignContext) async throws -> [String: String] {
        guard await isReady() else {
            throw XHSSignError.sidecarUnreachable("隐藏 WebView 未就绪")
        }
        let body = context.body.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let result = await sign(context.path, body)
        guard !result.isEmpty, result["X-s"] != nil || result["x-s"] != nil else {
            throw XHSSignError.templateMissingFields(["X-s", "X-t"])
        }
        return result
    }
}

/// 签名自检结果，给设置页显示
struct WebSignerProbe {
    var found: Bool = false
    var functionName: String = ""
    var headerKeys: [String] = []
    var sample: String = ""
    var message: String = ""

    init(raw: String) {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            message = "页面没有返回"
            return
        }
        found = (obj["found"] as? Bool) ?? false
        functionName = (obj["name"] as? String) ?? ""
        headerKeys = (obj["keys"] as? [String]) ?? []
        sample = (obj["sample"] as? String) ?? ""
        message = (obj["message"] as? String) ?? ""
    }
}
