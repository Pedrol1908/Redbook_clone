import Foundation
import Observation
import WebKit

/// 只在本地记录账号和 WebKit 数据空间的对应关系。登录凭据由官网和 WebKit 管理。
struct WebAccountProfile: Identifiable, Codable {
    let id: String
    let storeID: UUID
    let nickname: String
    let avatar: String
    let redId: String

    var avatarURL: URL? { URL(xhsSafe: avatar) }

    init(account: XHSAccount, storeID: UUID) {
        id = account.userId
        self.storeID = storeID
        nickname = account.nickname
        avatar = account.avatar
        redId = account.redId
    }
}

@MainActor
@Observable
final class AppEnvironment {
    private struct Accounts: Codable {
        var activeID: String?
        var profiles: [WebAccountProfile] = []
        var active: WebAccountProfile? { profiles.first { $0.id == activeID } }
    }

    private static let accountsKey = "browse.webAccounts.v1"
    private let defaults: UserDefaults
    private var accounts: Accounts
    var savedAccounts: [WebAccountProfile] { accounts.profiles }
    var currentAccountId: String? { accounts.active?.id }
    private(set) var account: XHSAccount?
    private(set) var repository: NoteRepository
    private(set) var kernel: any NativeKernel
    private(set) var webBridge: XHSWebBridge
    private(set) var feedBridge: XHSWebBridge
    private(set) var dataSourceVersion = 0
    private(set) var browseSessionNeedsLogin = false
    private(set) var likes: [String: (active: Bool, count: Int)] = [:]
    private(set) var safeMode: Bool
    let telemetry: Telemetry
    let settings: AppSettings
    var selectedTab: RootTabView.AppTab = .feed
    var webClient: WebViewClient { WebViewClient(bridge: webBridge) }
    // 只在官网已确认身份后读取账号的本地记录，旧版混合记录不分配给任何新账号。
    var interactions: InteractionLog { InteractionLog(defaults: defaults, userID: account?.userId) }
    var searchHistory: SearchHistoryStore { SearchHistoryStore(defaults: defaults, userID: account?.userId) }

    init(settings: AppSettings, defaults: UserDefaults = .standard, fixtures: Bool = false, safeMode: Bool = false) {
        let saved = defaults.data(forKey: Self.accountsKey).flatMap { try? JSONDecoder().decode(Accounts.self, from: $0) }
        let accounts = fixtures ? Accounts() : saved ?? Accounts()
        self.accounts = accounts
        self.settings = settings
        self.defaults = defaults
        self.safeMode = safeMode
        self.telemetry = Telemetry(settings: settings)
        let store = accounts.active.map { WKWebsiteDataStore(forIdentifier: $0.storeID) } ?? .nonPersistent()
        let browser = XHSWebBridge(dataStore: store, expectedUserID: accounts.active?.id)
        self.webBridge = browser
        self.feedBridge = XHSWebBridge(dataStore: store, expectedUserID: accounts.active?.id)
        let engine: any NativeKernel
        if fixtures { engine = FixtureKernel() }
        else { engine = WebKernel(bridge: browser) }
        self.kernel = engine
        self.repository = NoteRepository(api: engine.makeBrowseAPI())
        observeViewer()
    }

    static func live(safeMode: Bool = LaunchGuard.didLastLaunchFail) -> AppEnvironment {
        AppEnvironment(settings: AppSettings(), safeMode: safeMode)
    }

    static func preview() -> AppEnvironment {
        let defaults = UserDefaults(suiteName: "xhsclone.preview") ?? .standard
        let environment = AppEnvironment(settings: AppSettings(defaults: defaults), defaults: defaults, fixtures: true)
        if ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest-video") {
            environment.repository = NoteRepository(api: VideoFixtureClient())
        }
        return environment
    }

    func noteRepository(isFromPublicFeed: Bool) -> NoteRepository { repository }

    func rememberInteraction(note: Note, detail: NoteDetail, source: NoteRepository) {
        guard source === repository, account?.isLoggedIn == true, !note.isFromPublicFeed,
              note.id == detail.id else { return }
        likes[note.id] = (detail.isLiked, detail.likeCount)
        var updated = note
        updated.likeCount = detail.likeCount
        updated.isLiked = detail.isLiked
        if detail.isLiked { interactions.record(updated, kind: .liked) }
        else { interactions.remove(note.id, kind: .liked) }
        if detail.isCollected { interactions.record(updated, kind: .collected) }
        else { interactions.remove(note.id, kind: .collected) }
    }

    func markBrowseSessionNeedsLogin(repository: NoteRepository) {
        guard self.repository === repository, currentAccountId != nil else { return }
        browseSessionNeedsLogin = true
    }

    private func observeViewer() {
        // 长时间看详情后仍要从同一位置继续浏览首页。
        feedBridge.idleTimeout = 0
        feedBridge.accountChanged = { [weak self, weak feedBridge] viewer in
            guard let self, self.feedBridge === feedBridge else { return }
            browseSessionNeedsLogin = viewer == nil
            if viewer == nil { likes.removeAll() }
            if let viewer, viewer.userId == account?.userId {
                account = account?.merging(viewer)
            } else {
                account = viewer
            }
        }
    }

    func bootstrap() async {
        guard !safeMode else { return }
        if kernel.kind == .web { _ = await feedBridge.waitUntilMounted() }
        LaunchGuard.finish()
    }

    func retryWebEngine() async {
        safeMode = false
        LaunchGuard.begin()
        dataSourceVersion &+= 1
        await bootstrap()
    }

    @discardableResult
    func refreshAccount(reloadPage: Bool = true) async -> Bool {
        guard currentAccountId != nil else { return false }
        let bridge = webBridge
        guard await bridge.loadPage(XHSWebBridge.defaultExploreURL, forceReload: reloadPage) else { return false }
        let viewer = await bridge.confirmedViewer()
        guard !Task.isCancelled, bridge === webBridge else { return false }
        let confirmed = viewer?.userId == currentAccountId
        feedBridge.accountChanged?(confirmed ? viewer : nil)
        return confirmed
    }

    // 首页和详情独立导航，防止读个人资料、搜索或打开笔记时替换正在加载的推荐页。
    private func activate(store: WKWebsiteDataStore, viewer: XHSAccount?) {
        account = viewer
        browseSessionNeedsLogin = false
        likes.removeAll()
        let id = currentAccountId
        webBridge = XHSWebBridge(dataStore: store, expectedUserID: id)
        feedBridge = XHSWebBridge(dataStore: store, expectedUserID: id)
        observeViewer()
        kernel = WebKernel(bridge: webBridge)
        repository = NoteRepository(api: kernel.makeBrowseAPI())
        NoteTokenStore.shared.clear()
        dataSourceVersion &+= 1
        selectedTab = .feed
    }

    private func saveAccounts() {
        if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: Self.accountsKey) }
    }

    @discardableResult
    func completeWebsiteLogin(_ viewer: XHSAccount, store: WKWebsiteDataStore) -> Bool {
        guard !Task.isCancelled, viewer.isLoggedIn, !viewer.userId.isEmpty, let storeID = store.identifier else { return false }
        let previous = savedAccounts.first { $0.id == viewer.userId }
        accounts.profiles.removeAll { $0.id == viewer.userId || $0.storeID == storeID }
        accounts.profiles.insert(WebAccountProfile(account: viewer, storeID: storeID), at: 0)
        accounts.activeID = viewer.userId
        saveAccounts()
        activate(store: store, viewer: viewer)
        if let previous, previous.storeID != storeID {
            Self.discardStore(WKWebsiteDataStore(forIdentifier: previous.storeID))
        }
        return true
    }

    func switchAccount(to id: String) {
        guard let profile = savedAccounts.first(where: { $0.id == id }), currentAccountId != id else { return }
        accounts.activeID = id
        saveAccounts()
        activate(store: WKWebsiteDataStore(forIdentifier: profile.storeID), viewer: nil)
    }

    func removeAccount(_ id: String) {
        guard let profile = savedAccounts.first(where: { $0.id == id }) else { return }
        let current = currentAccountId == id
        let store = current ? feedBridge.dataStore : WKWebsiteDataStore(forIdentifier: profile.storeID)
        accounts.profiles.removeAll { $0.id == id }
        if current { accounts.activeID = nil }
        saveAccounts()
        if current { activate(store: .nonPersistent(), viewer: nil) }
        Self.discardStore(store)
    }

    func logout() {
        if let id = currentAccountId { removeAccount(id) }
    }

    static func discardStore(_ store: WKWebsiteDataStore) {
        guard let id = store.identifier else { return }
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
            WKWebsiteDataStore.remove(forIdentifier: id) { _ in }
        }
    }
}

@Observable
final class AppSettings {
    private static let glassKey = "xhs.settings.prefersReducedGlass"
    private let defaults: UserDefaults
    var prefersReducedGlass: Bool {
        didSet { defaults.set(prefersReducedGlass, forKey: Self.glassKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.prefersReducedGlass = defaults.bool(forKey: Self.glassKey)
    }

    /// 中转服务地址，App 永远不直接持有 JustOneAPI Token。
    var relayBaseURL: URL = {
        let raw = Bundle.main.object(forInfoDictionaryKey: "RelayBaseURL") as? String
        return URL(string: raw ?? "https://your-relay.example.workers.dev") ?? URL(string: "https://example.com")!
    }()

    /// 中转服务要求的 x-app-key（不是 JustOneAPI Token，Token 只在中转服务里）。
    var relayAppKey: String = Bundle.main.object(forInfoDictionaryKey: "RelayAppKey") as? String ?? ""
}
