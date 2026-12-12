import SwiftUI
import WebKit

/// 同一账号的各个页面由 WebKit 管理登录态，原生层只接收展示所需的账号和笔记数据。
struct WebViewHost: UIViewRepresentable {
    let bridge: XHSWebBridge
    var mobile = false
    var initialURL: String? = nil

    func makeCoordinator() -> XHSWebBridge { bridge }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = bridge.dataStore
        config.defaultWebpagePreferences.preferredContentMode = mobile ? .mobile : .desktop
        config.ignoresViewportScaleLimits = initialURL != nil
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = initialURL != nil
        bridge.attach(view)
        if let initialURL { bridge.load(initialURL) }
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: XHSWebBridge) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        coordinator.detach(uiView)
    }
}
