import SwiftUI
import WebKit

/// 小红书网页数据源（M6 验证版）：
/// 上面的 WKWebView 用来登录小红书账号，下面的按钮验证能不能借页面的签名取到数据。
struct WebSourceView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var noteId = ""
    @State private var xsecToken = ""

    private var bridge: XHSWebBridge { environment.webBridge }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WebViewHost(webView: bridge.webView)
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
                        Button("首页") { Task { await bridge.testHomeFeed() } }
                        Button("搜索") { Task { await bridge.testSearch() } }
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 12))
                    .disabled(bridge.isBusy)

                    HStack(spacing: 6) {
                        Button("详情") { Task { await bridge.testDetail(noteId: noteId, xsecToken: xsecToken) } }
                        Button("评论") { Task { await bridge.testComments(noteId: noteId) } }
                        Button("已捕获") { Task { await bridge.dumpCaptured() } }
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 12))
                    .disabled(bridge.isBusy)
                }
                .padding(8)

                ScrollView {
                    Text(bridge.lastResult.isEmpty ? "先在上面登录小红书账号，再点按钮测试。" : bridge.lastResult)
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
            .task {
                if !bridge.isLoaded { bridge.load() }
            }
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
