import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable {
        case feed, search, compose, inbox, profile
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    /// 隐藏 WebView 延后挂载：先让界面画出第一帧，再启动 WebKit
    @State private var mountWebView = false

    /// UI 冒烟测试：不挂隐藏 WebView、不做启动恢复
    private var isUITest: Bool { ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest") }

    var body: some View {
        @Bindable var env = environment

        ZStack {
            // iOS 26 起直接用系统 TabView：胶囊玻璃、位置、滚动收起全部由系统决定。
            TabView(selection: $env.selectedTab) {
                Tab("首页", systemImage: "house", value: AppTab.feed) {
                    FeedView()
                }

                Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search) {
                    SearchView()
                }

                Tab("发布", systemImage: "plus.circle", value: AppTab.compose) {
                    ComposeView()
                }

                Tab("消息", systemImage: "bubble.left", value: AppTab.inbox) {
                    InboxView()
                }

                Tab("我", systemImage: "person", value: AppTab.profile) {
                    ProfileView()
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            // iPad 上把 Dock 变成侧边栏
            .tabViewStyle(.sidebarAdaptable)

            // 常驻隐藏 WebView：官方网页数据源需要一个一直活着的页面上下文
            if mountWebView && !isUITest && !environment.safeMode {
                WebViewHost(bridge: environment.webBridge)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if environment.safeMode {
                safeModeBanner
            }
        }
        .onAppear {
            CrashReporter.mark("root appear")
        }
        .task {
            guard !isUITest else { return }
            // 先让第一帧出来，再启动 WebKit
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !environment.safeMode else { return }
            mountWebView = true
            await environment.bootstrap()
        }
        .onChange(of: environment.safeMode) { _, isSafe in
            if !isSafe {
                mountWebView = true
                Task { await environment.bootstrap() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 退到后台时把 cookie 快照进钥匙串：会话 cookie 被换新了也不会丢
            guard phase != .active, mountWebView else { return }
            Task { await environment.webBridge.snapshotCookies() }
        }
    }

    /// 上次启动在网页内核流程里崩过：先不挂 WebView，给一个手动重试入口
    private var safeModeBanner: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("上次启动在加载网页内核时中断，已跳过")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.primaryText)
            Spacer(minLength: 0)
            Button("重试") {
                Task { await environment.retryWebEngine() }
            }
            .font(Theme.Typography.meta)
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.top, Theme.Spacing.s)
    }
}
