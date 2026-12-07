import Foundation
import JavaScriptCore

/// 用 JavaScriptCore 跑官方 fe-login 包（635 个模块），产出 X-s / X-S-Common。
/// 全程不碰 WebKit：签名由官方 JS 自己算，网络由 URLSession 自己发。
final class JSCSigner {
    static let shared = JSCSigner()

    struct BootReport {
        var modules: Int = 0
        var installed: Bool = false
        var error: String?
    }

    private let queue = DispatchQueue(label: "com.example.xhsclone.signer")
    private let lock = NSLock()
    private var ctx: JSContext?
    private var boot = BootReport()
    private var didBoot = false
    private var pending: [String: (String) -> Void] = [:]
    private var seq = 0

    private func nextId() -> String {
        lock.lock(); defer { lock.unlock() }
        seq += 1
        return "s\(seq)"
    }

    // MARK: - 启动

    @discardableResult
    func bootstrap() -> BootReport {
        queue.sync {
            if didBoot { return }
            didBoot = true

            guard let runtimeURL = Bundle.main.url(forResource: "runtime", withExtension: "js", subdirectory: "Signer")
                    ?? Bundle.main.url(forResource: "runtime", withExtension: "js"),
                  let runtime = try? String(contentsOf: runtimeURL, encoding: .utf8) else {
                boot.error = "找不到 runtime.js"
                return
            }
            guard let modulesURL = Bundle.main.url(forResource: "fe_modules", withExtension: "json", subdirectory: "Signer")
                    ?? Bundle.main.url(forResource: "fe_modules", withExtension: "json"),
                  let modulesJSON = try? String(contentsOf: modulesURL, encoding: .utf8) else {
                boot.error = "找不到 fe_modules.json"
                return
            }

            guard let context = JSContext() else {
                boot.error = "JSContext 创建失败"
                return
            }
            context.exceptionHandler = { _, exception in
                CrashReporter.mark("jsc exception: \(exception?.toString() ?? "-")")
            }

            let done: @convention(block) (String, String) -> Void = { [weak self] id, json in
                guard let self else { return }
                self.lock.lock()
                let handler = self.pending.removeValue(forKey: id)
                self.lock.unlock()
                handler?(json)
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

            _ = context.evaluateScript(runtime)
            let result = context.objectForKeyedSubscript("__xhsSignerInit")?.call(withArguments: [modulesJSON])
            if let json = result?.toString(), let data = json.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                boot.modules = obj["modules"] as? Int ?? 0
                boot.installed = obj["installed"] as? Bool ?? false
                boot.error = obj["error"] as? String
            } else {
                boot.error = "初始化返回值异常：\(result?.toString() ?? "nil")"
            }
            ctx = context
        }
        return boot
    }

    // MARK: - 签名

    func sign(path: String, body: String, timeout: TimeInterval = 10) -> Result<[String: String], Error> {
        let report = bootstrap()
        guard report.installed else {
            return .failure(NSError(domain: "JSCSigner", code: 1,
                                    userInfo: [NSLocalizedDescriptionKey: report.error ?? "SDK 未安装"]))
        }

        let id = nextId()
        let sem = DispatchSemaphore(value: 0)
        var payload: String?

        lock.lock()
        pending[id] = { json in payload = json; sem.signal() }
        lock.unlock()

        queue.sync {
            _ = ctx?.objectForKeyedSubscript("__xhsSign")?.call(withArguments: [path, body, id])
        }

        if sem.wait(timeout: .now() + timeout) == .timedOut {
            lock.lock(); pending[id] = nil; lock.unlock()
            return .failure(NSError(domain: "JSCSigner", code: 2,
                                    userInfo: [NSLocalizedDescriptionKey: "签名超时（拦截器没有返回）"]))
        }

        guard let json = payload, let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(NSError(domain: "JSCSigner", code: 3,
                                    userInfo: [NSLocalizedDescriptionKey: "签名返回无法解析"]))
        }
        if let err = obj["error"] as? String {
            return .failure(NSError(domain: "JSCSigner", code: 4, userInfo: [NSLocalizedDescriptionKey: err]))
        }
        let headers = obj["headers"] as? [String: String] ?? [:]
        return .success(headers)
    }

    // MARK: - 自检（签名 + 真实请求）

    static let homeFeedBody = """
    {"cursor_score":"","num":18,"refresh_type":1,"note_index":0,"unread_begin_note_id":"","unread_end_note_id":"","unread_note_count":0,"category":"homefeed_recommend","search_key":"","need_num":18,"image_formats":["jpg","webp","avif"]}
    """

    func selfTest() -> String {
        var lines: [String] = []
        let report = bootstrap()
        lines.append("模块 \(report.modules) · 安装 \(report.installed ? "成功" : "失败")")
        if let err = report.error { lines.append("初始化错误：\(err)") }

        switch sign(path: "/api/sns/web/v1/homefeed", body: Self.homeFeedBody) {
        case .failure(let error):
            lines.append("签名失败：\(error.localizedDescription)")
            return lines.joined(separator: "\n")
        case .success(let headers):
            let keys = headers.keys.sorted()
            lines.append("签名头 \(keys.count) 个：\(keys.joined(separator: ", "))")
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
            lines.append(httpProbe(headers: headers))
            return lines.joined(separator: "\n")
        }
    }

    private func httpProbe(headers: [String: String]) -> String {
        guard let url = URL(string: "https://edith.xiaohongshu.com/api/sns/web/v1/homefeed") else {
            return "HTTP：URL 构造失败"
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Self.homeFeedBody.data(using: .utf8)
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "content-type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "accept")
        request.setValue("https://www.xiaohongshu.com", forHTTPHeaderField: "origin")
        request.setValue("https://www.xiaohongshu.com/", forHTTPHeaderField: "referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "user-agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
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
        _ = sem.wait(timeout: .now() + 15)
        return "HTTP \(status)\n响应：\(snippet)"
    }
}
