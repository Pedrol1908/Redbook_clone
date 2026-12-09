import Foundation

/// 极薄的 URLSession 封装：超时、重试、状态码校验、请求头。
struct HTTPTransport {
    var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func get(_ url: URL, headers: [String: String] = [:], retries: Int = 1) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { return data }
                guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode) }
                return data
            } catch {
                try Task.checkCancellation()
                guard attempt < retries, (error as? URLError)?.code != .cancelled else { throw error }
                attempt += 1
                if case .http(let code)? = error as? APIError {
                    guard code == 429 || (500..<600).contains(code) else { throw error }
                    try await Task.sleep(for: .milliseconds(300 * attempt))
                }
            }
        }
    }
}
