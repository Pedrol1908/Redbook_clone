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
        var attempt = 0
        var lastError: Error?
        while attempt <= retries {
            do {
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                for (field, value) in headers {
                    request.setValue(value, forHTTPHeaderField: field)
                }
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { return data }
                if (200..<300).contains(http.statusCode) { return data }
                if http.statusCode == 429 || http.statusCode >= 500 {
                    lastError = APIError.http(http.statusCode)
                    attempt += 1
                    try await Task.sleep(nanoseconds: UInt64(300_000_000 * attempt))
                    continue
                }
                throw APIError.http(http.statusCode)
            } catch let error as APIError {
                throw error
            } catch {
                lastError = error
                attempt += 1
            }
        }
        throw APIError.transport(lastError?.localizedDescription ?? "unknown")
    }
}
