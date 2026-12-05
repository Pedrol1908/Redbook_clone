import Darwin
import Foundation

/// 崩溃留痕：把未捕获异常与信号写进 Caches，设置页的「WebView 资源占用」里能看到。
/// 设备上闪退时没有 Xcode，这一份日志是唯一能定位的证据。
enum CrashReporter {
    private static let fileName = "xhsclone-crash.log"
    private static let signals: [Int32] = [SIGILL, SIGABRT, SIGSEGV, SIGBUS, SIGTRAP, SIGFPE]

    static var logURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent(fileName)
    }

    static func install() {
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.joined(separator: "\n")
            CrashReporter.write("未捕获异常 \(exception.name.rawValue): \(exception.reason ?? "")\n\(stack)")
        }
        for sig in signals {
            signal(sig, handle)
        }
    }

    private static let handle: @convention(c) (Int32) -> Void = { sig in
        var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
        let count = backtrace(&frames, 64)
        var stack = ""
        if let symbols = backtrace_symbols(&frames, count) {
            for index in 0..<Int(count) {
                if let symbol = symbols[index] {
                    stack += String(cString: symbol)
                    stack += "\n"
                }
            }
            free(symbols)
        }
        CrashReporter.write("信号 \(sig)\n\(stack)")
        signal(sig, SIG_DFL)
        raise(sig)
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
}
