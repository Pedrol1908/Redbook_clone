import SwiftUI
import WebKit

struct LoginView: View {
    enum Mode: Hashable, Identifiable {
        case signIn, reauthenticate, explore
        var id: Self { self }
    }

    let mode: Mode
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var bridge: XHSWebBridge?
    @State private var mobile = false
    @State private var revision = 0
    @State private var waiting = true
    @State private var message: String?
    @State private var temporary = false

    init(mode: Mode = .signIn) {
        self.mode = mode
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                    Text(bridge?.host ?? "www.xiaohongshu.com")
                    Spacer()
                    if waiting { ProgressView().controlSize(.small) }
                    Button(mobile ? "桌面版" : "手机版") {
                        mobile.toggle()
                        reload()
                    }
                }
                .font(Theme.Typography.meta)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                if let message {
                    HStack {
                        Text(message)
                        Spacer()
                        Button("重试") { reload() }
                    }
                    .font(Theme.Typography.meta)
                    .padding(.horizontal)
                    .padding(.bottom, 10)
                } else if mode != .explore {
                    Text("请在官网完成登录。若确认后仍停留在这里，点右上角刷新。")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.bottom, 10)
                }
                Divider()
                if let bridge {
                    WebViewHost(bridge: bridge, mobile: mobile, initialURL: XHSWebBridge.defaultExploreURL)
                        .accessibilityIdentifier("official-login-page")
                        .id(revision)
                        .task(id: revision) { await watchLogin(bridge) }
                } else {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            }
            .navigationTitle(mode == .explore ? "小红书官网首页" : "小红书官方登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("重新加载", systemImage: "arrow.clockwise") { reload() }
                }
            }
        }
        .presentationDetents([.large])
        .task {
            guard bridge == nil else { return }
            // 重新登录也先隔离，避免取消或切换账号时覆盖原会话。
            let reuse = mode == .explore
            let store = reuse ? environment.feedBridge.dataStore : WKWebsiteDataStore(forIdentifier: UUID())
            temporary = !reuse
            let browser = XHSWebBridge(dataStore: store)
            browser.userFacingActive = true
            bridge = browser
        }
        .onDisappear {
            if temporary, let bridge { AppEnvironment.discardStore(bridge.dataStore) }
        }
    }

    private func reload() {
        message = nil
        waiting = true
        revision += 1
    }

    @MainActor
    private func watchLogin(_ browser: XHSWebBridge) async {
        guard await browser.waitUntilMounted() else { return }
        let ready = await browser.waitUntilReady(timeout: 25)
        guard !Task.isCancelled else { return }
        waiting = false
        if !ready { message = "官网加载较慢，可重试或切换页面版本。" }

        var attempts = 0
        while !Task.isCancelled {
            if browser.loadFailed {
                message = browser.kernelText
                return
            }
            if browser.isLoaded {
                message = nil
                if mode == .explore { return }
                if let viewer = await browser.accountOnPage() {
                    guard !Task.isCancelled else { return }
                    if environment.completeWebsiteLogin(viewer, store: browser.dataStore) {
                        temporary = false
                        Haptics.success()
                        dismiss()
                    } else {
                        message = "无法保存当前登录状态。"
                    }
                    return
                }
                if attempts < 5 {
                    attempts += 1
                    if await browser.openLoginModal() { attempts = 5 }
                }
            }
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
        }
    }
}
