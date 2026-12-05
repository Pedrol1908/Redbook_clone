import Foundation
import Security

/// 设备参数：a1 / webId / 设备 id。
/// 原生接口会校验这些值，所以必须持久化——每次重新随机会被判成新设备，风控更严。
enum DeviceFingerprint {
    private static let a1Key = "xhs.device.a1"
    private static let webIdKey = "xhs.device.webid"
    private static let deviceIdKey = "xhs.device.id"

    static var a1: String { persisted(a1Key, length: 52) }
    static var webId: String { persisted(webIdKey, length: 32) }
    static var deviceId: String { persisted(deviceIdKey, length: 36) }

    private static func persisted(_ key: String, length: Int) -> String {
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let value = randomHex(length: length)
        UserDefaults.standard.set(value, forKey: key)
        return value
    }

    private static func randomHex(length: Int) -> String {
        let chars = Array("0123456789abcdef")
        var result = ""
        for _ in 0..<length {
            result.append(chars[Int.random(in: 0..<chars.count)])
        }
        return result
    }

    /// 常用公共参数（xy-common-params / xy-platform-info 的原料）
    static var commonParams: [String: String] {
        [
            "platform": "ios",
            "app_id": "xhs-pc-web",
            "version": "9.57",
            "device_id": deviceId,
            "a1": a1,
            "webId": webId
        ]
    }
}
