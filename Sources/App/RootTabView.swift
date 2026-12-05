import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable {
        case feed, search, compose, inbox, profile
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    @State private var mountWebView = false

    private var isUITest: Bool { ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest") }

    var body: some View {
        @Bindable var env = environment

        ZStack {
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
                .badge(environment.unreadCount)

                Tab("我", systemImage: "person", value: AppTab.profile) {
                    ProfileView()
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .tabViewStyle(.sidebarAdaptable)

            if mountWebView && !isUITest && !environment.safeMode {
                // 必须给正常视口：1×1 的 WebView 会让官方页面的懒加载 / 无限滚动失效，
                // 表现就是「加载不出帖子」「刷新不出新帖」「评论读不到」。
                WebViewHost(bridge: environment.webBridge)
                    .frame(width: 390, height: 844)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .clipped()
                    .accessibilityHidden(true)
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
            guard phase != .active, mountWebView else { return }
            Task { await environment.webBridge.snapshotCookies() }
        }
        .onChange(of: environment.selectedTab) { _, tab in
            guard tab == .inbox else { return }
            Task { await environment.refreshUnread() }
        }
    }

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
