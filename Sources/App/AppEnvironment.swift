import Foundation
import Observation

/// 依赖容器：数据源、仓储、埋点、设置。
/// 数据源可热切换（Profile 页开关），UI 层不感知。
@Observable
final class AppEnvironment {
    private(set) var repository: NoteRepository
    let telemetry: Telemetry
    let settings: AppSettings
    /// 官方网页数据源桥（WKWebView 登录态 + 站点签名）。
    let webBridge = XHSWebBridge()
    /// 当前选中的 Tab（登录成功后要跳回首页）
    var selectedTab: RootTabView.AppTab = .feed
    private let persistence: Persistence

    init(persistence: Persistence, settings: AppSettings) {
        self.persistence = persistence
        self.settings = settings
        self.telemetry = Telemetry(settings: settings)
        self.repository = Self.makeRepository(settings: settings, persistence: persistence, bridge: webBridge)
    }

    static func live() -> AppEnvironment {
        AppEnvironment(persistence: .shared, settings: AppSettings())
    }

    static func preview() -> AppEnvironment {
        let settings = AppSettings()
        settings.useFixtures = true
        return AppEnvironment(persistence: .inMemory, settings: settings)
    }

    /// 切换数据源后调用，重建仓储。
    func reloadDataSource() {
        repository = Self.makeRepository(settings: settings, persistence: persistence, bridge: webBridge)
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
}

@Observable
final class AppSettings {
    /// true 时走 Resources/Fixtures，不发真实请求。
    var useFixtures: Bool = true
    /// true 时走官方网页数据源（需要先在网页里登录小红书账号）。
    var useWebSource: Bool = false
    /// 中转服务地址，App 永远不直接持有 JustOneAPI Token。
    var relayBaseURL: URL = {
        let raw = Bundle.main.object(forInfoDictionaryKey: "RelayBaseURL") as? String
        return URL(string: raw ?? "https://your-relay.example.workers.dev") ?? URL(string: "https://example.com")!
    }()
    /// 中转服务要求的 x-app-key（不是 JustOneAPI Token，Token 只在中转服务里）。
    var relayAppKey: String = Bundle.main.object(forInfoDictionaryKey: "RelayAppKey") as? String ?? ""
    /// 关闭玻璃后全站退回不透明，用于低端机与辅助功能。
    var prefersReducedGlass: Bool = false
}
