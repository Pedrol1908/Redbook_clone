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
        let body: String?
    }

    private static let probes: [Probe] = [
        Probe(name: "config", path: "/api/sns/web/v1/config", method: "POST", body: "{}"),
        Probe(name: "homefeed", path: "/api/sns/web/v1/homefeed", method: "POST", body: """
        {"cursor_score":"","num":20,"refresh_type":1,"note_index":0,"unread_begin_note_id":"","unread_end_note_id":"","unread_note_count":0,"category":"homefeed_recommend","search_key":"","need_num":20,"need_filter_image":false,"image_formats":["jpg","webp","avif"]}
        """),
        Probe(name: "search", path: "/api/sns/web/v1/search/notes", method: "POST", body: """
        {"keyword":"美食","page":1,"page_size":20,"search_id":"00000000-0000-0000-0000-000000000000","sort":"general","note_type":0,"image_formats":["jpg","webp","avif"]}
        """),
        Probe(name: "user/me", path: "/api/sns/web/v2/user/me", method: "GET", body: nil),
    ]

    static func report(accountId: String?) async -> String {
        var lines: [String] = []

        let a1 = DeviceFingerprint.a1
        let signed = JSCSigner.shared.signedIdentity
        lines.append("== 设备身份 ==")
        lines.append("登录引擎和本机 a1：\(signed.isEmpty ? "未初始化" : (signed == a1 ? "一致" : "不一致"))")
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
        for entry in SignTrace.dump { lines.append("  \(entry)") }
        lines.append("")

        lines.append("== 接口（纯 Swift 签名）==")
        for probe in probes {
            lines.append(await run(probe, cookies: cookies))
        }

        // 同一份 body、同一套 cookie，换签名器再打一次 homefeed。
        // 两个结果不一样就说明是签名器的问题；一样就说明问题不在签名。
        if let feed = probes.first(where: { $0.name == "homefeed" }) {
            lines.append("")
            lines.append("== homefeed 双签名器对照 ==")
            lines.append(await run(feed, cookies: cookies, signer: SignatureFactory.swiftNative(), tag: "swift"))
            lines.append(await run(feed, cookies: cookies, signer: SignatureFactory.native(), tag: "jsc"))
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
        let bodyData = probe.body.flatMap { $0.data(using: .utf8) }
        do {
            let headers = try await signer
                .headers(for: XHSSignContext(path: probe.path, method: probe.method, body: bodyData))
            guard let url = URL(string: "https://edith.xiaohongshu.com" + probe.path) else {
                return "\(probe.name)：URL 拼不出来"
            }
            var request = URLRequest(url: url)
            request.httpMethod = probe.method
            request.httpBody = bodyData
            request.timeoutInterval = 15
            BrowserHeaders.apply(to: &request, hasBody: bodyData != nil)
            request.setValue("https://www.xiaohongshu.com/explore", forHTTPHeaderField: "Referer")
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            let cookieHeader = NativeSession.cookieHeader(cookies)
            if !cookieHeader.isEmpty {
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }

            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.httpCookieStorage = nil
            config.timeoutIntervalForRequest = 15
            let (data, response) = try await URLSession(configuration: config).data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = try? JSONDecoder().decode(JSONValue.self, from: data)
            let code = json?["code"]?.intValue.map { String($0) } ?? "未知"
            var summary = "[\(tag)] \(probe.name)：HTTP \(status)  code=\(code)"
            if let guest = json?["data"]?["guest"]?.boolValue { summary += "  guest=\(guest)" }
            if let count = json?["data"]?["items"]?.arrayValue?.count { summary += "  条数=\(count)" }
            return summary
        } catch {
            return "\(probe.name)：请求没发出去 —— \(error.localizedDescription)"
        }
    }
}
