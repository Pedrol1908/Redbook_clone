import Foundation

/// 原生接口自检：把「设备身份 / 会话 cookie / 签名 a1 / 四个关键接口的真实返回」一次性打出来。
///
/// 存在的理由：406 这类风控错误没法在模拟器上复现，只能靠真机把现场带回来。
/// 只在设置页手动触发，不在启动路径上，不创建 WKWebView。
enum NativeDiagnostics {
    struct Probe {
        let name: String
        let path: String
        let method: String
        let body: [String: Any]?
    }

    private static let probes: [Probe] = [
        Probe(name: "config", path: "/api/sns/web/v1/config", method: "POST", body: [:]),
        Probe(name: "homefeed", path: XHSEndpoints.homeFeed, method: "POST",
              body: XHSNativeClient.homeFeedPayload(cursor: nil, page: 1)),
        Probe(name: "search", path: XHSEndpoints.searchNotes, method: "POST", body: [
            "keyword": "美食", "page": 1, "page_size": 20,
            "search_id": "00000000-0000-0000-0000-000000000000", "sort": "general",
            "note_type": 0, "image_formats": ["jpg", "webp", "avif"]
        ]),
        Probe(name: "user/me", path: "/api/sns/web/v2/user/me", method: "GET", body: nil),
    ]

    // 统计最终请求上的字段，避免把签名器内部的输出误当成发送结果。
    static func requestSummary(_ request: URLRequest) -> String {
        let xs = request.value(forHTTPHeaderField: "x-s")?.utf8.count ?? 0
        let common = request.value(forHTTPHeaderField: "x-s-common")?.utf8.count ?? 0
        return "body=\(request.httpBody?.count ?? 0)B x-s=\(xs)B common=\(common)B"
    }

    static func report(accountId: String?) async -> String {
        var lines: [String] = []

        let a1 = DeviceFingerprint.a1
        let signed = JSCSigner.shared.signedIdentity
        lines.append("== 设备身份 ==")
        lines.append("JSC 和本机 a1：\(signed.isEmpty ? "未初始化" : (signed == a1 ? "一致" : "不一致"))")
        lines.append("")

        let cookies = NativeSession.cookies(for: accountId)
        let names = cookies.map(\.name).sorted()
        lines.append("== 会话 ==")
        lines.append("已选择账号=\(accountId == nil ? "否" : "是")")
        lines.append("cookie=\(names.isEmpty ? "(空)" : names.joined(separator: ","))")
        lines.append("有 web_session=\(NativeSession.webSession(in: cookies) == nil ? "否" : "是")")
        lines.append("")

        lines.append("== 纯 Swift 签名自检 ==")
        lines.append(XhsSigner.selfTest())
        let loginSteps = SignTrace.dump.filter { $0.contains(" HTTP ") }
        if !loginSteps.isEmpty {
            lines.append("")
            lines.append("== 最近登录请求 ==")
            lines.append(contentsOf: loginSteps)
        }
        lines.append("")

        lines.append("== 接口自检 ==")
        for probe in probes {
            lines.append(await run(probe, cookies: cookies))
            if probe.path == XHSEndpoints.homeFeed {
                lines.append(await run(probe, cookies: cookies, signer: SignatureFactory.native(), tag: "jsc"))
            }
        }
        lines.append("")
        lines.append("== 签名引擎 ==")
        lines.append("内核在用：" + SignatureFactory.swiftNative().summary)
        lines.append("对照：" + SignatureFactory.native().summary)
        return lines.joined(separator: "\n")
    }

    private static func run(
        _ probe: Probe,
        cookies: [HTTPCookie],
        signer: any XHSSigner = SignatureFactory.swiftNative(),
        tag: String = "swift"
    ) async -> String {
        do {
            var request = try await NativeSession.request(
                baseURL: URL(string: "https://edith.xiaohongshu.com")!,
                path: probe.path, method: probe.method, body: probe.body, cookies: cookies, signer: signer
            )
            request.timeoutInterval = 15
            if probe.name != "user/me" {
                request.setValue("https://www.xiaohongshu.com/explore", forHTTPHeaderField: "Referer")
            }
            let (data, response) = try await NativeSession.makeSession().data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = try? JSONDecoder().decode(JSONValue.self, from: data)
            let code = json?["code"]?.intValue.map { String($0) } ?? "未知"
            var summary = "[\(tag)] \(probe.name)：HTTP \(status)  code=\(code)  \(requestSummary(request))"
            if let guest = json?["data"]?["guest"]?.boolValue { summary += "  guest=\(guest)" }
            if let count = json?["data"]?["items"]?.arrayValue?.count { summary += "  条数=\(count)" }
            return summary
        } catch {
            return "\(probe.name)：请求没发出去 —— \(error.localizedDescription)"
        }
    }
}
