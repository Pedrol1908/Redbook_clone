import SwiftUI

/// 主壳：首页 / 发布 / 消息 / 我 四格胶囊 + 独立圆形搜索。
/// 悬浮 Dock 走 Liquid Glass，内容区保持不透明。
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

        ZStack(alignment: .bottom) {
            TabView(selection: $env.selectedTab) {
                Tab("首页", systemImage: "house", value: AppTab.feed) {
                    FeedView().toolbar(.hidden, for: .tabBar)
                }
                Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search) {
                    SearchView().toolbar(.hidden, for: .tabBar)
                }
                Tab("发布", systemImage: "plus.circle", value: AppTab.compose) {
                    ComposeView().toolbar(.hidden, for: .tabBar)
                }
                Tab("消息", systemImage: "bubble.left", value: AppTab.inbox) {
                    InboxView().toolbar(.hidden, for: .tabBar)
                }
                Tab("我", systemImage: "person", value: AppTab.profile) {
                    ProfileView().toolbar(.hidden, for: .tabBar)
                }
            }
            .toolbar(.hidden, for: .tabBar)

            if mountWebView && !isUITest && !environment.safeMode {
                // 必须给正常视口：1×1 会让官方页面的懒加载与无限滚动失效
                WebViewHost(bridge: environment.webBridge)
                    .frame(width: 390, height: 844)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .clipped()
                    .accessibilityHidden(true)
            }

            dock
        }
        .overlay(alignment: .top) {
            if environment.safeMode {
                safeModeBanner
            }
        }
        .onAppear { CrashReporter.mark("root appear") }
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

    // MARK: - 悬浮 Dock：胶囊（首页 / 发布 / 消息 / 我）+ 右侧独立圆形搜索

    private struct DockItem {
        let tab: AppTab
        let icon: String
        let label: String
    }

    private var dockItems: [DockItem] {
        [
            DockItem(tab: .feed, icon: "house", label: "首页"),
            DockItem(tab: .compose, icon: "plus.circle", label: "发布"),
            DockItem(tab: .inbox, icon: "bubble.left", label: "消息"),
            DockItem(tab: .profile, icon: "person", label: "我")
        ]
    }

    private var dock: some View {
        @Bindable var env = environment

        return HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(dockItems, id: \.label) { item in
                    Button {
                        env.selectedTab = item.tab
                        Haptics.selection()
                    } label: {
                        Image(systemName: env.selectedTab == item.tab ? item.icon + ".fill" : item.icon)
                            .font(.system(size: 19, weight: .regular))
                            .foregroundStyle(env.selectedTab == item.tab ? Theme.Color.primaryText : Theme.Color.secondaryText)
                            .frame(width: 56, height: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.label)
                }
            }
            .padding(.horizontal, 4)
            .glassEffect(.regular, in: Capsule())

            Spacer(minLength: 0)

            Button {
                env.selectedTab = .search
                Haptics.selection()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(env.selectedTab == .search ? Theme.Color.primaryText : Theme.Color.secondaryText)
                    .frame(width: 52, height: 52)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular, in: Circle())
            .accessibilityLabel("搜索")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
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
