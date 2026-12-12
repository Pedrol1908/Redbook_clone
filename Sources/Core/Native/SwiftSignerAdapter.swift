import Foundation

/// 纯 Swift 签名适配器：把 XhsSigner 接进 XHSSigner 契约。
///
/// 分工：
///   - x-s / x-t：每次请求由纯 Swift 现算，不经过 JavaScriptCore
///   - x-s-common：设备指纹，按 a1 稳定，首次从 JSCSigner 取一次后长期缓存
///
/// 之所以不整体替换 JSCSigner：x-s-common 依赖官方 fe 包里的指纹采集，
/// 那部分用 JS 跑更省事，且只需算一次。
struct SwiftSignerAdapter: XHSSigner {
    var summary: String { "纯 Swift 签名（x-s 自算 / x-s-common 按 a1 缓存）" }

    func headers(for context: XHSSignContext) async throws -> [String: String] {
        let a1 = DeviceFingerprint.a1
        var out: [String: String] = [:]

        if context.method.uppercased() == "POST" {
            let body = context.body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let sig = XhsSigner.sign(uri: context.path, body: body, a1: a1)
            out["x-s"] = sig.xs
            out["x-t"] = sig.xt
        } else {
            let sig = XhsSigner.sign(uri: context.path, query: [], a1: a1)
            out["x-s"] = sig.xs
            out["x-t"] = sig.xt
        }

        let common = await XhsCommonStore.shared.value(for: a1)
        if let common {
            out["x-s-common"] = common
        }
        SignTrace.record("\(context.method) \(context.path) body=\(context.body?.count ?? 0)B x-s=\(out["x-s"]?.count ?? 0)字 common=\(common?.count ?? 0)字 a1=\(a1.suffix(6))")
        return out
    }
}

/// 最近几次签名的现场，供设置页自检读取。
/// 406 这类错误只能在真机上复现，把「签的是什么、签出来多长」带回来最有价值。
enum SignTrace {
    private static let lock = NSLock()
    private static var entries: [String] = []

    static func record(_ line: String) {
        lock.lock()
        entries.append(line)
        if entries.count > 5 { entries.removeFirst() }
        lock.unlock()
    }

    static var dump: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

/// x-s-common 缓存：它是设备指纹，不随时间变化，取一次即可复用。
///
/// 实测：把上一次的 x-s-common 配上全新的 x-s 仍然 code = 0。
final class XhsCommonStore {
    static let shared = XhsCommonStore()

    private var cache: [String: String] = [:]
    private let lock = NSLock()

    static func commonHeader(in headers: [String: String]) -> String? {
        // HTTP 字段名不区分大小写，但 JS 返回的是普通字典。
        headers.first {
            $0.key.caseInsensitiveCompare("x-s-common") == .orderedSame && !$0.value.isEmpty
        }?.value
    }

    func value(for a1: String) async -> String? {
        lock.lock()
        let hit = cache[a1]
        lock.unlock()
        if let hit { return hit }

        guard let headers = try? await JSCSigner.shared.sign(
                path: "/api/sns/web/v1/homefeed",
                body: JSCSigner.homeFeedBody),
              let common = Self.commonHeader(in: headers) else {
            return nil
        }
        lock.lock()
        cache[a1] = common
        lock.unlock()
        return common
    }

    /// 网页登录时顺手拿到的 x-s-common 可以直接注入，省掉首次 JSC 调用。
    func seed(a1: String, common: String) {
        lock.lock()
        cache[a1] = common
        lock.unlock()
    }
}
