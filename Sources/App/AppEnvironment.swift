import Foundation
import Observation

/// 依赖容器：数据源、仓储、埋点、设置、账号。
/// 数据源可热切换（设置页开关），UI 层不感知。
///
/// 启动路径刻意保持很轻：不碰数据库、不碰钥匙串以外的存储、不建 WebView。
/// 隐藏 WebView 由 RootTabView 挂载，启动恢复在 bootstrap 里做，并且有 LaunchGuard 兜底。
@Observable
final class AppEnvironment {
    private(set) var repository: NoteRepository
    let telemetry: Telemetry
    let settings: AppSettings
    /// 官方网页数据源桥（WKWebView 登录态 + 站点签名）。
    let webBridge = XHSWebBridge()
    /// 官方网页数据源的完整能力（读写都走它），与当前选中的数据源无关。
    /// WebViewClient 本身无状态（xsec_token 存在进程级单例里），每次访问新建一个即可。
    var webClient: WebViewClient { WebViewClient(bridge: webBridge) }
    /// 当前选中的 Tab（登录成功后要跳回首页）
    var selectedTab: RootTabView.AppTab = .feed
    /// 搜索浮层开关（搜索不再是 Tab）
    var showSearch: Bool = false
    /// 当前登录账号：启动先吃本地快照，再被网页状态覆盖。
    private(set) var account: XHSAccount?
    /// 钥匙串里保存的账号（多账号）
    private(set) var savedAccounts: [StoredAccount] = []
    private(set) var currentAccountId: String?
    /// 正在「添加账号」流程里：当前会话已清掉，等用户登录另一个号
    private(set) var isAddingAccount = false
    /// 数据源每换一次就 +1，列表页据此强制刷新。
    private(set) var dataSourceVersion: Int = 0
    private(set) var isBootstrapping = false
    /// 安全模式：上次启动在网页内核流程里崩过，这次先不挂 WebView
    var safeMode: Bool = false
    /// 消息未读数（Dock 角标）
    private(set) var unreadCount: Int = 0

    private let accountStore: AccountStore

    init(settings: AppSettings, accountStore: AccountStore = AccountStore(), safeMode: Bool = false) {
        self.settings = settings
        self.accountStore = accountStore
        self.safeMode = safeMode
        self.telemetry = Telemetry(settings: settings)
        self.account = accountStore.load()
        self.savedAccounts = AccountVault.list()
        self.currentAccountId = AccountVault.current()
        self.repository = Self.makeRepository(settings: settings, bridge: webBridge)
        CrashReporter.mark("env init done, accounts=\(self.savedAccounts.count) safe=\(safeMode)")

        // 桥不关心 cookie 存哪儿：启动时问环境要，页面变化时交给环境落盘
        webBridge.cookieProvider = { [weak self] in
            guard let id = self?.currentAccountId else { return [] }
            return AccountVault.cookies(for: id)
        }
        webBridge.cookieSink = { [weak self] cookies in
            await self?.persistCookies(cookies)
        }
    }

    static func live(safeMode: Bool = LaunchGuard.didLastLaunchFail) -> AppEnvironment {
        AppEnvironment(settings: AppSettings(), safeMode: safeMode)
    }

    static func preview() -> AppEnvironment {
        let defaults = UserDefaults(suiteName: "xhsclone.preview") ?? .standard
        let settings = AppSettings(defaults: defaults)
        settings.useFixtures = true
        settings.useWebSource = false
        let environment = AppEnvironment(
            settings: settings,
            accountStore: AccountStore(defaults: defaults)
        )
        if ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest-video") {
            environment.repository = NoteRepository(api: VideoFixtureClient())
        }
        return environment
    }

    /// 切换数据源后调用，重建仓储。
    func reloadDataSource() {
        repository = Self.makeRepository(settings: settings, bridge: webBridge)
        dataSourceVersion &+= 1
    }

    private static func makeRepository(settings: AppSettings, bridge: XHSWebBridge) -> NoteRepository {
        let api: any XHSAPI
        if settings.useNativeAPI {
            // 原生 JSON 接口：签名直接用页面里的官方函数（不需要越狱），cookie 复用网页登录态
            let signer: XHSSigner
            if settings.signatureTemplateJSON != nil || settings.signatureSidecarURL != nil {
                signer = SignatureFactory.make(settings: settings)
            } else {
                signer = SignatureFactory.web(bridge: bridge)
            }
            api = XHSNativeClient(signer: signer, cookieProvider: { await bridge.cookieSnapshot() })
        } else if settings.useWebSource {
            api = WebViewClient(bridge: bridge)
        } else if settings.useFixtures {
            api = FixtureClient()
        } else {
            api = XHSClient(transport: HTTPTransport(), tokenProvider: RelayTokenProvider(settings: settings))
        }
        return NoteRepository(api: api)
    }

    // MARK: - 启动 / 账号

    /// 启动流程：等隐藏 WebView 挂载 → 恢复 cookie（桥内部做）→ 读登录态。
    @MainActor
    func bootstrap() async {
        guard !isBootstrapping, !safeMode else { return }
        isBootstrapping = true
        defer { isBootstrapping = false }
        CrashReporter.mark("bootstrap start")
        _ = await webBridge.waitUntilMounted(timeout: 8)
        CrashReporter.mark("webview mounted=\(webBridge.kernelText)")
        await refreshAccount(reloadPage: false)
        CrashReporter.mark("bootstrap done, loggedIn=\(account?.isLoggedIn ?? false)")
        await refreshUnread()
        // 走到这里说明网页内核这段路是通的，下次启动不用再进安全模式
        LaunchGuard.finish()
    }

    /// 读消息未读数（给 Dock 角标）
    @MainActor
    func refreshUnread() async {
        let count = await webBridge.readUnreadCount()
        unreadCount = max(0, count)
    }

    /// 安全模式下手动重试网页内核
    @MainActor
    func retryWebEngine() async {
        safeMode = false
        LaunchGuard.begin()
        reloadDataSource()
        await bootstrap()
    }

    /// 读登录态与账号信息；reloadPage 时先把官方首页重新加载一遍。
    @MainActor
    func refreshAccount(reloadPage: Bool = true) async {
        if reloadPage {
            _ = await webBridge.loadPage("https://www.xiaohongshu.com/explore")
        }
        let raw = await webBridge.readAccountRaw()
        guard let parsed = XHSAccount(bridgeJSON: raw) else { return }
        guard parsed.isLoggedIn else {
            account = nil
            accountStore.clear()
            return
        }
        var merged = parsed
        // 关注 / 粉丝 / 简介在自己的主页状态里更全
        if !parsed.userId.isEmpty,
           let detailRaw = await webBridge.readProfileRaw(userId: parsed.userId),
           let rich = XHSAccount(bridgeJSON: detailRaw) {
            merged = merged.merging(rich)
        }
        account = merged
        accountStore.save(merged)
        await persistCurrentAccount(merged)
        isAddingAccount = false
    }

    /// 网页登录完成后调用：切到官方数据源、存 cookie、回首页。
    /// 版本号放到最后再 +1：等账号读完再让列表刷新，避免和登录页的 WebView 抢同一个页面上下文。
    @MainActor
    func completeLogin() async {
        settings.useWebSource = true
        settings.useFixtures = false
        await webBridge.snapshotCookies()
        await refreshAccount(reloadPage: true)
        isAddingAccount = false
        reloadDataSource()
        selectedTab = .feed
    }

    // MARK: - 多账号

    /// 把当前账号（资料 + cookie）写进钥匙串，并设为当前账号。
    @MainActor
    private func persistCurrentAccount(_ account: XHSAccount) async {
        guard !account.userId.isEmpty else { return }
        let cookies = await webBridge.cookieSnapshot()
        var stored = AccountVault.list().first { $0.id == account.userId } ?? StoredAccount(
            id: account.userId,
            nickname: account.nickname,
            avatar: account.avatar,
            redId: account.redId,
            cookies: [],
            addedAt: Date(),
            lastUsedAt: Date()
        )
        stored.nickname = account.nickname
        stored.avatar = account.avatar
        stored.redId = account.redId
        if !cookies.isEmpty { stored.cookies = cookies.map(StoredCookie.init) }
        stored.lastUsedAt = Date()
        AccountVault.upsert(stored)
        // 迁移进来的占位账号用完就删
        if account.userId != "legacy" { AccountVault.remove(id: "legacy") }
        AccountVault.setCurrent(account.userId)
        savedAccounts = AccountVault.list()
        currentAccountId = account.userId
    }

    @MainActor
    func persistCurrentAccountIfNeeded() async {
        guard let account, account.isLoggedIn, !account.userId.isEmpty else { return }
        await persistCurrentAccount(account)
    }

    /// 桥把 cookie 快照交回来时落盘（只更新当前账号）
    @MainActor
    private func persistCookies(_ cookies: [HTTPCookie]) async {
        guard let id = currentAccountId, !cookies.isEmpty else { return }
        AccountVault.updateCookies(cookies.map(StoredCookie.init), for: id)
        savedAccounts = AccountVault.list()
    }

    /// 添加账号：先把当前账号存好，再清掉站点数据，让官方页面回到未登录态。
    @MainActor
    func beginAddAccount() async {
        await persistCurrentAccountIfNeeded()
        await webBridge.clearWebsiteData()
        account = nil
        accountStore.clear()
        AccountVault.setCurrent(nil)
        currentAccountId = nil
        isAddingAccount = true
        reloadDataSource()
    }

    /// 切换账号：存当前 → 清站点数据 → 恢复目标账号 cookie → 重新读账号。
    @MainActor
    func switchAccount(to id: String) async {
        guard id != currentAccountId else { return }
        await persistCurrentAccountIfNeeded()
        await webBridge.clearWebsiteData()
        _ = await webBridge.restoreCookies(AccountVault.cookies(for: id))
        AccountVault.setCurrent(id)
        currentAccountId = id
        isAddingAccount = false
        await refreshAccount(reloadPage: true)
        reloadDataSource()
    }

    /// 从钥匙串里删掉一个账号；删的是当前账号就顺便退出登录。
    @MainActor
    func removeAccount(_ id: String) async {
        AccountVault.remove(id: id)
        savedAccounts = AccountVault.list()
        guard currentAccountId == id else { return }
        AccountVault.setCurrent(nil)
        currentAccountId = nil
        await webBridge.clearWebsiteData()
        account = nil
        accountStore.clear()
        reloadDataSource()
    }

    /// 退出登录：删掉当前账号的快照 + 清站点数据。
    @MainActor
    func logout() async {
        if let id = currentAccountId {
            AccountVault.remove(id: id)
            savedAccounts = AccountVault.list()
        }
        AccountVault.setCurrent(nil)
        currentAccountId = nil
        isAddingAccount = false
        await webBridge.logout()
        account = nil
        accountStore.clear()
        NoteTokenStore.shared.clear()
        reloadDataSource()
    }
}

/// 设置项：全部落 UserDefaults，重开 App 不丢。
@Observable
final class AppSettings {
    private enum Keys {
        static let useFixtures = "xhs.settings.useFixtures"
        static let useWebSource = "xhs.settings.useWebSource"
        static let prefersReducedGlass = "xhs.settings.prefersReducedGlass"
        static let useNativeAPI = "xhs.settings.useNativeAPI"
        static let signTemplate = "xhs.settings.signTemplate"
        static let signSidecar = "xhs.settings.signSidecar"
    }

    private let defaults: UserDefaults
    private var storedUseFixtures: Bool
    private var storedUseWebSource: Bool
    private var storedPrefersReducedGlass: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 首次启动默认走官方网页数据源：这个 App 的定位就是看官方内容
        storedUseWebSource = defaults.object(forKey: Keys.useWebSource) as? Bool ?? true
        storedUseFixtures = defaults.object(forKey: Keys.useFixtures) as? Bool ?? false
        storedPrefersReducedGlass = defaults.object(forKey: Keys.prefersReducedGlass) as? Bool ?? false
    }

    /// true 时走 Resources/Fixtures，不发真实请求。
    var useFixtures: Bool {
        get { storedUseFixtures }
        set {
            storedUseFixtures = newValue
            defaults.set(newValue, forKey: Keys.useFixtures)
        }
    }

    /// true 时走官方网页数据源（需要先在网页里登录小红书账号）。
    var useWebSource: Bool {
        get { storedUseWebSource }
        set {
            storedUseWebSource = newValue
            defaults.set(newValue, forKey: Keys.useWebSource)
        }
    }

    /// true 时走原生接口（需要先配好签名）
    var useNativeAPI: Bool {
        get { defaults.bool(forKey: Keys.useNativeAPI) }
        set { defaults.set(newValue, forKey: Keys.useNativeAPI) }
    }

    /// 抓包得到的 header 模板（JSON 字符串）
    var signatureTemplateJSON: String? {
        get { defaults.string(forKey: Keys.signTemplate) }
        set { defaults.set(newValue, forKey: Keys.signTemplate) }
    }

    /// 伴生进程地址（越狱机上的签名服务）
    var signatureSidecarURL: URL? {
        get {
            guard let raw = defaults.string(forKey: Keys.signSidecar), !raw.isEmpty else { return nil }
            return URL(string: raw)
        }
        set { defaults.set(newValue?.absoluteString ?? "", forKey: Keys.signSidecar) }
    }

    /// 关闭玻璃后全站退回不透明，用于低端机与辅助功能。
    var prefersReducedGlass: Bool {
        get { storedPrefersReducedGlass }
        set {
            storedPrefersReducedGlass = newValue
            defaults.set(newValue, forKey: Keys.prefersReducedGlass)
        }
    }

    /// 中转服务地址，App 永远不直接持有 JustOneAPI Token。
    var relayBaseURL: URL = {
        let raw = Bundle.main.object(forInfoDictionaryKey: "RelayBaseURL") as? String
        return URL(string: raw ?? "https://your-relay.example.workers.dev") ?? URL(string: "https://example.com")!
    }()

    /// 中转服务要求的 x-app-key（不是 JustOneAPI Token，Token 只在中转服务里）。
    var relayAppKey: String = Bundle.main.object(forInfoDictionaryKey: "RelayAppKey") as? String ?? ""
}
