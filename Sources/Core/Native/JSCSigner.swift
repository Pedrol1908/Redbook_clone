import Foundation
import JavaScriptCore

/// 用 JavaScriptCore 跑官方 fe-login 包（635 个模块），产出 X-s / X-S-Common。
/// 全程不碰 WebKit：签名由官方 JS 自己算，网络由 URLSession 自己发。
/// 所有等待都有上限，JS 卡死也不会让界面停在「运行中」。
final class JSCSigner {
    static let shared = JSCSigner()

    static let homeFeedBody = """
    {"cursor_score":"","num":18,"refresh_type":1,"note_index":0,"unread_begin_note_id":"","unread_end_note_id":"","unread_note_count":0,"category":"homefeed_recommend","search_key":"","need_num":18,"image_formats":["jpg","webp","avif"]}
    """

    private let queue = DispatchQueue(label: "com.example.xhsclone.signer")
    private let lock = NSLock()
    private var ctx: JSContext?
    private var pending: [String: (String) -> Void] = [:]
    private var seq = 0
    private var prepared = false
    private var initJSON = ""
    private var lastStage = "未开始"
    /// 初始化时注入 JS 的 a1；与当前设备身份不一致时必须重建，否则签名与 cookie 的 a1 对不上（服务端 406）
    private var signedA1 = ""

    /// 当前 JSContext 里注入的 a1（诊断用）：与 DeviceFingerprint.a1 不一致，签名和 cookie 就对不上
    var signedIdentity: String {
        lock.lock(); defer { lock.unlock() }
        return signedA1
    }

    // MARK: - 基础设施

    private func nextId() -> String {
        lock.lock(); defer { lock.unlock() }
        seq += 1
        return "s\(seq)"
    }

    private func complete(_ id: String, _ json: String) {
        lock.lock()
        let handler = pending.removeValue(forKey: id)
        lock.unlock()
        handler?(json)
    }

    private func loadString(_ name: String, _ ext: String) -> String? {
        let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Signer")
            ?? Bundle.main.url(forResource: name, withExtension: ext)
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text
    }

    /// 只在签名队列上调用
    private func prepareOnQueue() -> String {
        // 登录后 DeviceFingerprint.adopt 会把官方 a1 接管过来；a1 一变，旧 JSContext 里的 document.cookie 就过期了
        if prepared, signedA1 != DeviceFingerprint.a1 {
            ctx = nil
            prepared = false
            initJSON = ""
        }
        if prepared { return initJSON }
        guard let context = JSContext() else { return "JSContext 创建失败" }

        let done: @convention(block) (String, String) -> Void = { [weak self] id, json in
            self?.complete(id, json)
        }
        context.setObject(unsafeBitCast(done, to: AnyObject.self), forKeyedSubscript: "__nativeSignerDone" as NSString)

        // JSC 没有定时器：SDK 里任何 Promise.race(超时) 都靠这里推进
        let setTimer: @convention(block) (String, Double) -> Void = { [weak self] id, ms in
            guard let self else { return }
            let delay = max(0, ms) / 1000.0
            self.queue.asyncAfter(deadline: .now() + delay) {
                _ = self.ctx?.objectForKeyedSubscript("__nativeTimerFire")?.call(withArguments: [id])
            }
        }
        context.setObject(unsafeBitCast(setTimer, to: AnyObject.self), forKeyedSubscript: "__nativeSetTimer" as NSString)

        // 阶段打点：超时的时候能说清卡在哪一步
        let stageBlock: @convention(block) (String) -> Void = { [weak self] name in
            guard let self else { return }
            self.lock.lock(); self.lastStage = name; self.lock.unlock()
        }
        context.setObject(unsafeBitCast(stageBlock, to: AnyObject.self), forKeyedSubscript: "__nativeStage" as NSString)

        guard let runtime = loadString("runtime", "js") else { return "找不到 runtime.js" }
        _ = context.evaluateScript(runtime)

        // 安全脚本前置：ds + 三个 as 脚本定义 window._webmsxyw（等价于官方 signer 页面的脚本顺序）
        for name in ["acs_ds", "acs_04b", "acs_a9ef", "acs_6545"] {
            if let code = loadString(name, "js") {
                _ = context.evaluateScript(code)
            }
        }

        // 设备身份注入：a1 / webId 持久化，JS 侧写入 document.cookie / localStorage
        let env: [String: String] = [
            "a1": DeviceFingerprint.a1,
            "webId": DeviceFingerprint.webId,
            "b1": DeviceFingerprint.b1,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: env),
           let json = String(data: data, encoding: .utf8) {
            _ = context.objectForKeyedSubscript("__xhsSetEnv")?.call(withArguments: [json])
        }

        guard let modules = loadString("fe_modules", "json") else { return "找不到 fe_modules.json" }

        let result = context.objectForKeyedSubscript("__xhsSignerInit")?.call(withArguments: [modules])
        ctx = context
        prepared = true
        signedA1 = DeviceFingerprint.a1
        initJSON = result?.toString() ?? "nil"
        return initJSON
    }

    // MARK: - 自检

    func selfTest(cookieHeader: String = "") -> String {
        var lines: [String] = []
        let id = nextId()
        let sem = DispatchSemaphore(value: 0)
        var payload = ""

        lock.lock()
        pending[id] = { json in payload = json; sem.signal() }
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            let initResult = self.prepareOnQueue()
            guard self.prepared, let context = self.ctx else {
                self.complete(id, "{\"error\":\"初始化失败：\(initResult)\"}")
                return
            }
            _ = context.objectForKeyedSubscript("__xhsSign")?
                .call(withArguments: ["/api/sns/web/v1/homefeed", Self.homeFeedBody, id])
        }

        if sem.wait(timeout: .now() + 30) == .timedOut {
            lock.lock(); pending[id] = nil; let stage = lastStage; lock.unlock()
            return "超时（30 秒）。卡在阶段：\(stage)\n这条发我。"
        }

        // 初始化摘要
        if let data = initJSON.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let modules = obj["modules"] as? Int ?? 0
            let installed = obj["installed"] as? Bool ?? false
            lines.append("模块 \(modules) · 安装 \(installed ? "成功" : "失败")")
            if let err = obj["error"] as? String, !err.isEmpty { lines.append("初始化错误：\(err)") }
        } else {
            lines.append("初始化返回：\(initJSON.prefix(120))")
        }

        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            lines.append("签名返回无法解析：\(payload.prefix(160))")
            return lines.joined(separator: "\n")
        }
        if let err = obj["error"] as? String {
            lines.append("签名失败：\(err)")
            return lines.joined(separator: "\n")
        }

        let headers = obj["headers"] as? [String: String] ?? [:]
        if let note = obj["note"] as? String { lines.append("备注：\(note)") }
        if let stage = obj["stage"] as? String { lines.append("阶段：\(stage)") }
        lines.append("签名头 \(headers.count) 个：\(headers.keys.sorted().joined(separator: ", "))")

        if let xs = headers["X-s"] ?? headers["x-s"] {
            lines.append("X-s：\(String(xs.prefix(28)))…（\(xs.count) 字节）")
        } else {
            lines.append("X-s：缺失")
        }
        if let common = headers["X-S-Common"] ?? headers["x-s-common"] {
            lines.append("X-S-Common：\(String(common.prefix(24)))…（\(common.count) 字节）")
        } else {
            lines.append("X-S-Common：缺失")
        }

        lines.append(httpProbe(headers: headers, cookieHeader: cookieHeader))
        return lines.joined(separator: "\n")
    }

    // MARK: - 对外签名

    /// 给原生请求生成签名头：path 包含 query，body 传原始 JSON 字符串。
    /// 全程在串行签名队列执行；官方 JS 卡死时最多等 20 秒。
    func sign(path: String, body: String) async throws -> [String: String] {
        let id = nextId()
        let result: String = await withCheckedContinuation { continuation in
            lock.lock()
            pending[id] = { json in continuation.resume(returning: json) }
            lock.unlock()

            queue.async { [self] in
                let initResult = prepareOnQueue()
                guard prepared, let context = ctx else {
                    complete(id, "{\"error\":\"初始化失败：\(initResult)\"}")
                    return
                }
                _ = context.objectForKeyedSubscript("__xhsSign")?
                    .call(withArguments: [path, body, id])
            }

            queue.asyncAfter(deadline: .now() + 20) { [self] in
                complete(id, "{\"error\":\"签名超时\"}")
            }
        }

        guard let data = result.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw XHSSignError.sidecarUnreachable("签名返回无法解析")
        }
        if let error = object["error"] as? String {
            throw XHSSignError.sidecarUnreachable(error)
        }
        let headers = object["headers"] as? [String: String] ?? [:]
        guard !headers.isEmpty else {
            throw XHSSignError.templateMissingFields(["X-s", "X-S-Common"])
        }
        return headers
    }

    // MARK: - 真实请求探针

    private func httpProbe(headers: [String: String], cookieHeader: String, path: String = "/api/sns/web/v1/homefeed", body: String = JSCSigner.homeFeedBody) -> String {
        guard let url = URL(string: "https://edith.xiaohongshu.com" + path) else {
            return "HTTP：URL 构造失败"
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body.data(using: .utf8)
        request.timeoutInterval = 12
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "content-type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "accept")
        request.setValue("https://www.xiaohongshu.com", forHTTPHeaderField: "origin")
        request.setValue("https://www.xiaohongshu.com/", forHTTPHeaderField: "referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "user-agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let sem = DispatchSemaphore(value: 0)
        var status = -1
        var snippet = ""
        URLSession.shared.dataTask(with: request) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if let data, let text = String(data: data, encoding: .utf8) {
                snippet = String(text.prefix(160))
            }
            sem.signal()
        }.resume()
        if sem.wait(timeout: .now() + 15) == .timedOut { return "HTTP：请求超时" }
        return "HTTP \(status)\n响应：\(snippet)"
    }
}
