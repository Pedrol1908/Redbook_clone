import Foundation

/// 崩溃留痕：把未捕获的 Objective-C 异常和启动阶段打点写进 Documents。
/// 放在 Documents 是为了 App 起不来时也能从「文件」App / Finder 里把日志取出来。
enum CrashReporter {
    private static let fileName = "xhsclone-crash.log"
    private static let maxBytes = 256 * 1024

    static var logURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent(fileName)
    }

    static func install() {
        // 只接管 Objective-C 异常。
        // 绝对不要装 SIGSEGV / SIGBUS / SIGILL / SIGTRAP 处理器：
        // WebKit 的 JavaScriptCore 靠这些信号处理 JIT 的 guard page，一旦被覆盖，
        // 隐藏 WebView 一加载页面就会崩 —— 表现就是「一打开就闪退」。
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.joined(separator: "\n")
            CrashReporter.write("未捕获异常 \(exception.name.rawValue): \(exception.reason ?? "")\n\(stack)")
        }
        trimIfNeeded()
    }

    /// 启动阶段打点：崩了以后看最后一条就知道卡在哪一步
    static func mark(_ text: String) {
        write("· " + text)
    }

    static func write(_ text: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "=== \(stamp) ===\n\(text)\n"
        let url = logURL
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func read() -> String? {
        try? String(contentsOf: logURL, encoding: .utf8)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: logURL)
    }

    private static func trimIfNeeded() {
        let url = logURL
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
              size > maxBytes else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
