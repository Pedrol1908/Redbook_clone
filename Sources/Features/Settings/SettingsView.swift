import SwiftUI

/// 设置页：数据源、账号（多账号）、调试、外观、关于。
/// 「我」页只负责展示账号细节，所有开关都收在这里。
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showLogin = false
    @State private var showWebSource = false
    @State private var showDiagnostics = false
    @State private var isWorking = false
    @State private var toast: String?
    @State private var signerProbe = ""
    @State private var isProbing = false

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
                        toast = "已退出，当前账号的快照已删除"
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

            Section("多账号") {
                if environment.savedAccounts.isEmpty {
                    Text("还没有保存任何账号")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                } else {
                    ForEach(environment.savedAccounts) { item in
                        Button {
                            Task { await environment.switchAccount(to: item.id) }
                        } label: {
                            HStack(spacing: Theme.Spacing.s) {
                                RemoteImage(url: item.avatarURL, maxPixel: 96, showsProgress: false)
                                    .frame(width: 32, height: 32)
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.nickname.isEmpty ? "小红书用户" : item.nickname)
                                        .font(Theme.Typography.body)
                                        .foregroundStyle(Theme.Color.primaryText)
                                    if !item.redId.isEmpty {
                                        Text(item.redId)
                                            .font(Theme.Typography.meta)
                                            .foregroundStyle(Theme.Color.secondaryText)
                                    }
                                }

                                Spacer()

                                if item.id == environment.currentAccountId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Theme.Color.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("移除", role: .destructive) {
                                Task { await environment.removeAccount(item.id) }
                            }
                        }
                    }
                }

                Button("添加账号") {
                    Task {
                        await environment.beginAddAccount()
                        showLogin = true
                    }
                }

                Text("添加账号会先把当前账号的 cookie 存进钥匙串，再把网页退回未登录态；登录另一个号之后两个账号都能在列表里切。左滑可以移除。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("原生 API（实验）") {
                Toggle("使用原生接口", isOn: $settings.useNativeAPI)
                    .onChange(of: settings.useNativeAPI) { _, _ in
                        environment.reloadDataSource()
                    }

                TextField("签名模板 JSON", text: Binding(
                    get: { settings.signatureTemplateJSON ?? "" },
                    set: { settings.signatureTemplateJSON = $0.isEmpty ? nil : $0 }
                ), axis: .vertical)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(2...6)

                TextField("伴生进程地址（可选）", text: Binding(
                    get: { settings.signatureSidecarURL?.absoluteString ?? "" },
                    set: { settings.signatureSidecarURL = $0.isEmpty ? nil : URL(string: $0) }
                ))
                .font(.system(size: 11, design: .monospaced))

                Button {
                    isProbing = true
                    signerProbe = "检测中…"
                    Task {
                        let raw = await environment.webBridge.probeWebSigner()
                        signerProbe = raw
                        isProbing = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isProbing { ProgressView().controlSize(.small) }
                        Text("测试网页签名（免越狱）")
                    }
                }
                .disabled(isProbing)

                if !signerProbe.isEmpty {
                    Text(signerProbe)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.Color.secondaryText)
                        .lineLimit(6)
                        .textSelection(.enabled)
                }

                Text("默认走「网页签名」：签名函数就在官方页面里，运行时找出来直接调用，不需要越狱，也不需要抓包。上面两个输入框只在网页签名不可用时才需要填。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("调试") {
                Button("网页数据源探针") { showWebSource = true }
                    .font(Theme.Typography.meta)
                Button("WebView 资源占用") { showDiagnostics = true }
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
                Text("只读浏览 + 互动：首页 / 搜索 / 笔记详情 / 评论 / 点赞收藏关注。发布要走官方创作服务平台，私信不在当前版本。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $showWebSource) { WebSourceView() }
        .sheet(isPresented: $showDiagnostics) { WebViewDiagnosticsView() }
    }

    static var versionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "BuildCommit") as? String ?? "-"
        return "\(short) (\(build))"
    }
}
