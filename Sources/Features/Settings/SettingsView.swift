import SwiftUI

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var loginMode: LoginView.Mode?
    @State private var isWorking = false
    @State private var message: String?
    @State private var selfTest: String?

    private var loginStatus: String {
        if let account = environment.account {
            return account.nickname.isEmpty ? "已登录" : account.nickname
        }
        if environment.browseSessionNeedsLogin { return "需要重新登录" }
        return environment.currentAccountId == nil ? "未登录" : "待官网确认"
    }

    var body: some View {
        @Bindable var settings = environment.settings
        List {
            Section("小红书账号") {
                LabeledContent("登录状态", value: loginStatus)
                if environment.currentAccountId != nil {
                    Button("刷新登录态") {
                        isWorking = true
                        Task {
                            let confirmed = await environment.refreshAccount()
                            message = confirmed ? "已确认当前账号" : "官网暂时无法确认此账号"
                            isWorking = false
                        }
                    }
                    .disabled(isWorking)
                    if environment.browseSessionNeedsLogin {
                        Button("重新登录") { loginMode = .reauthenticate }
                    }
                    Button("退出登录", role: .destructive) { environment.logout() }
                } else {
                    Button("登录小红书") { loginMode = .signIn }
                }
                if isWorking { ProgressView() }
                if let message { Text(message).font(Theme.Typography.meta) }
            }

            if !environment.savedAccounts.isEmpty {
                Section {
                    ForEach(environment.savedAccounts) { item in
                        Button {
                            environment.switchAccount(to: item.id)
                        } label: {
                            HStack(spacing: 12) {
                                RemoteImage(url: item.avatarURL, maxPixel: 96, showsProgress: false)
                                    .frame(width: 32, height: 32)
                                    .clipShape(Circle())
                                Text(item.nickname.isEmpty ? "小红书用户" : item.nickname)
                                    .foregroundStyle(Theme.Color.primaryText)
                                Spacer()
                                if item.id == environment.currentAccountId {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .swipeActions {
                            Button("移除", role: .destructive) { environment.removeAccount(item.id) }
                        }
                    }
                    Button("添加账号") { loginMode = .signIn }
                } header: {
                    Text("切换账号")
                } footer: {
                    Text("每个账号使用独立的官网会话。退出或移除账号会清除本机对应的网页数据。")
                }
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
                Button("自检") {
                    selfTest = XhsSigner.selfTest()
                }
                if let selfTest {
                    Text("纯 Swift 签名自检\n\(selfTest)\n本地固定向量仅用于回归检查。登录和推荐由官网处理。")
                        .font(Theme.Typography.meta)
                        .textSelection(.enabled)
                }
                LabeledContent("设计规范", value: "iOS 26 Liquid Glass")
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $loginMode) { LoginView(mode: $0) }
    }

    static var versionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "BuildCommit") as? String ?? "-"
        return "\(short) (\(build))"
    }
}
