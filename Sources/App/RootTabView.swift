import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable {
        case feed, profile
    }

    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        @Bindable var env = environment
        ZStack {
            if environment.kernel.kind == .web && !environment.safeMode {
                // 保持正常视口，让页面自身完成图片和推荐列表的按需加载。
                ZStack {
                    WebViewHost(bridge: environment.feedBridge)
                    WebViewHost(bridge: environment.webBridge)
                }
                .id(environment.dataSourceVersion)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            TabView(selection: $env.selectedTab) {
                Tab("首页", systemImage: "house", value: AppTab.feed) {
                    FeedView().id(environment.dataSourceVersion)
                }
                Tab("我", systemImage: "person", value: AppTab.profile) {
                    ProfileView().id(environment.dataSourceVersion)
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        }
        .overlay(alignment: .top) {
            if environment.safeMode { safeModeBanner }
        }
        .task {
            if environment.kernel.kind == .web { await environment.bootstrap() }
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
