import Foundation
import Observation

/// 依赖容器：内核、仓储、埋点、设置、账号。
/// 数据源通过 NativeKernel 契约热切换，UI 层不感知。
///
/// 启动路径刻意保持很轻：native 内核不创建 WKWebView，不碰数据库。
/// WebBridge 只在网页兜底内核下挂载，并且有 LaunchGuard 兜底。
@Observable
final class AppEnvironment {
    private(set) var repository: NoteRepository
    /// 当前内核（M0 契约）：native 默认，fixture / web / relay 均为可替换实现。
    private(set) var kernel: any NativeKernel
    let telemetry: Telemetry
    let settings: AppSettings
    /// 官方网页数据源桥：只在网页兜底内核下使用。
    let webBridge = XHSWebBridge()
    /// 官方网页数据源的完整能力（读写都走它），与当前选中的数据源无关。
    /// WebViewClient 本身无状态（xsec_token 存在进程级单例里），每次访问新建一个即可。
    var webClient: WebViewClient { WebViewClient(bridge: webBridge) }
    /// 当前选中的 Tab（登录成功后要跳回首页）
    var selectedTab: RootTabView.AppTab = .feed
    /// 当前登录账号：启动先吃本地快照，再被网页状态覆盖。
    private(set) var account: XHSAccount?
    /// 钥匙串里保存的账号（多账号）
    private(set) var savedAccounts: [StoredAccount] = []
    private(set) var currentAccountId: String?
    /// 正在「添加账号」流程里：当前会话已清掉，等用户登录另一个号
    private(set) var isAddingAccount = false
    /// 数据源每换一次就 +1，列表页据此强制刷新。
    private(set) var dataSourceVersion: Int = 0
    private(set) var browseSessionNeedsLogin = false
    private(set) var isBootstrapping = false
    /// 安全模式：上次启动在网页内核流程里崩过，这次先不挂 WebView
    var safeMode: Bool = false

    private let accountStore: AccountStore
    @ObservationIgnored private lazy var publicBrowseRepository = NoteRepository(api: GuestHTMLClient())

    func noteRepository(isFromPublicFeed: Bool) -> NoteRepository {
        if isFromPublicFeed, kernel.kind == .native { return publicBrowseRepository }
        return repository
    }

    init(settings: AppSettings, accountStore: AccountStore = AccountStore(), safeMode: Bool = false) {
        self.settings = settings
        self.accountStore = accountStore
        self.safeMode = safeMode
        self.telemetry = Telemetry(settings: settings)
        self.account = accountStore.load()
        self.savedAccounts = AccountVault.list()
        self.currentAccountId = AccountVault.current()
        let kernel = Self.makeKernel(settings: settings, accountStore: accountStore, bridge: webBridge)
        self.kernel = kernel
        self.repository = NoteRepository(api: kernel.makeBrowseAPI())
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
        settings.useNativeAPI = false
        let environment = AppEnvironment(
            settings: settings,
            accountStore: AccountStore(defaults: defaults)
        )
        if ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest-video") {
            environment.repository = NoteRepository(api: VideoFixtureClient())
        }
        return environment
    }

    /// 切换数据源后调用，重建内核与仓储。
    func reloadDataSource() {
        let kernel = Self.makeKernel(settings: settings, accountStore: accountStore, bridge: webBridge)
        self.kernel = kernel
        repository = NoteRepository(api: kernel.makeBrowseAPI())
        browseSessionNeedsLogin = false
        dataSourceVersion &+= 1
    }

    func markBrowseSessionNeedsLogin(repository: NoteRepository) {
        guard kernel.kind == .native, self.repository === repository, account?.isLoggedIn == true else { return }
        browseSessionNeedsLogin = true
    }

    /// 按设置装配内核：fixture > web 兜底 > native（默认）> 中转服务。
    private static func makeKernel(settings: AppSettings, accountStore: AccountStore, bridge: XHSWebBridge) -> any NativeKernel {
        if settings.useFixtures { return FixtureKernel() }
        // 网页数据源优先：官方页面自己完成签名/风控，浏览 UI 仍是原生 SwiftUI。
        if settings.useWebSource { return WebKernel(bridge: bridge, accountStore: accountStore) }
        if settings.useNativeAPI { return NativeBrowseKernel(settings: settings, accountStore: accountStore) }
        return RelayKernel(settings: settings)
    }

    // MARK: - 启动 / 账号

    /// 启动流程：native 内核只恢复本地会话；网页兜底内核才等 WebView 挂载。
    @MainActor
    func bootstrap() async {
        guard !isBootstrapping, !safeMode else { return }
        isBootstrapping = true
        defer { isBootstrapping = false }
        CrashReporter.mark("bootstrap start kernel=\(kernel.kind.rawValue)")
        if kernel.kind == .web {
            _ = await webBridge.waitUntilMounted(timeout: 8)
            CrashReporter.mark("webview mounted=\(webBridge.kernelText)")
            await refreshAccount(reloadPage: false)
        } else {
            let startupKernel = kernel
            await startupKernel.start()
            let restoredAccount = await startupKernel.loadAccount()
            if kernel === startupKernel, !Task.isCancelled {
                account = restoredAccount
            }
        }
        CrashReporter.mark("bootstrap done kernel=\(kernel.kind.rawValue) loggedIn=\(account?.isLoggedIn ?? false)")
        LaunchGuard.finish()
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
    @discardableResult
    func refreshAccount(reloadPage: Bool = true) async -> Bool {
        if kernel.kind == .native {
            guard let id = currentAccountId else { return false }
            let version = dataSourceVersion
            guard let result = await verifiedAccount(cookies: NativeSession.cookies(for: id)),
                  version == dataSourceVersion, id == currentAccountId, result.account.userId == id,
                  NativeSession.save(account: result.account, cookies: result.cookies) else { return false }
            accountStore.save(result.account)
            account = result.account
            savedAccounts = AccountVault.list()
            return true
        }
        if reloadPage {
            _ = await webBridge.loadPage("https://www.xiaohongshu.com/explore")
        }
        let raw = await webBridge.readAccountRaw()
        guard !Task.isCancelled, let parsed = XHSAccount(bridgeJSON: raw) else { return false }
        guard parsed.isLoggedIn else {
            account = nil
            accountStore.clear()
            return false
        }
        var merged = parsed
        // 关注 / 粉丝 / 简介在自己的主页状态里更全
        if !parsed.userId.isEmpty,
           let detailRaw = await webBridge.readProfileRaw(userId: parsed.userId),
           let rich = XHSAccount(bridgeJSON: detailRaw) {
            merged = merged.merging(rich)
        }
        guard !Task.isCancelled else { return false }
        account = merged
        accountStore.save(merged)
        await persistCurrentAccount(merged)
        isAddingAccount = false
        return true
    }

    /// 验证和保存必须使用同一次会话，避免验证通过后又读到别的页面上的账号。
    @MainActor
    private func verifiedAccount(cookies: [HTTPCookie]) async -> NativeLoginResult? {
        guard !Task.isCancelled, let session = NativeSession.webSession(in: cookies) else { return nil }
        let login = XHSNativeLogin()
        login.seed([session])
        guard let confirmed = try? await login.currentUser(), !Task.isCancelled, confirmed.isLoggedIn else { return nil }
        return NativeLoginResult(account: confirmed, cookies: login.allCookies(), session: "", ssk: "", profileLoaded: true)
    }

    /// 登录完成后调用：把官方页面拿到的 cookie 落进钥匙串，再切回 native 内核。
    /// 登录页可以只是临时 WebView 验证层，数据与浏览仍然走原生内核。
    @MainActor
    func completeLogin() async -> Bool {
        let cookies = await webBridge.cookieSnapshot()
        guard !Task.isCancelled, NativeSession.webSession(in: cookies) != nil else { return false }
        DeviceFingerprint.adopt(from: cookies)
        guard let result = await verifiedAccount(cookies: cookies) else { return false }
        return completeNativeLogin(result)
    }

    /// 服务端确认账号后保存会话，并返回首页。
    @MainActor
    func completeNativeLogin(_ result: NativeLoginResult) -> Bool {
        let confirmedAccount = result.account
        guard !Task.isCancelled, result.profileLoaded,
              NativeSession.save(account: confirmedAccount, cookies: result.cookies) else { return false }
        NoteTokenStore.shared.clear()
        accountStore.save(confirmedAccount)
        account = confirmedAccount
        currentAccountId = confirmedAccount.userId
        DeviceFingerprint.adopt(from: result.cookies)
        savedAccounts = AccountVault.list()
        settings.useNativeAPI = true
        settings.useWebSource = false
        settings.useFixtures = false
        isAddingAccount = false
        reloadDataSource()
        selectedTab = .feed
        return true
    }

    // MARK: - 多账号

    /// 把当前账号（资料 + cookie）写进钥匙串，并设为当前账号。
    @MainActor
    private func persistCurrentAccount(_ account: XHSAccount) async {
        guard !account.userId.isEmpty else { return }
        let cookies = await webBridge.cookieSnapshot()
        // 官方页登录后，把官方 a1 / webId 接管为设备身份；否则 JSC 签名用的 a1 与 cookie 不一致，homefeed 会 406
        DeviceFingerprint.adopt(from: cookies)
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
        guard kernel.kind == .web, let account, account.isLoggedIn, !account.userId.isEmpty else { return }
        await persistCurrentAccount(account)
    }

    /// 桥把 cookie 快照交回来时落盘（只更新当前账号）
    @MainActor
    private func persistCookies(_ cookies: [HTTPCookie]) async {
        guard kernel.kind == .web, let id = currentAccountId, !cookies.isEmpty else { return }
        DeviceFingerprint.adopt(from: cookies)
        AccountVault.updateCookies(cookies.map(StoredCookie.init), for: id)
        savedAccounts = AccountVault.list()
    }

    /// 添加账号：先把当前账号存好，再清掉站点数据，让官方页面回到未登录态。
    @MainActor
    func beginAddAccount() async {
        await persistCurrentAccountIfNeeded()
        await beginReauthentication()
    }

    /// 用户重新登录时清理当前网页会话，保留已保存的账号。
    @MainActor
    func beginReauthentication() async {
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
        if kernel.kind == .native {
            let version = dataSourceVersion
            guard let result = await verifiedAccount(cookies: NativeSession.cookies(for: id)),
                  version == dataSourceVersion, result.account.userId == id else { return }
            _ = completeNativeLogin(result)
            return
        }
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
        static let kernelGeneration = "xhs.settings.kernelGeneration"
    }

    private let defaults: UserDefaults
    private var storedUseFixtures: Bool
    private var storedUseWebSource: Bool
    private var storedUseNativeAPI: Bool
    private var storedPrefersReducedGlass: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        storedUseFixtures = defaults.object(forKey: Keys.useFixtures) as? Bool ?? false
        storedUseWebSource = defaults.object(forKey: Keys.useWebSource) as? Bool ?? false
        storedUseNativeAPI = defaults.object(forKey: Keys.useNativeAPI) as? Bool ?? true
        storedPrefersReducedGlass = defaults.object(forKey: Keys.prefersReducedGlass) as? Bool ?? false
        // 内核代际迁移 3：默认原生内核（JSC 签名 + URLSession），不再回退网页数据源。
        if defaults.integer(forKey: Keys.kernelGeneration) < 3 {
            storedUseNativeAPI = true
            storedUseWebSource = false
            defaults.set(true, forKey: Keys.useNativeAPI)
            defaults.set(false, forKey: Keys.useWebSource)
            defaults.set(3, forKey: Keys.kernelGeneration)
        }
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
            if newValue {
                storedUseNativeAPI = false
                defaults.set(false, forKey: Keys.useNativeAPI)
            }
        }
    }

    /// true 时走原生内核（默认）：JSC 签名 + URLSession，不创建 WKWebView。
    var useNativeAPI: Bool {
        get { storedUseNativeAPI }
        set {
            storedUseNativeAPI = newValue
            defaults.set(newValue, forKey: Keys.useNativeAPI)
            if newValue {
                storedUseWebSource = false
                defaults.set(false, forKey: Keys.useWebSource)
            }
        }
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
