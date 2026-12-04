import SwiftUI
import WebKit

/// 小红书网页数据源（验证版）：
/// 上面的 WKWebView 用来登录小红书账号，下面的按钮验证能不能借页面的签名取到数据。
struct WebSourceView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var noteId = ""
    @State private var xsecToken = ""

    private var bridge: XHSWebBridge { environment.webBridge }

    private var shownResult: String {
        let text = bridge.lastResult
        if text.isEmpty { return "先在上面登录小红书账号，再点按钮测试。" }
        return String(text.prefix(2000))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WebViewHost(bridge: bridge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("noteId", text: $noteId)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        TextField("xsec_token（可选）", text: $xsecToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }

                    HStack(spacing: 6) {
                        Button("登录态") { Task { await bridge.checkLogin() } }
                        Button("页面状态") { Task { await bridge.readState() } }
                        Button("首页") { Task { await bridge.testHomeFeed() } }
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 12))
                    .disabled(bridge.isBusy)

                    HStack(spacing: 6) {
                        Button("搜索") { Task { await bridge.testSearch() } }
                        Button("详情") { Task { await bridge.testDetail(noteId: noteId, xsecToken: xsecToken) } }
                        Button("评论") { Task { await bridge.testComments(noteId: noteId) } }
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
                        Button("签名函数") { Task { await bridge.checkSigner() } }
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 12))
                    .disabled(bridge.isBusy)
                }
                .padding(8)

                ScrollView {
                    Text(shownResult)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 200)
                .background(Theme.Color.surface)
            }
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
            .onDisappear {
                bridge.detach()
            }
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let bridge: XHSWebBridge

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = XHSWebBridge.desktopUserAgent
        bridge.attach(webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: ()) {
        uiView.navigationDelegate = nil
    }
}
