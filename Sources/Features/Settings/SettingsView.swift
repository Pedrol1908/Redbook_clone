import SwiftUI

/// 设置页：数据源、账号、调试、外观、关于。
/// 「我」页只负责展示账号细节，所有开关都收在这里。
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showLogin = false
    @State private var showWebSource = false
    @State private var isWorking = false
    @State private var toast: String?

    private var account: XHSAccount? { environment.account }
    private var isLoggedIn: Bool { account?.isLoggedIn ?? false }

    var body: some View {
        @Bindable var settings = environment.settings

        List {
            Section("数据源") {
                Toggle("使用官方网页数据源", isOn: $settings.useWebSource)
                    .onChange(of: settings.useWebSource) { _, _ in
                        environment.reloadDataSource()
                    }
                Toggle("使用本地样例数据", isOn: $settings.useFixtures)
                    .onChange(of: settings.useFixtures) { _, _ in
                        environment.reloadDataSource()
                    }
                LabeledContent("中转服务", value: settings.relayBaseURL.host() ?? "-")
                Text("官方网页数据源借用官方页面的登录态与签名取数据；JustOneAPI Token 只放在中转服务里，客户端不持有。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("小红书账号") {
                LabeledContent("登录状态", value: isLoggedIn ? (account?.nickname.isEmpty == false ? (account?.nickname ?? "已登录") : "已登录") : "未登录")

                Button(isLoggedIn ? "切换账号" : "登录小红书") { showLogin = true }

                Button("刷新登录态") {
                    isWorking = true
                    Task {
                        await environment.refreshAccount(reloadPage: true)
                        isWorking = false
                        toast = environment.account?.isLoggedIn == true ? "登录态已刷新" : "仍然未登录"
                    }
                }
                .disabled(isWorking)

                Button("退出登录", role: .destructive) {
                    isWorking = true
                    Task {
                        await environment.logout()
                        isWorking = false
                        toast = "已退出，cookie 与站点数据已清空"
                    }
                }
                .disabled(!isLoggedIn || isWorking)

                if isWorking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("处理中…")
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
                }

                if let toast {
                    Text(toast)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                Text("登录态存在钥匙串里：官方网页的会话 cookie 会被快照，下次打开 App 自动恢复，不用重新登录。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("调试") {
                Button("网页数据源探针") { showWebSource = true }
                    .font(Theme.Typography.meta)
            }

            Section("外观") {
                Toggle("关闭玻璃效果", isOn: $settings.prefersReducedGlass)
                Text("玻璃只用于导航层与浮层；开启后全站退回不透明 Material。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("关于") {
                LabeledContent("版本", value: Self.versionText)
                LabeledContent("接口来源", value: "官方网页（WKWebView 登录态）")
                LabeledContent("设计规范", value: "iOS 26 Liquid Glass")
                Text("只读浏览：首页 / 搜索 / 笔记详情 / 评论。发布、私信、点赞等写操作不在当前版本。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $showWebSource) { WebSourceView() }
    }

    static var versionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "BuildCommit") as? String ?? "-"
        return "\(short) (\(build))"
    }
}
