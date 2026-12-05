import Foundation

/// 第三方接口的 data 结构会随版本变化（README 明确说不保证字段位置），
/// 所以不做严格 Codable，而是先落成 JSONValue 再按候选键取值。
enum JSONValue: Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Double.self) { self = .number(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([JSONValue].self) { self = .array(v); return }
        if let v = try? c.decode([String: JSONValue].self) { self = .object(v); return }
        self = .null
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    /// 按候选键依次尝试，命中即返回（应对 items/list/notes 这类同义字段）。
    func first(_ keys: String...) -> JSONValue? {
        for k in keys {
            if let v = self[k], v != .null { return v }
        }
        return nil
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        default: return nil
        }
    }

    var intValue: Int? {
        switch self {
        case .number(let n):
            // 超界或非有限值直接返回 nil：Int(Double) 越界会 trap，整个 App 闪退
            guard n.isFinite, n >= -9.2e18, n <= 9.2e18 else { return nil }
            return Int(n)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s):
            let lower = s.lowercased()
            if lower == "true" || lower == "1" { return true }
            if lower == "false" || lower == "0" || lower == "none" { return false }
            return nil
        default: return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    var urlValue: URL? {
        guard let s = stringValue, !s.isEmpty else { return nil }
        // 官方 CDN 的图片地址会带 `|`（imageMogr2），直接 URL(string:) 可能返回 nil
        return URL(xhsSafe: s)
    }
}

extension JSONValue: Equatable {}

/// 统一信封：{ "code": 0, "data": ... }
struct APIEnvelope {
    let code: Int
    let message: String?
    let data: JSONValue

    init(json: JSONValue) {
        code = json["code"]?.intValue ?? -1
        message = json.first("message", "msg")?.stringValue
        data = json["data"] ?? .null
    }

    var isSuccess: Bool { code == 0 }
}
