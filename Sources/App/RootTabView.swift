import SwiftUI

/// 主壳：底部一排五格玻璃胶囊（首页 / 购物 / 发布 / 消息 / 我）。
/// 不用系统 TabView —— iOS 26 会把系统 TabBar 再画一遍，和自绘 Dock 叠在一起。
struct RootTabView: View {
    enum AppTab: Hashable {
        case feed, shop, compose, inbox, profile, search
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    @State private var mountWebView = false
    @State private var visited: Set<AppTab> = [.feed]

    private var isUITest: Bool { ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest") }

    var body: some View {
        @Bindable var env = environment

        ZStack(alignment: .bottom) {
            ZStack {
                if visited.contains(.feed) {
                    FeedView().opacity(env.selectedTab == .feed ? 1 : 0).allowsHitTesting(env.selectedTab == .feed)
                }
                if visited.contains(.shop) {
                    ShopView().opacity(env.selectedTab == .shop ? 1 : 0).allowsHitTesting(env.selectedTab == .shop)
                }
                if visited.contains(.compose) {
                    ComposeView().opacity(env.selectedTab == .compose ? 1 : 0).allowsHitTesting(env.selectedTab == .compose)
                }
                if visited.contains(.inbox) {
                    InboxView().opacity(env.selectedTab == .inbox ? 1 : 0).allowsHitTesting(env.selectedTab == .inbox)
                }
                if visited.contains(.profile) {
                    ProfileView().opacity(env.selectedTab == .profile ? 1 : 0).allowsHitTesting(env.selectedTab == .profile)
                }
                if visited.contains(.search) {
                    SearchView().opacity(env.selectedTab == .search ? 1 : 0).allowsHitTesting(env.selectedTab == .search)
                }
            }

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
            if environment.safeMode { safeModeBanner }
        }
        .onAppear { CrashReporter.mark("root appear kernel=\(environment.kernel.kind.rawValue)") }
        .onChange(of: environment.selectedTab) { _, tab in
            visited.insert(tab)
            guard tab == .inbox else { return }
            Task { await environment.refreshUnread() }
        }
        .task {
            guard !isUITest else { return }
            guard !environment.safeMode else { return }
            // M0：只有网页兜底内核才挂 WKWebView；native 内核启动到首页全程零 WebView。
            mountWebView = environment.kernel.kind == .web
            await environment.bootstrap()
        }
        .onChange(of: environment.safeMode) { _, isSafe in
            if !isSafe {
                mountWebView = environment.kernel.kind == .web
                Task { await environment.bootstrap() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active, mountWebView else { return }
            Task { await environment.webBridge.snapshotCookies() }
        }
    }

    // MARK: - 底部五格胶囊

    private struct DockItem {
        let tab: AppTab
        let icon: String
        let label: String
    }

    private var dockItems: [DockItem] {
        [
            DockItem(tab: .feed, icon: "house", label: "首页"),
            DockItem(tab: .shop, icon: "bag", label: "购物"),
            DockItem(tab: .compose, icon: "plus.circle", label: "发布"),
            DockItem(tab: .inbox, icon: "bubble.left", label: "消息"),
            DockItem(tab: .profile, icon: "person", label: "我")
        ]
    }

    private var dock: some View {
        @Bindable var env = environment

        return HStack(spacing: 0) {
            ForEach(dockItems, id: \.label) { item in
                Button {
                    env.selectedTab = item.tab
                    Haptics.selection()
                } label: {
                    Image(systemName: env.selectedTab == item.tab ? item.icon + ".fill" : item.icon)
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(env.selectedTab == item.tab ? Theme.Color.primaryText : Theme.Color.secondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
            }
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular, in: Capsule())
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
            Button("重试") { Task { await environment.retryWebEngine() } }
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
