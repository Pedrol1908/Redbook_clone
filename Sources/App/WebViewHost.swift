import SwiftUI
import WebKit

/// 承载 WKWebView 的容器（隐藏的官方页面宿主）。
/// 所有对 WebKit 的调用都收敛到主线程：WKWebView / WKWebsiteDataStore 只能在主线程用。
struct WebViewHost: UIViewRepresentable {
    /// 官方登录/验证页按移动端渲染。
    /// 桌面 UA 会让验证码组件（桌面版 JS + WebGL）在 iOS WebKit 里加载失败，
    /// 表现就是「安全验证不弹出来」。
    static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Mobile/15E148 Safari/604.1"

    let bridge: XHSWebBridge
    var customUserAgent: String = XHSWebBridge.desktopUserAgent
    var onMount: (@MainActor () async -> Void)? = nil

    final class Coordinator {
        let bridge: XHSWebBridge
        var mountTask: Task<Void, Never>?

        init(bridge: XHSWebBridge) { self.bridge = bridge }
    }

    func makeCoordinator() -> Coordinator { Coordinator(bridge: bridge) }

    func makeUIView(context: Context) -> WKWebView {
        // M0 验收：native 内核启动到首页时，日志里不应出现这一行。
        CrashReporter.mark("WKWebView created by WebViewHost")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = customUserAgent
        MainActor.assumeIsolated {
            bridge.attach(webView)
            if let onMount {
                context.coordinator.mountTask = Task { @MainActor in
                    guard !Task.isCancelled else { return }
                    await onMount()
                }
            }
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// 页面关掉时把这座 WebView 从桥里摘掉，否则桥会继续往已经消失的 WebView 上发请求
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        MainActor.assumeIsolated {
            coordinator.mountTask?.cancel()
            coordinator.bridge.detach(uiView)
        }
    }
}
