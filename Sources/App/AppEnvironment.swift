import Foundation
import Observation

/// 依赖容器：数据源、仓储、埋点、设置、账号。
/// 数据源可热切换（设置页开关），UI 层不感知。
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
    /// 当前登录账号：启动先吃本地快照，再被网页状态覆盖。
    private(set) var account: XHSAccount?
    /// 数据源每换一次就 +1，列表页据此强制刷新。
    private(set) var dataSourceVersion: Int = 0
    private(set) var isBootstrapping = false

    private let persistence: Persistence
    private let accountStore: AccountStore

    init(persistence: Persistence, settings: AppSettings, accountStore: AccountStore = AccountStore()) {
        self.persistence = persistence
        self.settings = settings
        self.accountStore = accountStore
        self.telemetry = Telemetry(settings: settings)
        self.account = accountStore.load()
        self.repository = Self.makeRepository(settings: settings, persistence: persistence, bridge: webBridge)
    }

    static func live() -> AppEnvironment {
        AppEnvironment(persistence: .shared, settings: AppSettings())
    }

    static func preview() -> AppEnvironment {
        let defaults = UserDefaults(suiteName: "xhsclone.preview") ?? .standard
        let settings = AppSettings(defaults: defaults)
        settings.useFixtures = true
        settings.useWebSource = false
        return AppEnvironment(
            persistence: .inMemory,
            settings: settings,
            accountStore: AccountStore(defaults: defaults)
        )
    }

    /// 切换数据源后调用，重建仓储。
    func reloadDataSource() {
        repository = Self.makeRepository(settings: settings, persistence: persistence, bridge: webBridge)
        dataSourceVersion &+= 1
    }

    private static func makeRepository(settings: AppSettings, persistence: Persistence, bridge: XHSWebBridge) -> NoteRepository {
        let api: any XHSAPI
        if settings.useWebSource {
            api = WebViewClient(bridge: bridge)
        } else if settings.useFixtures {
            api = FixtureClient()
        } else {
            api = XHSClient(transport: HTTPTransport(), tokenProvider: RelayTokenProvider(settings: settings))
        }
        return NoteRepository(api: api, persistence: persistence)
    }

    // MARK: - 启动 / 账号

    /// 启动流程：等隐藏 WebView 挂载 → 恢复 cookie（桥内部做）→ 读登录态。
    @MainActor
    func bootstrap() async {
        guard !isBootstrapping else { return }
        isBootstrapping = true
        defer { isBootstrapping = false }
        _ = await webBridge.waitUntilMounted(timeout: 6)
        await refreshAccount(reloadPage: false)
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
        await webBridge.snapshotCookies()
    }

    /// 网页登录完成后调用：切到官方数据源、存 cookie、回首页。
    /// 版本号放到最后再 +1：等账号读完再让列表刷新，避免和登录页的 WebView 抢同一个页面上下文。
    @MainActor
    func completeLogin() async {
        settings.useWebSource = true
        settings.useFixtures = false
        await webBridge.snapshotCookies()
        await refreshAccount(reloadPage: true)
        reloadDataSource()
        selectedTab = .feed
    }

    /// 退出登录：清 cookie、清站点数据、清本地账号快照。
    @MainActor
    func logout() async {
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
