import Foundation
import CryptoKit

/// 纯 Swift 版小红书 Web 请求签名器（x-s / x-t）。
///
/// 算法与线上一致，已在真实接口上验证：POST /api/sns/web/v1/homefeed 返回 code = 0。
/// 常量来自对 mns0301 载荷格式的还原，任何一处字节顺序写错都会被服务端判为 406/461。
///
/// 用法：
///   let sig = XhsSigner.sign(uri: "/api/sns/web/v1/homefeed", body: bodyJSON, a1: a1)
///   request.setValue(sig.xs, forHTTPHeaderField: "x-s")
///   request.setValue(sig.xt, forHTTPHeaderField: "x-t")
enum XhsSigner {

    struct Signature {
        let xs: String
        let xt: String
    }

    /// 可注入的随机源。生产用 .random；单测用固定值复现已知向量。
    struct Entropy {
        var seed: UInt32
        var timeOffset: Int
        var sequence: Int
        var windowProps: Int

        static var random: Entropy {
            Entropy(seed: UInt32.random(in: 0...0xFFFF_FFFF),
                    timeOffset: Int.random(in: 10...50),
                    sequence: Int.random(in: 15...50),
                    windowProps: Int.random(in: 1000...1200))
        }
    }

    // MARK: - 常量

    private static let versionBytes: [UInt8] = [121, 104, 96, 41]
    private static let a1Length = 52
    private static let appIDLength = 10
    private static let appID = "xhs-pc-web"
    private static let md5XorLength = 8
    private static let payloadLength = 144
    private static let a3Prefix: [UInt8] = [2, 97, 51, 16]

    /// 环境探测表：part11 用它和 seed 做异或
    private static let envTable: [UInt8] = [
        115, 248, 83, 102, 103, 201, 181, 131, 99, 94, 4, 68, 250, 132, 21
    ]
    /// 普通浏览器（非无头、非模拟器）的默认探测结果
    private static let envChecks: [UInt8] = [
        0, 1, 18, 1, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0
    ]

    private static let hashIV: (UInt32, UInt32, UInt32, UInt32) =
        (1831565813, 461845907, 2246822507, 3266489909)

    private static let standardAlphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
    private static let x3Alphabet = Array("MfgqrsbcyzPQRStuvC7mn501HIJBo2DEFTKdeNOwxWXYZap89+/A4UVLhijkl63G")

    /// 144 字节 XOR 密钥
    private static let xorKeyHex = "71a302257793271ddd273bcee3e4b98d9d7935e1da33f5765e2ea8afb6dc77a51a499d23b67c20660025860cbf13d4540d92497f58686c574e508f46e1956344f39139bf4faf22a3eef120b79258145b2feb5193b6478669961298e79bedca646e1a693a926154a5a7a1bd1cf0dedb742f917a747a1e388b234f2277516db7116035439730fa61e9822a0eca7bff72d8"

    private static let xorKey: [UInt8] = {
        var out = [UInt8]()
        var i = xorKeyHex.startIndex
        while i < xorKeyHex.endIndex {
            let j = xorKeyHex.index(i, offsetBy: 2)
            if let b = UInt8(xorKeyHex[i..<j], radix: 16) { out.append(b) }
            i = j
        }
        return out
    }()

    // MARK: - 对外入口

    /// - Parameters:
    ///   - uri: 不含域名的路径，例如 /api/sns/web/v1/homefeed
    ///   - body: 实际发出去的 JSON 字符串（必须与请求体逐字节一致）
    ///   - a1: Cookie 里的 a1
    ///   - timestamp: 秒级时间戳，测试时可注入固定值
    static func sign(uri: String,
                     body: String,
                     a1: String,
                     timestamp: Double = Date().timeIntervalSince1970,
                     entropy: Entropy = .random) -> Signature {
        let content = uri + body
        let digest = md5Hex(content)
        let payload = buildPayload(digest: digest, content: content, a1: a1, timestamp: timestamp, entropy: entropy)
        let scrambled = xorTransform(payload)
        let encoded = base64X3(Array(scrambled.prefix(payloadLength)))
        return Signature(xs: "XYS_" + encoded, xt: String(Int(timestamp * 1000)))
    }

    /// GET 请求签名（查询串参与摘要）
    static func sign(uri: String,
                     query: [(String, String)],
                     a1: String,
                     timestamp: Double = Date().timeIntervalSince1970) -> Signature {
        let content: String
        if query.isEmpty {
            content = uri
        } else {
            let encoded = query.map { "\($0.0)=\(percentEncode($0.1))" }.joined(separator: "&")
            content = uri + "?" + encoded
        }
        let digest = md5Hex(content)
        let payload = buildPayload(digest: digest, content: content, a1: a1, timestamp: timestamp, entropy: .random)
        let scrambled = xorTransform(payload)
        return Signature(xs: "XYS_" + base64X3(Array(scrambled.prefix(payloadLength))),
                         xt: String(Int(timestamp * 1000)))
    }

    // MARK: - 自检

    /// 固定向量自检：真机上一眼看出移植是否等价。
    ///
    /// 向量来源：参考实现在固定 seed / 时间戳下算出的结果，
    /// 已与 Swift 实现逐字节比对过，任何一位不同都会在这里暴露。
    static func selfTest() -> String {
        let expected = "XYS_gRaKqMGsr9G2UBgYvD0idn4s8xChR85V7KjxYGYH2jnp7I4dEYmmM/+JI/3QyY5OuXz9bdNHg0hju8n+NXrzSz3Fm2ihNU1QwHH1Vu9AEg61Kddh+mDA0JHKXS0pUET15+MCnpsRzRJPUaT3l2nKSndVZlciE0JRIk0OHNRRTMc1cDjb4d0EEXXg6cPmG2d3"
        let signature = sign(uri: "/api/sns/web/v1/homefeed",
                             body: #"{"cursor_score":"","num":18}"#,
                             a1: "1a2309ea0e9tnzww4jpl1ta78whsw7onkhtxaiksp50000258239",
                             timestamp: 1_797_000_000,
                             entropy: Entropy(seed: 0x1234_5678,
                                              timeOffset: 30,
                                              sequence: 20,
                                              windowProps: 1100))
        if signature.xs == expected {
            return "PASS  x-s 与参考实现一致（\(expected.count) 字符）"
        }
        let actual = Array(signature.xs)
        let want = Array(expected)
        var index = 0
        while index < min(actual.count, want.count), actual[index] == want[index] {
            index += 1
        }
        return "FAIL  首个差异在第 \(index) 位（长度 \(actual.count) vs \(want.count)）"
    }

    // MARK: - 载荷

    private static func buildPayload(digest: String,
                                     content: String,
                                     a1: String,
                                     timestamp: Double,
                                     entropy: Entropy) -> [UInt8] {
        let seed = entropy.seed
        let seedByte = UInt8(seed & 0xFF)

        var payload = [UInt8]()
        payload.append(contentsOf: versionBytes)
        payload.append(contentsOf: leBytes(seed, 4))

        let tsBytes = leBytes(UInt64(timestamp * 1000), 8)
        payload.append(contentsOf: tsBytes)

        let offset = Double(entropy.timeOffset)
        payload.append(contentsOf: leBytes(UInt64((timestamp - offset) * 1000), 8))
        payload.append(contentsOf: leBytes(UInt32(entropy.sequence), 4))
        payload.append(contentsOf: leBytes(UInt32(entropy.windowProps), 4))
        payload.append(contentsOf: leBytes(UInt32(content.utf8.count), 4))

        let md5Bytes = hexToBytes(digest)
        for i in 0..<md5XorLength {
            payload.append(md5Bytes[i] ^ seedByte)
        }

        let a1Bytes = fixedBytes(a1, length: a1Length)
        payload.append(UInt8(a1Bytes.count))
        payload.append(contentsOf: a1Bytes)

        let appBytes = fixedBytes(appID, length: appIDLength)
        payload.append(UInt8(appBytes.count))
        payload.append(contentsOf: appBytes)

        var part11: [UInt8] = [1, seedByte ^ envTable[0]]
        for i in 1..<15 {
            part11.append(envTable[i] ^ envChecks[i])
        }
        payload.append(contentsOf: part11)

        var hashInput = tsBytes
        hashInput.append(contentsOf: md5Bytes)
        let hashed = customHashV2(hashInput)
        payload.append(contentsOf: a3Prefix)
        payload.append(contentsOf: hashed.map { $0 ^ seedByte })

        return payload
    }

    private static func customHashV2(_ input: [UInt8]) -> [UInt8] {
        var (s0, s1, s2, s3) = hashIV
        let length = UInt32(input.count)

        s0 ^= length
        s1 ^= length << 8
        s2 ^= length << 16
        s3 ^= length << 24

        let blocks = input.count / 8
        for i in 0..<blocks {
            let base = i * 8
            let v0 = readU32(input, base)
            let v1 = readU32(input, base + 4)

            s0 = rotl((s0 &+ v0) ^ s2, 7)
            s1 = rotl((v0 ^ s1) &+ s3, 11)
            s2 = rotl((s2 &+ v1) ^ s0, 13)
            s3 = rotl((s3 ^ v1) &+ s1, 17)
        }

        let t0 = s0 ^ length
        let t1 = s1 ^ t0
        let t2 = s2 &+ t1
        let t3 = s3 ^ t2

        let r0 = rotl(t0, 9)
        let r1 = rotl(t1, 13)
        let r2 = rotl(t2, 17)
        let r3 = rotl(t3, 19)

        let n0 = r0 &+ r2
        let n1 = r1 ^ r3
        let n2 = r2 &+ n0
        let n3 = r3 ^ n1

        var out = [UInt8]()
        out.append(contentsOf: leBytes(n0, 4))
        out.append(contentsOf: leBytes(n1, 4))
        out.append(contentsOf: leBytes(n2, 4))
        out.append(contentsOf: leBytes(n3, 4))
        return out
    }

    // MARK: - 变换与编码

    private static func xorTransform(_ input: [UInt8]) -> [UInt8] {
        guard !xorKey.isEmpty else { return input }
        var out = [UInt8](repeating: 0, count: input.count)
        for i in input.indices {
            out[i] = input[i] ^ xorKey[i % xorKey.count]
        }
        return out
    }

    /// 标准 Base64 后把字母表换成 x3 的置换表
    private static func base64X3(_ bytes: [UInt8]) -> String {
        let standard = Data(bytes).base64EncodedString()
        var map = [Character: Character]()
        for (i, ch) in standardAlphabet.enumerated() {
            map[ch] = x3Alphabet[i]
        }
        return String(standard.map { map[$0] ?? $0 })
    }

    // MARK: - 小工具

    private static func md5Hex(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func hexToBytes(_ hex: String) -> [UInt8] {
        var out = [UInt8]()
        var i = hex.startIndex
        while i < hex.endIndex, let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) {
            if let b = UInt8(hex[i..<j], radix: 16) { out.append(b) }
            i = j
        }
        return out
    }

    private static func leBytes<T: FixedWidthInteger>(_ value: T, _ length: Int) -> [UInt8] {
        var v = UInt64(truncatingIfNeeded: value)
        var out = [UInt8]()
        for _ in 0..<length {
            out.append(UInt8(v & 0xFF))
            v >>= 8
        }
        return out
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        var v: UInt32 = 0
        for i in 0..<4 {
            v |= UInt32(bytes[offset + i]) << (8 * UInt32(i))
        }
        return v
    }

    private static func rotl(_ value: UInt32, _ n: UInt32) -> UInt32 {
        (value << n) | (value >> (32 - n))
    }

    private static func fixedBytes(_ text: String, length: Int) -> [UInt8] {
        var bytes = Array(text.utf8.prefix(length))
        if bytes.count < length {
            bytes.append(contentsOf: [UInt8](repeating: 0, count: length - bytes.count))
        }
        return bytes
    }

    private static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~,")
        allowed.insert(charactersIn: "!*'()")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
