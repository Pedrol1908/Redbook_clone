import Foundation

/// 内核种类：UI 与诊断只认这个枚举，不感知具体实现类。
enum KernelKind: String, Sendable {
    case native
    case web
    case fixture
    case relay
}

/// 内核契约（M0）。
///
/// 约束：
/// - `native` 实现的 `start()` / `makeBrowseAPI()` 不得创建或依赖 WKWebView；
/// - UI 只通过 `XHSAPI` 取数据，不直接碰内核实现；
/// - 会话、签名、设备身份都收在内核内部，AppEnvironment 只负责生命周期。
protocol NativeKernel: AnyObject {
    var kind: KernelKind { get }
    var displayName: String { get }
    var isReady: Bool { get }
    func start() async
    func makeBrowseAPI() -> any XHSAPI
    func loadAccount() async -> XHSAccount?
    func cookies() -> [HTTPCookie]
    func logout() async
}

/// 原生内核：官方 JS 签名（JavaScriptCore）+ URLSession 直连官方接口。
/// 启动路径不创建 WKWebView，不依赖网页登录态。
final class NativeBrowseKernel: NativeKernel {
    let kind: KernelKind = .native
    private let settings: AppSettings
    private let accountStore: AccountStore
    private(set) var isReady = false

    init(settings: AppSettings, accountStore: AccountStore) {
        self.settings = settings
        self.accountStore = accountStore
    }

    var displayName: String { "原生内核（JSC 签名 + URLSession）" }

    func start() async {
        // 只做资源存在性检查；JSContext 第一次签名时才懒初始化，避免拖慢启动。
        let hasRuntime = Bundle.main.url(forResource: "runtime", withExtension: "js", subdirectory: "Signer") != nil
            || Bundle.main.url(forResource: "runtime", withExtension: "js") != nil
        isReady = hasRuntime
    }

    func makeBrowseAPI() -> any XHSAPI {
        let signer: XHSSigner
        if settings.signatureTemplateJSON != nil || settings.signatureSidecarURL != nil {
            signer = SignatureFactory.make(settings: settings)
        } else {
            signer = SignatureFactory.native()
        }
        return XHSNativeClient(signer: signer, cookieProvider: { [weak self] in
            self?.cookies() ?? []
        })
    }

    func loadAccount() async -> XHSAccount? {
        // 没有 cookie 的旧快照不算已登录，避免首页拿空会话去请求。
        guard !cookies().isEmpty else { return nil }
        return accountStore.load()
    }

    func cookies() -> [HTTPCookie] {
        guard let id = AccountVault.current() else { return [] }
        return AccountVault.cookies(for: id)
    }

    func logout() async {
        if let id = AccountVault.current() { AccountVault.remove(id: id) }
        AccountVault.setCurrent(nil)
        accountStore.clear()
    }
}

/// 样例数据内核：UI 开发、截图、UI 测试用，不发网络请求。
final class FixtureKernel: NativeKernel {
    let kind: KernelKind = .fixture
    let isReady = true
    private let api = FixtureClient()

    var displayName: String { "样例数据（Fixtures）" }
    func start() async {}
    func makeBrowseAPI() -> any XHSAPI { api }
    func loadAccount() async -> XHSAccount? { nil }
    func cookies() -> [HTTPCookie] { [] }
    func logout() async {}
}

/// 中转服务内核：备用数据源（JustOneAPI 经自建 Worker 转发）。
final class RelayKernel: NativeKernel {
    let kind: KernelKind = .relay
    let isReady = true
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    var displayName: String { "中转服务（JustOneAPI）" }
    func start() async {}
    func makeBrowseAPI() -> any XHSAPI {
        XHSClient(transport: HTTPTransport(), tokenProvider: RelayTokenProvider(settings: settings))
    }
    func loadAccount() async -> XHSAccount? { nil }
    func cookies() -> [HTTPCookie] { [] }
    func logout() async {}
}

/// 网页兜底内核：仅调试/旧版本回退用，会挂 WKWebView。
final class WebKernel: NativeKernel {
    let kind: KernelKind = .web
    let isReady = true
    private let bridge: XHSWebBridge
    private let accountStore: AccountStore

    init(bridge: XHSWebBridge, accountStore: AccountStore) {
        self.bridge = bridge
        self.accountStore = accountStore
    }

    var displayName: String { "网页兜底内核（WKWebView）" }
    func start() async {
        _ = await bridge.waitUntilMounted(timeout: 8)
    }
    func makeBrowseAPI() -> any XHSAPI { WebViewClient(bridge: bridge) }
    func loadAccount() async -> XHSAccount? { accountStore.load() }
    func cookies() -> [HTTPCookie] { [] }
    func logout() async {
        await bridge.logout()
    }
}
