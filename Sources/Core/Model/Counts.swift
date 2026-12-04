import Foundation

/// 官方计数有好几种写法：「7万」「1.2万」「2012」「1,234」，
/// JSONValue.intValue 遇到「7万」直接返回 nil，界面上就全是 0。
enum CountParser {
    static func parse(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")
        guard !text.isEmpty else { return 0 }

        var digits = ""
        var dot = false
        for ch in text {
            if ch.isNumber {
                digits.append(ch)
                continue
            }
            if ch == ".", !dot {
                digits.append(ch)
                dot = true
                continue
            }
            break
        }
        guard let value = Double(digits) else { return 0 }

        let lower = text.lowercased()
        if text.contains("亿") { return Int(value * 100_000_000) }
        if text.contains("万") || lower.contains("w") { return Int(value * 10_000) }
        if text.contains("千") || lower.contains("k") { return Int(value * 1_000) }
        return Int(value)
    }

    static func parse(_ value: JSONValue?) -> Int {
        guard let value else { return 0 }
        if let number = value.intValue { return number }
        return parse(value.stringValue)
    }
}
