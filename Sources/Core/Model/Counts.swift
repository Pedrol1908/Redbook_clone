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
            // 「万、千、亿」也满足 isNumber，会混入数字串导致 Double 解析失败。
            if let digit = ch.wholeNumberValue, (0...9).contains(digit) {
                digits += String(digit)
                continue
            }
            if (ch == "." || ch == "．"), !dot {
                digits.append(".")
                dot = true
                continue
            }
            break
        }
        guard let value = Double(digits), value.isFinite else { return 0 }

        let lower = text.lowercased()
        let scaled: Double
        if text.contains("亿") || text.contains("億") { scaled = value * 100_000_000 }
        else if text.contains("万") || text.contains("萬") || lower.contains("w") { scaled = value * 10_000 }
        else if text.contains("千") || lower.contains("k") { scaled = value * 1_000 }
        else { scaled = value }

        // 越界不能直接 Int()，会 trap
        guard scaled >= -9.2e18, scaled <= 9.2e18 else { return 0 }
        return Int(scaled.rounded())
    }

    static func parse(_ value: JSONValue?) -> Int {
        guard let value else { return 0 }
        if let number = value.intValue { return number }
        return parse(value.stringValue)
    }
}
