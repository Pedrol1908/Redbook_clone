import Foundation
import CryptoKit

/// 设备参数：a1 / webId / 设备 id。
/// 原生接口会校验这些值，所以必须持久化——每次重新随机会被判成新设备，风控更严。
///
/// a1 用官方 web 端的生成规则（时间戳 hex + 30 位随机 + 50000 + crc32，截 52 位），
/// webId 取 a1 的 md5。纯随机 hex 在 send_code 能过，但 login/code 这种敏感接口会被 406。
enum DeviceFingerprint {
    private static let a1Key = "xhs.device.a1"
    private static let webIdKey = "xhs.device.webid"
    private static let deviceIdKey = "xhs.device.id"
    private static let b1Key = "xhs.device.b1"
    private static let generationKey = "xhs.device.generation"

    static var a1: String {
        migrateIfNeeded()
        if let existing = UserDefaults.standard.string(forKey: a1Key), existing.count >= 20 {
            return existing
        }
        let value = makeA1()
        UserDefaults.standard.set(value, forKey: a1Key)
        return value
    }

    static var webId: String {
        migrateIfNeeded()
        if let existing = UserDefaults.standard.string(forKey: webIdKey), existing.count == 32 {
            return existing
        }
        let value = md5Hex(a1)
        UserDefaults.standard.set(value, forKey: webIdKey)
        return value
    }

    static var deviceId: String { persisted(deviceIdKey, length: 36) }
    static var b1: String { persisted(b1Key, length: 32) }

    /// 老安装里存的是纯随机 hex a1，格式不对，这里一次性重置。
    private static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        if defaults.integer(forKey: generationKey) < 2 {
            defaults.removeObject(forKey: a1Key)
            defaults.removeObject(forKey: webIdKey)
            defaults.set(2, forKey: generationKey)
        }
    }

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

    /// 官方 web 端的 a1：时间戳 hex + 30 位随机字母数字 + "50000" + crc32，取前 52 位。
    private static func makeA1() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var body = String(Int(Date().timeIntervalSince1970 * 1000), radix: 16)
        for _ in 0..<30 { body.append(alphabet[Int.random(in: 0..<alphabet.count)]) }
        body += "50000"
        let value = body + String(crc32(body))
        return String(value.prefix(52))
    }

    private static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var c = UInt32(index)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ input: String) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in input.utf8 {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    /// 设备身份 cookie：未登录时也要把 a1 / webId / b1 带给服务端。
    static var cookies: [HTTPCookie] {
        func make(_ name: String, _ value: String) -> HTTPCookie? {
            HTTPCookie(properties: [
                .name: name, .value: value, .domain: ".xiaohongshu.com", .path: "/", .secure: "TRUE"
            ])
        }
        return [make("a1", a1), make("webId", webId), make("b1", b1)].compactMap { $0 }
    }

    /// 登录/网页会话拿到官方 cookie 后，把官方的 a1 / webId 接管为本机设备身份，避免网页会话与签名用的 a1 不一致。
    /// 整台设备一起换：a1 / webId / b1 必须来自同一次会话。
    /// 只换其中一个会把设备拼成「混合设备」——签名里的 a1 和会话绑定的 a1 不是同一台，风控直接 406。
    static func adopt(from cookies: [HTTPCookie]) {
        guard let a1Value = cookies.first(where: { $0.name == "a1" })?.value, a1Value.count >= 20 else { return }
        let webIdValue = cookies.first(where: { $0.name == "webId" || $0.name == "webid" })?.value
        let b1Value = cookies.first(where: { $0.name == "b1" })?.value

        UserDefaults.standard.set(a1Value, forKey: a1Key)
        // 网页没给 webId 就按新 a1 重算，绝不让 a1 和 webId 各属一台设备
        if let webIdValue, !webIdValue.isEmpty {
            UserDefaults.standard.set(webIdValue, forKey: webIdKey)
        } else {
            UserDefaults.standard.set(md5Hex(a1Value), forKey: webIdKey)
        }
        if let b1Value, !b1Value.isEmpty {
            UserDefaults.standard.set(b1Value, forKey: b1Key)
        }
    }

    /// 风控把设备标记住时（send_code 一直失败）换一套身份：清掉 a1 / webId / b1 并抬升 generation。
    static func resetIdentity() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: a1Key)
        defaults.removeObject(forKey: webIdKey)
        defaults.removeObject(forKey: b1Key)
        defaults.set(3, forKey: generationKey)
        _ = a1
        _ = webId
        _ = b1
    }

    /// 常用公共参数（xy-common-params / xy-platform-info 的原料）
    static var commonParams: [String: String] {
        [
            "platform": "ios",
            "app_id": "xhs-pc-web",
            "version": "9.57",
            "device_id": deviceId,
            "a1": a1,
            "webId": webId,
            "b1": b1
        ]
    }
}
