import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable {
        case feed, profile
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    @State private var mountWebView = false

    private var isUITest: Bool { ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest") }

    var body: some View {
        @Bindable var env = environment

        TabView(selection: $env.selectedTab) {
            Tab("首页", systemImage: "house", value: AppTab.feed) {
                FeedView()
            }

            Tab("我", systemImage: "person", value: AppTab.profile) {
                ProfileView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay {
            if mountWebView && !isUITest && !environment.safeMode {
                // 必须给正常视口：1×1 会让官方页面的懒加载与无限滚动失效
                WebViewHost(bridge: environment.webBridge)
                    .frame(width: 390, height: 844)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .clipped()
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) {
            if environment.safeMode { safeModeBanner }
        }
        .onAppear { CrashReporter.mark("root appear kernel=\(environment.kernel.kind.rawValue)") }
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
