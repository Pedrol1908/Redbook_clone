import XCTest
@testable import XHSClone

final class NativeLoginAndFeedTests: XCTestCase {
    private var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoginAndFeedProtocol.self]
        return config
    }

    private func client(_ host: String) -> XHSNativeLogin {
        XHSNativeLogin(baseURL: URL(string: "https://\(host).test")!, signer: RequestWitness(), configuration: configuration)
    }

    func testCommonHeaderLookupIsCaseInsensitive() {
        for key in ["X-S-Common", "X-s-common", "x-s-common", "x-S-COMMON"] {
            XCTAssertEqual(XhsCommonStore.commonHeader(in: [key: "header-value"]), "header-value")
        }
        XCTAssertNil(XhsCommonStore.commonHeader(in: ["X-S-Common": ""]))
        XCTAssertNil(XhsCommonStore.commonHeader(in: ["X-s": "unrelated"]))
    }

    func testProductionLoginAndFeedAdaptersDeliverHeadersToURLSession() async throws {
        let base = try XCTUnwrap(URL(string: "https://phone.test"))
        let login = XHSNativeLogin(baseURL: base, configuration: configuration)
        _ = try await login.sendCode(phone: "13800000000")
        let result = try await login.login(phone: "13800000000", code: "000123")
        let feed = XHSNativeClient(
            baseURL: base, signer: SignatureFactory.swiftNative(), configuration: configuration,
            cookieProvider: { result.cookies }
        )
        let first = try await feed.homeFeed(cursor: nil, page: 1)
        XCTAssertEqual(first.notes.first?.id, "first")
        XCTAssertFalse(SignTrace.dump.contains { $0.contains("13800000000") || $0.contains("code=000123") })
    }

    func testSummaryCountsFinalHeadersWithoutExposingSensitiveDetails() {
        var request = URLRequest(url: URL(string: "https://summary.test/status?code=000123")!)
        request.setValue("private", forHTTPHeaderField: "X-s")
        request.setValue("sensitive", forHTTPHeaderField: "X-S-Common")
        request.setValue("web_session=secret", forHTTPHeaderField: "Cookie")
        XCTAssertEqual(NativeDiagnostics.requestSummary(request), "body=0B x-s=7B common=9B")
    }

    func testCreateQRCodeUsesLoginClientWithoutOldAccount() async throws {
        let login = XHSNativeLogin(baseURL: URL(string: "https://qr.test")!, configuration: configuration)
        let old = try XCTUnwrap(HTTPCookie(properties: [
            .name: "web_session", .value: "old", .path: "/", .domain: "qr.test"
        ]))
        login.seed([old])
        let qr = try await login.createQRCode()
        XCTAssertEqual(qr.qrID, "12345678901234567890")
        XCTAssertEqual(qr.code, "000123")
        XCTAssertNil(NativeSession.webSession(in: login.allCookies()))
    }

    func testConfirmedQRUsesServerSessionAndAccountFeedPagesByCursor() async throws {
        let login = client("qr")
        let qr = try await login.createQRCode()
        let status = try await login.pollQRCode(qr)
        XCTAssertEqual(status, .confirmed)
        let result = try await login.finishQRLogin()
        XCTAssertEqual(result.account.userId, "verified-user")
        XCTAssertEqual(NativeSession.webSession(in: result.cookies)?.value, "verified")

        let client = XHSNativeClient(
            baseURL: URL(string: "https://qr.test")!, signer: RequestWitness(), configuration: configuration,
            cookieProvider: { result.cookies }
        )
        let hybrid = HybridBrowseAPI(accountClient: client, access: { .account })
        let repository = NoteRepository(api: hybrid)
        let first = try await repository.refreshFeedPage()
        XCTAssertEqual(first.notes.map(\.id), ["first"])
        XCTAssertEqual(first.cursor, "next/01")
        let second = try await repository.feedPage(cursor: first.cursor, page: 2)
        XCTAssertEqual(second.notes.map(\.id), ["second"])
        XCTAssertFalse(second.hasMore)
        XCTAssertFalse(second.notes.contains(where: \.isFromPublicFeed))
    }

    func testStatusWithoutSessionNeverCompletesAndConsumedCodeExpires() async throws {
        let login = client("missing")
        let qr = try await login.createQRCode()
        let noSession = try await login.pollQRCode(qr)
        XCTAssertEqual(noSession, .scanned)
        let expired = try await client("expired").pollQRCode(qr)
        XCTAssertEqual(expired, .expired)
    }

    func testPhoneSessionIsNotCommittedUntilAccountIsAccepted() async throws {
        let previous = AccountVault.current()
        let login = client("phone")
        _ = try await login.sendCode(phone: "13800000000")
        let result = try await login.login(phone: "13800000000", code: "000123")
        XCTAssertTrue(result.profileLoaded)
        XCTAssertEqual(result.account.userId, "verified-user")
        XCTAssertEqual(NativeSession.webSession(in: result.cookies)?.value, "verified")
        XCTAssertEqual(AccountVault.current(), previous)

        let guest = client("guest")
        _ = try await guest.sendCode(phone: "13800000000")
        do {
            _ = try await guest.login(phone: "13800000000", code: "000123")
            XCTFail("游客会话不应被当成已登录账号")
        } catch {
            XCTAssertEqual(guest.lastStep, "读取账号")
            XCTAssertEqual(AccountVault.current(), previous)
        }
    }

    func testCreationErrorKeepsStepAndHTTPStatus() async {
        let login = client("denied")
        do {
            _ = try await login.createQRCode()
            XCTFail("创建失败时不能返回二维码")
        } catch {
            XCTAssertEqual(login.lastStep, "创建二维码")
            XCTAssertEqual((error as? APIError)?.responseCode, 406)
        }
    }
}

// 在 URLSession 边界逐字节比较最终请求和交给签名器的输入。
private struct RequestWitness: XHSSigner {
    var summary: String { "测试请求记录" }

    func headers(for context: XHSSignContext) async throws -> [String: String] {
        [
            "X-Test-Target": context.method + " " + context.path,
            "X-Test-Body": context.body?.base64EncodedString() ?? "empty"
        ]
    }
}

private final class LoginAndFeedProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            guard let url = request.url, url.host?.hasSuffix(".test") == true else { throw URLError(.badURL) }
            let body = try readBody()
            if let signed = request.value(forHTTPHeaderField: "X-Test-Target") {
                let path = url.path + (url.query.map { "?" + $0 } ?? "")
                XCTAssertEqual(signed, (request.httpMethod ?? "") + " " + path)
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test-Body"), body?.base64EncodedString() ?? "empty")
            } else {
                XCTAssertFalse((request.value(forHTTPHeaderField: "X-s") ?? "").isEmpty)
                XCTAssertFalse((request.value(forHTTPHeaderField: "X-S-Common") ?? "").isEmpty, url.path)
            }
            let json = try body.map { try JSONDecoder().decode(JSONValue.self, from: $0) }
            let cookies = request.value(forHTTPHeaderField: "Cookie") ?? ""
            XCTAssertFalse(cookies.contains("b1="))
            var headers = ["Content-Type": "application/json"]
            var status = 200
            var result: [String: Any] = [:]
            switch url.path {
            case "/api/sns/web/v1/login/qrcode/create":
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(json?["qr_type"]?.intValue, 1)
                XCTAssertFalse(cookies.contains("web_session="))
                if url.host == "denied.test" { status = 406 }
                result = [
                    "qr_id": "12345678901234567890", "code": "000123",
                    "url": "https://www.xiaohongshu.com/mobile/login?qrId=12345678901234567890&xhs_code=000123"
                ]
            case "/api/sns/web/v1/login/qrcode/status":
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(url.query, "qr_id=12345678901234567890&code=000123")
                if url.host == "expired.test" { status = 471 }
                if url.host == "qr.test" { headers["Set-Cookie"] = "web_session=verified; Path=/; Secure; HttpOnly" }
                result = ["code_status": 2]
            case "/api/sns/web/v2/login/send_code":
                headers["Set-Cookie"] = "transaction=sms; Path=/; Secure"
            case "/api/sns/web/v1/login/check_code":
                XCTAssertTrue(cookies.contains("transaction=sms"))
                result = ["mobile_token": "test/bytes"]
            case "/api/sns/web/v2/login/code":
                XCTAssertEqual(json?["mobile_token"]?.stringValue, "test/bytes")
                XCTAssertFalse(String(decoding: body ?? Data(), as: UTF8.self).contains("\\/"))
                result = ["session": "different"]
                headers["Set-Cookie"] = "web_session=verified; Path=/; Secure"
            case "/api/sns/web/v1/login/activate":
                XCTAssertTrue(cookies.contains("web_session=verified"))
            case "/api/sns/web/v2/user/me":
                XCTAssertTrue(cookies.contains("web_session=verified"))
                result = ["guest": url.host == "guest.test", "user_id": "verified-user"]
            case "/api/sns/web/v1/homefeed":
                XCTAssertTrue(cookies.contains("web_session=verified"))
                XCTAssertEqual(json?["category"]?.stringValue, "homefeed_recommend")
                let first = json?["note_index"]?.intValue == 0
                XCTAssertEqual(json?["cursor_score"]?.stringValue, first ? "" : "next/01")
                result = ["items": [["id": first ? "first" : "second"]], "cursor_score": first ? "next/01" : ""]
            default: throw URLError(.unsupportedURL)
            }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            let data = try JSONSerialization.data(withJSONObject: ["code": 0, "data": result])
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    private func readBody() throws -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 1024)
        var body = Data()
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count < 0 { throw URLError(.cannotDecodeRawData) }
            if count == 0 { return body }
            body.append(contentsOf: bytes.prefix(count))
        }
    }
}
