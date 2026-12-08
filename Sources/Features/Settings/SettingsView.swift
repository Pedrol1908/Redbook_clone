import SwiftUI

/// 设置页：只放用户真正会用到的东西——账号、多账号、外观、关于。
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showLogin = false
    @State private var isWorking = false
    @State private var toast: String?
    @State private var signerReport: String?
    @State private var isSigning = false
    @State private var diagReport: String?
    @State private var isDiagnosing = false

    private var account: XHSAccount? { environment.account }
    private var isLoggedIn: Bool { account?.isLoggedIn ?? false }

    var body: some View {
        @Bindable var settings = environment.settings

        List {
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
                        toast = "已退出"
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

                Text("登录态存在钥匙串里：官方会话 cookie 会被快照，下次打开 App 自动恢复，不用重新登录。")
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

                Text("添加账号会先把当前账号的 cookie 存进钥匙串，再把网页退回未登录态。左滑可以移除。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("签名引擎（JavaScriptCore）") {
                Button {
                    isSigning = true
                    signerReport = "运行中…"
                    let cookieHeader: String = {
                        if let id = environment.currentAccountId ?? AccountVault.current() {
                            return AccountVault.cookies(for: id)
                                .map { "\($0.name)=\($0.value)" }
                                .joined(separator: "; ")
                        }
                        return ""
                    }()
                    Task.detached {
                        let report = JSCSigner.shared.selfTest(cookieHeader: cookieHeader)
                        await MainActor.run {
                            signerReport = report
                            isSigning = false
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isSigning { ProgressView().controlSize(.small) }
                        Text("跑一次签名自检")
                    }
                }
                .disabled(isSigning)

                if let signerReport {
                    Text(signerReport)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.Color.secondaryText)
                        .textSelection(.enabled)
                }

                Button("重置设备身份（换一个 a1）") {
                    DeviceFingerprint.resetIdentity()
                    toast = "已重置，下次请求用新设备身份"
                }

                Text("官方 fe-login 包的 635 个模块跑在 App 内的 JavaScriptCore 里，签名由官方代码自己算，不加载任何网页。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("原生接口自检") {
                Button {
                    isDiagnosing = true
                    diagReport = "运行中…"
                    let id = environment.currentAccountId ?? AccountVault.current()
                    Task {
                        let text = await NativeDiagnostics.report(accountId: id)
                        await MainActor.run {
                            diagReport = text
                            isDiagnosing = false
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isDiagnosing { ProgressView().controlSize(.small) }
                        Text("跑一次接口自检")
                    }
                }
                .disabled(isDiagnosing)

                if let diagReport {
                    Text(diagReport)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.Color.secondaryText)
                        .textSelection(.enabled)
                }

                Text("一次打印设备 a1、签名引擎里的 a1、会话 cookie，以及 config / homefeed / search / user-me 的真实返回。长按可复制。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("外观") {
                Toggle("关闭玻璃效果", isOn: $settings.prefersReducedGlass)
                Text("玻璃只用于导航层与浮层；开启后全站退回不透明 Material。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }

            Section("关于") {
                LabeledContent("版本", value: Self.versionText)
                LabeledContent("接口来源", value: environment.kernel.displayName)
                LabeledContent("设计规范", value: "iOS 26 Liquid Glass")
                Text("只做三件事：浏览笔记、看详情评论、手机号登录。发布、私信、直播、购物都不在范围内。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLogin) { LoginView() }
    }

    static var versionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "BuildCommit") as? String ?? "-"
        return "\(short) (\(build))"
    }
}
