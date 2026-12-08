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
    func testPhoneVerificationKeepsTheOriginalForm() {
        let model = LoginViewModel()
        model.phone = "13800000000"

        model.reportPhoneError(APIError.http(406), sendingCode: true)

        XCTAssertEqual(model.officialPanel, .phone)
        XCTAssertEqual(model.phone, "13800000000")
        model.returnToPhoneForm()
        XCTAssertNil(model.officialPanel)
        XCTAssertEqual(model.phone, "13800000000")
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
