import XCTest
@testable import XHSClone

final class BrowseAndLoginTests: XCTestCase {
    @MainActor
    func testEarlierChannelResponseCannotReplaceCurrentFeed() async {
        let slowStarted = expectation(description: "Earlier channel request started")
        let (slowStream, slowResult) = AsyncStream<NotePage>.makeStream()
        let api = BrowseTestAPI(search: { keyword, _ in
            if keyword == "穿搭" {
                slowStarted.fulfill()
                var result = slowStream.makeAsyncIterator()
                return await result.next() ?? Self.page([])
            }
            let note = Self.note("current")
            return Self.page([note, note])
        })
        let repository = NoteRepository(api: api)
        let model = FeedViewModel()

        let older = Task {
            await model.load(Self.selection("穿搭"), repository: repository, client: nil)
        }
        await fulfillment(of: [slowStarted], timeout: 5)
        await model.load(Self.selection("旅行"), repository: repository, client: nil)
        slowResult.yield(Self.page([Self.note("earlier")]))
        slowResult.finish()
        await older.value

        XCTAssertEqual(model.visibleNotes.map(\.id), ["current"])
        XCTAssertFalse(model.isLoading)
    }

    @MainActor
    func testFailedRefreshPreservesFeedAndDoesNotExposeProviderText() async {
        var didLoad = false
        let api = BrowseTestAPI(search: { _, _ in
            if didLoad {
                throw APIError.business(code: 406, message: "internal test detail")
            }
            didLoad = true
            return Self.page([Self.note("cached")])
        })
        let repository = NoteRepository(api: api)
        let model = FeedViewModel()
        let selection = Self.selection("旅行")

        await model.load(selection, repository: repository, client: nil)
        await model.load(selection, repository: repository, client: nil, refreshing: true)

        XCTAssertEqual(model.visibleNotes.map(\.id), ["cached"])
        XCTAssertEqual(model.failure?.message, "内容服务暂时无法提供这条内容。")
        XCTAssertEqual(model.failure?.requiresLogin, false)
    }

    @MainActor
    func testCommentsFailureLeavesNoteDetailAvailable() async {
        let api = BrowseTestAPI(detail: { id in
            NoteDetail(
                id: id,
                title: "样例帖子",
                body: "样例正文",
                author: NoteAuthor(id: "author", name: "样例作者", avatarURL: nil),
                images: [],
                videoURL: nil,
                likeCount: 0,
                collectCount: 0,
                commentCount: 1,
                tags: []
            )
        })
        let model = NoteDetailViewModel()

        await model.load(note: Self.note("detail"), repository: NoteRepository(api: api))

        XCTAssertEqual(model.detail?.body, "样例正文")
        XCTAssertNil(model.failure)
        XCTAssertTrue(model.previewUnavailable)
        XCTAssertFalse(model.isLoading)
    }

    @MainActor
    func testPhoneCodeIsBoundToTheNumberThatRequestedIt() {
        let model = LoginViewModel()
        defer { model.cancelCountdown() }
        model.phone = "+86 138 0000 0000"
        model.code = "123456"
        XCTAssertFalse(model.canLogin)

        XCTAssertEqual(model.beginSending(), "13800000000")
        XCTAssertNil(model.beginSending())
        model.sentCode(to: "13800000000")
        model.endSending()
        XCTAssertEqual(model.countdown, 60)
        XCTAssertFalse(model.canSendCode)
        XCTAssertTrue(model.code.isEmpty)

        model.code = "１２３４５６"
        let request = model.beginLogin()
        XCTAssertEqual(request?.phone, "13800000000")
        XCTAssertEqual(request?.code, "123456")
        XCTAssertNil(model.beginLogin())
        model.endLogin()

        model.phone = "13900000000"
        XCTAssertTrue(model.code.isEmpty)
        model.code = "123456"
        XCTAssertFalse(model.canLogin)
    }

    @MainActor
    func testPhoneFailuresKeepTheCodeUntilUserChoosesVerification() {
        let model = LoginViewModel()
        model.phone = "13800000000"
        model.code = "000123"
        model.reportPhoneError(APIError.http(406), sendingCode: false, step: "提交手机号登录")
        XCTAssertNil(model.officialPanel)
        XCTAssertTrue(model.errorText?.contains("提交手机号登录") == true)
        XCTAssertTrue(model.errorText?.contains("406") == true)
        XCTAssertEqual(model.code, "000123")
        model.reportPhoneError(APIError.http(412), sendingCode: true)
        XCTAssertNil(model.officialPanel)
        XCTAssertTrue(model.errorText?.contains("官方验证登录") == true)
        model.showOfficialPanel(.phone)
        XCTAssertEqual(model.officialPanel, .phone)
        XCTAssertEqual(model.phone, "13800000000")
        model.returnToPhoneForm()
        XCTAssertNil(model.officialPanel)
        XCTAssertEqual(model.phone, "13800000000")
    }

    @MainActor
    func testAccountErrorsNeverFallBackToGuestSearch() async {
        var accountCalls = 0
        var guestCalls = 0
        var access = HybridBrowseAPI.Access.account
        let api = HybridBrowseAPI(
            accountClient: BrowseTestAPI(search: { _, _ in
                accountCalls += 1
                throw APIError.business(code: -104, message: nil)
            }),
            guestClient: BrowseTestAPI(search: { _, _ in
                guestCalls += 1
                return Self.page([Self.note("public")])
            }),
            access: { access }
        )

        do {
            _ = try await api.searchNotes(keyword: "旅行", page: 1)
            XCTFail("Expected the account search error")
        } catch {
            XCTAssertEqual((error as? APIError)?.responseCode, -104)
        }

        access = .sessionUnavailable
        do {
            _ = try await api.searchNotes(keyword: "旅行", page: 1)
            XCTFail("Expected an unavailable account session")
        } catch {
            guard case .accountSessionUnavailable? = error as? APIError else {
                XCTFail("Expected an unavailable account session, got \(error)")
                return
            }
        }

        XCTAssertEqual(accountCalls, 1)
        XCTAssertEqual(guestCalls, 0)

        let model = FeedViewModel()
        await model.load(Self.selection("推荐"), repository: NoteRepository(api: api), client: nil)
        XCTAssertEqual(model.accountFeedFailure?.message, "本机没有当前账号可用的浏览会话，请重新登录。")
        XCTAssertEqual(model.accountFeedFailure?.requiresLogin, true)
        XCTAssertEqual(model.notes.map(\.id), ["public"])
        XCTAssertEqual(accountCalls, 1)
        XCTAssertEqual(guestCalls, 1)

        access = .guest
        let publicPage = try? await api.refreshFeed()
        XCTAssertEqual(publicPage?.notes.map(\.id), ["public"])
        XCTAssertNil(publicPage?.accountFeedFailure)
        XCTAssertEqual(guestCalls, 2)
    }

    @MainActor
    func testFeedAppendsUniqueNotesUntilProviderStopsPagination() async {
        var requestedPages: [Int] = []
        let api = BrowseTestAPI(search: { _, page in
            requestedPages.append(page)
            switch page {
            case 1: return NotePage(notes: [Self.note("first")], page: page, hasMore: true)
            case 2: return NotePage(notes: [Self.note("first"), Self.note("second"), Self.note("second")],
                                    page: page, hasMore: true)
            case 3: return NotePage(notes: [Self.note("third")], page: page, hasMore: false)
            default: throw APIError.http(500)
            }
        })
        let model = FeedViewModel()
        let repository = NoteRepository(api: api)
        let selection = Self.selection("推荐")

        await model.load(selection, repository: repository, client: nil)
        XCTAssertTrue(model.hasMore)
        await model.loadMore(selection, repository: repository)
        await model.loadMore(selection, repository: repository)
        await model.loadMore(selection, repository: repository)

        XCTAssertEqual(requestedPages, [1, 2, 3])
        XCTAssertEqual(model.visibleNotes.map(\.id), ["first", "second", "third"])
        XCTAssertFalse(model.hasMore)
    }

    @MainActor
    func testRepeatedPaginationPageStopsLoadingWithoutDuplicatingNotes() async {
        var requestedPages: [Int] = []
        let api = BrowseTestAPI(search: { _, page in
            requestedPages.append(page)
            return NotePage(notes: [Self.note("first")], page: page, hasMore: true)
        })
        let model = FeedViewModel()
        let repository = NoteRepository(api: api)
        let selection = Self.selection("推荐")

        await model.load(selection, repository: repository, client: nil)
        await model.loadMore(selection, repository: repository)
        await model.loadMore(selection, repository: repository)

        XCTAssertEqual(requestedPages, [1, 2])
        XCTAssertEqual(model.visibleNotes.map(\.id), ["first"])
        XCTAssertFalse(model.hasMore)
    }

    @MainActor
    func testRefreshDiscardsAStaleNextPage() async {
        let moreStarted = expectation(description: "Next page requested")
        let (moreStream, moreResult) = AsyncStream<NotePage>.makeStream()
        var firstPageRequests = 0
        let api = BrowseTestAPI(search: { _, page in
            if page == 2 {
                moreStarted.fulfill()
                var response = moreStream.makeAsyncIterator()
                return await response.next() ?? NotePage(notes: [], page: 2, hasMore: false)
            }
            firstPageRequests += 1
            return NotePage(notes: [Self.note(firstPageRequests == 1 ? "original" : "refreshed")],
                            page: 1, hasMore: true)
        })
        let repository = NoteRepository(api: api)
        let model = FeedViewModel()
        let selection = Self.selection("推荐")

        await model.load(selection, repository: repository, client: nil)
        let pending = Task { await model.loadMore(selection, repository: repository) }
        await fulfillment(of: [moreStarted], timeout: 5)
        await model.load(selection, repository: repository, client: nil, refreshing: true)
        moreResult.yield(NotePage(notes: [Self.note("stale")], page: 2, hasMore: false))
        moreResult.finish()
        await pending.value

        XCTAssertEqual(model.visibleNotes.map(\.id), ["refreshed"])
        XCTAssertTrue(model.hasMore)
        XCTAssertFalse(model.isLoadingMore)
    }

    @MainActor
    func testExpiredSearchSessionOffersLogin() async {
        let account = BrowseTestAPI(search: { _, _ in
            throw APIError.business(code: -100, message: nil)
        })
        let model = SearchViewModel()
        model.keyword = "测试笔记"

        await model.submit(repository: NoteRepository(api: account), telemetry: Telemetry(settings: AppSettings()))

        XCTAssertTrue(model.requiresLogin)
        XCTAssertTrue(model.searchUnavailable)
        XCTAssertEqual(model.errorText, "浏览会话已失效，请重新登录。")
    }

    @MainActor
    func testSearchDistinguishesTimeoutOfflineAndServiceError() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FailingBrowseURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let transport = HTTPTransport(session: session)
        let endpoint = try XCTUnwrap(URL(string: "https://example.test"))
        let messages = [
            ("timeout", "连接内容服务超时，请稍后重试。"),
            ("offline", "设备当前未联网，请检查网络后重试。"),
            ("unavailable", "内容服务暂时不可用（HTTP 503），请稍后重试。")
        ]

        for (path, expectedMessage) in messages {
            let api = BrowseTestAPI(search: { _, _ in
                _ = try await transport.get(endpoint.appendingPathComponent(path))
                return Self.page([])
            })
            let model = SearchViewModel()
            model.keyword = "测试笔记"

            await model.submit(repository: NoteRepository(api: api), telemetry: Telemetry(settings: AppSettings()))

            XCTAssertTrue(model.searchUnavailable, path)
            XCTAssertFalse(model.requiresLogin, path)
            XCTAssertEqual(model.errorText, expectedMessage, path)
        }
    }

    @MainActor
    func testExpiredAccountFeedOffersLoginAndUsesAccountPagingAfterReauth() async {
        var sessionExpired = true
        let account = BrowseTestAPI(search: { _, page in
            if sessionExpired { throw APIError.business(code: -100, message: nil) }
            return NotePage(notes: [Self.note("account")], page: page, hasMore: true)
        })
        let guest = BrowseTestAPI(search: { _, page in
            NotePage(notes: [Self.note("public")], page: page, hasMore: false)
        })
        let api = HybridBrowseAPI(accountClient: account, guestClient: guest, access: { .account })
        let repository = NoteRepository(api: api)
        let model = FeedViewModel()
        let selection = Self.selection("推荐")

        await model.load(selection, repository: repository, client: nil)
        XCTAssertEqual(model.accountFeedFailure?.requiresLogin, true)
        XCTAssertEqual(model.accountFeedFailure?.message, "浏览会话已失效，请重新登录。")
        XCTAssertTrue(model.notes.first?.isFromPublicFeed == true)
        XCTAssertFalse(model.hasMore)

        sessionExpired = false
        await model.load(selection, repository: repository, client: nil, refreshing: true)
        XCTAssertNil(model.accountFeedFailure)
        XCTAssertEqual(model.notes.map(\.id), ["account"])
        XCTAssertTrue(model.hasMore)
    }

    @MainActor
    func testAccountFeedDenialUsesLabeledPublicPreviewWithoutPaging() async throws {
        var accountAccepted = true
        var publicCalls = 0
        let account = BrowseTestAPI(search: { _, _ in
            if !accountAccepted { throw APIError.http(406) }
            return NotePage(notes: [Self.note("account")], page: 1, hasMore: true)
        })
        let guest = BrowseTestAPI(search: { _, _ in
            publicCalls += 1
            return NotePage(notes: [Self.note("public")], page: 1, hasMore: true)
        })
        let api = HybridBrowseAPI(accountClient: account, guestClient: guest, access: { .account })
        let personalized = try await api.refreshFeed()
        XCTAssertEqual(personalized.notes.map(\.id), ["account"])
        XCTAssertTrue(personalized.hasMore)
        XCTAssertEqual(publicCalls, 0)

        accountAccepted = false
        let model = FeedViewModel()
        let repository = NoteRepository(api: api)
        await model.load(Self.selection("推荐"), repository: repository, client: nil)

        XCTAssertEqual(model.notes.map(\.id), ["public"])
        XCTAssertTrue(model.notes.allSatisfy(\.isFromPublicFeed))
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(model.accountFeedFailure?.message, "小红书拒绝了本次账号推荐请求（HTTP 406）。")
        XCTAssertEqual(model.accountFeedFailure?.requiresLogin, false)
        XCTAssertEqual(publicCalls, 1)
        let entry = InteractionEntry(note: try XCTUnwrap(model.notes.first))
        let encoded = try JSONEncoder().encode(entry)
        XCTAssertTrue(try JSONDecoder().decode(InteractionEntry.self, from: encoded).asNote.isFromPublicFeed)
        var olderEntry = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        olderEntry.removeValue(forKey: "isFromPublicFeed")
        let legacyData = try JSONSerialization.data(withJSONObject: olderEntry)
        XCTAssertFalse(try JSONDecoder().decode(InteractionEntry.self, from: legacyData).asNote.isFromPublicFeed)
    }

    func testNativeSearchCardCanKeepTheIDFromItsWrapper() throws {
        let json = """
        {
          "id": "wrapped-note",
          "note_card": {
            "display_title": "包在卡片里的笔记",
            "user": { "nickname": "样例作者" }
          }
        }
        """
        let entry = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let note = try XCTUnwrap(XHSNativeClient.decodeNote(entry))

        XCTAssertEqual(note.id, "wrapped-note")
        XCTAssertEqual(note.title, "包在卡片里的笔记")
    }

    func testOfficialSearchLinkPreservesTheKeyword() throws {
        let keyword = "设计 + 摄影 & iOS"
        let url = try XCTUnwrap(URL.xhsOfficialSearch(keyword: keyword))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))

        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "www.xiaohongshu.com")
        XCTAssertEqual(components.path, "/search_result")
        XCTAssertEqual(components.queryItems, [URLQueryItem(name: "keyword", value: keyword)])
        XCTAssertTrue(url.absoluteString.contains("%2B"))
        XCTAssertNil(URL.xhsOfficialSearch(keyword: "  "))
    }

    private static func selection(_ topic: String) -> FeedViewModel.Selection {
        FeedViewModel.Selection(channel: .recommend, topic: topic, city: "", sourceVersion: 0)
    }

    private static func note(_ id: String) -> Note {
        Note(id: id, title: id, authorName: "样例作者", authorAvatarURL: nil, coverURL: nil,
             aspectRatio: 1, likeCount: 0, isVideo: false)
    }

    private static func page(_ notes: [Note]) -> NotePage {
        NotePage(notes: notes, page: 1, hasMore: false)
    }
}

private struct BrowseTestAPI: XHSAPI {
    var search: (String, Int) async throws -> NotePage = { _, _ in throw APIError.http(500) }
    var detail: (String) async throws -> NoteDetail = { _ in throw APIError.http(500) }

    func searchNotes(keyword: String, page: Int) async throws -> NotePage {
        try await search(keyword, page)
    }

    func noteDetail(id: String) async throws -> NoteDetail {
        try await detail(id)
    }

    func comments(noteId: String, cursor: String?) async throws -> CommentPage {
        throw APIError.http(503)
    }

    func replies(noteId: String, commentId: String, cursor: String?) async throws -> CommentPage {
        throw APIError.http(503)
    }
}

private final class FailingBrowseURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        switch url.lastPathComponent {
        case "timeout":
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        case "offline":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        default:
            guard let response = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
