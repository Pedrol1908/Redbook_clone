import Foundation

/// 浏览器请求头。
/// 关键约束：X-S-Common 里写的是 x2="Windows"，UA 与 client hints 必须同为 Windows，
/// 否则服务端交叉校验会判为异常客户端（send_code 可能放过，login/code 直接 406）。
enum BrowserHeaders {
    static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    static func apply(to request: inout URLRequest, hasBody: Bool) {
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("\"Chromium\";v=\"126\", \"Not.A/Brand\";v=\"24\", \"Google Chrome\";v=\"126\"", forHTTPHeaderField: "sec-ch-ua")
        request.setValue("?0", forHTTPHeaderField: "sec-ch-ua-mobile")
        request.setValue("\"Windows\"", forHTTPHeaderField: "sec-ch-ua-platform")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("1", forHTTPHeaderField: "Upgrade-Insecure-Requests")
        if hasBody {
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            request.setValue("empty", forHTTPHeaderField: "sec-fetch-dest")
            request.setValue("cors", forHTTPHeaderField: "sec-fetch-mode")
            request.setValue("same-site", forHTTPHeaderField: "sec-fetch-site")
            request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        } else {
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            request.setValue("empty", forHTTPHeaderField: "sec-fetch-dest")
            request.setValue("cors", forHTTPHeaderField: "sec-fetch-mode")
            request.setValue("same-site", forHTTPHeaderField: "sec-fetch-site")
        }
        request.setValue("https://www.xiaohongshu.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.xiaohongshu.com/", forHTTPHeaderField: "Referer")
        request.setValue(hex(16), forHTTPHeaderField: "x-b3-traceid")
        request.setValue(hex(32), forHTTPHeaderField: "x-xray-traceid")
    }

    private static func hex(_ length: Int) -> String {
        let chars = Array("0123456789abcdef")
        var result = ""
        result.reserveCapacity(length)
        for _ in 0..<length {
            result.append(chars[Int.random(in: 0..<chars.count)])
        }
        return result
    }
}
