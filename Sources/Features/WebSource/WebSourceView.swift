import SwiftUI
import WebKit

/// 小红书网页数据源（调试页）：
/// 上面的 WKWebView 用来登录小红书账号，下面的按钮读页面状态。
/// 注意：原生直调接口需要站点签名（裸 fetch 会被网关拒绝 HTTP 500），所以这里不再提供直调探针。
struct WebSourceView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    private var bridge: XHSWebBridge { environment.webBridge }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WebViewHost(bridge: bridge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Button("登录态") { Task { await bridge.checkLogin() } }
                        Button("页面状态") { Task { await bridge.readState() } }
                        Button("签名函数") { Task { await bridge.checkSigner() } }
                        Button("DOM计数") { Task { await bridge.readDOMDebug() } }
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 12))
                    .disabled(bridge.isBusy)

                    HStack(spacing: 6) {
                        Button("账号") { Task { _ = await bridge.readAccountRaw() } }
                        Button("存Cookie") { Task { await bridge.snapshotCookies() } }
                        Button("恢复Cookie") { Task { await bridge.restoreCookiesIfNeeded() } }
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 12))
                    .disabled(bridge.isBusy)

                    HStack(spacing: 6) {
                        Button("首页状态") {
                            Task {
                                _ = await bridge.loadPage("https://www.xiaohongshu.com/explore")
                                await bridge.readFeedState()
                            }
                        }
                        Button("搜索状态") {
                            Task {
                                _ = await bridge.loadPage("https://www.xiaohongshu.com/search_result?keyword=%E5%92%96%E5%95%A1")
                                await bridge.readSearchState()
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 12))
                    .disabled(bridge.isBusy)
                }
                .padding(8)

                ScrollView {
                    Text(bridge.lastResult.isEmpty ? "先在上面登录小红书账号，再点按钮测试。" : String(bridge.lastResult.prefix(2000)))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 200)
                .background(Theme.Color.surface)
            }
            .onAppear { bridge.userFacingActive = true }
            .onDisappear { bridge.userFacingActive = false }
            .navigationTitle("小红书网页数据源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("重载") { bridge.load() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

/// 承载 WKWebView 的容器。
/// 所有对 WebKit 的调用都收敛到主线程：WKWebView / WKWebsiteDataStore 都只能在主线程用，
/// 之前桥的方法是非隔离的，从 async 上下文（数据源）调用时会跑到后台线程，真机上直接崩。
struct WebViewHost: UIViewRepresentable {
    let bridge: XHSWebBridge

    final class Coordinator {
        let bridge: XHSWebBridge
        init(bridge: XHSWebBridge) { self.bridge = bridge }
    }

    func makeCoordinator() -> Coordinator { Coordinator(bridge: bridge) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = XHSWebBridge.desktopUserAgent
        MainActor.assumeIsolated {
            bridge.attach(webView)
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// 页面关掉时把这座 WebView 从桥里摘掉，否则桥会继续往已经消失的 WebView 上发请求
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        MainActor.assumeIsolated {
            coordinator.bridge.detach(uiView)
        }
    }
}
