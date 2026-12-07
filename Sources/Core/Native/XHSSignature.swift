import Foundation

/// 一次签名请求的上下文：路径、方法、body
struct XHSSignContext {
    let path: String
    let method: String
    let body: Data?
}

/// 签名层：把「怎么拿到 x-s / shield / xy-common-params」这件事抽象出来。
/// 上层 API 调用只依赖这个协议，换实现（模板 / 伴生进程 / 本地复现）不用改调用方。
protocol XHSSigner: Sendable {
    var summary: String { get }
    func headers(for context: XHSSignContext) async throws -> [String: String]
}

enum XHSSignError: LocalizedError {
    case notConfigured
    case sidecarUnreachable(String)
    case templateMissingFields([String])

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "还没配置签名方式（抓包模板 / 伴生进程 / 本地复现）"
        case .sidecarUnreachable(let detail):
            return "伴生进程连不上：" + detail
        case .templateMissingFields(let fields):
            return "抓包模板缺字段：" + fields.joined(separator: "、")
        }
    }
}

/// ① 抓包模板：用一次真实请求的 header 当模板，只替换时间戳类字段。
/// 只在「签名不随请求变化」时可用，所以先用 Tools/analyze_capture.py 验证。
struct TemplateSigner: XHSSigner {
    let template: [String: String]
    /// 每请求都会变、必须替换的字段
    var timeSensitiveKeys: [String] = ["xy-tt", "x-t", "X-T", "timestamp"]

    var summary: String { "抓包模板（\(template.count) 个头）" }

    func headers(for context: XHSSignContext) async throws -> [String: String] {
        var result = template
        let now = String(Int(Date().timeIntervalSince1970 * 1000))
        for key in timeSensitiveKeys where result[key] != nil {
            result[key] = now
        }
        return result
    }
}

/// ② 伴生进程：越狱设备上跑一个本地服务，把签名转给原版 App 的 Frida 脚本。
/// 适合「签名算法逆不出来、但有一台越狱机」的情况。
struct SidecarSigner: XHSSigner {
    let baseURL: URL

    var summary: String { "伴生进程 \(baseURL.host() ?? "?")" }

    func headers(for context: XHSSignContext) async throws -> [String: String] {
        var request = URLRequest(url: baseURL.appendingPathComponent("sign"))
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = ["path": context.path, "method": context.method]
        if let body = context.body {
            payload["body"] = body.base64EncodedString()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
                throw XHSSignError.sidecarUnreachable("返回不是 header 字典")
            }
            return obj
        } catch let error as XHSSignError {
            throw error
        } catch {
            throw XHSSignError.sidecarUnreachable(error.localizedDescription)
        }
    }
}

/// ③ 未配置：明确报错，不静默失败
struct DisabledSigner: XHSSigner {
    var summary: String { "未配置签名" }
    func headers(for context: XHSSignContext) async throws -> [String: String] {
        throw XHSSignError.notConfigured
    }
}

enum SignatureFactory {
    /// JavaScriptCore 签名：原生内核默认路径，全程不创建 WKWebView
    static func native() -> XHSSigner { JSCSignerAdapter() }

    /// 网页签名：仅调试兜底，需要隐藏 WebView
    static func web(bridge: XHSWebBridge) -> XHSSigner {
        WebSigner(
            sign: { path, body in await bridge.webSignature(path: path, body: body) },
            isReady: { await bridge.waitUntilMounted(timeout: 3) }
        )
    }

    static func make(settings: AppSettings) -> XHSSigner {
        if let raw = settings.signatureTemplateJSON,
           let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           !dict.isEmpty {
            return TemplateSigner(template: dict)
        }
        if let url = settings.signatureSidecarURL {
            return SidecarSigner(baseURL: url)
        }
        return DisabledSigner()
    }
}
