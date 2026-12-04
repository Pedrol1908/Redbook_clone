import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable {
        case feed, search, compose, inbox, profile
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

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
                    PlaceholderView(title: "发布", systemImage: "plus.circle", note: "只读版本：第三方接口不支持发布，此处为后续预留")
                }

                Tab("消息", systemImage: "bubble.left", value: AppTab.inbox) {
                    PlaceholderView(title: "消息", systemImage: "bubble.left", note: "只读版本：私信需要登录态，暂不接入")
                }

                Tab("我", systemImage: "person", value: AppTab.profile) {
                    ProfileView()
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)

            // 常驻隐藏 WebView：官方网页数据源需要一个一直活着的页面上下文
            WebViewHost(bridge: environment.webBridge)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
        }
        .task {
            await environment.bootstrap()
        }
        .onChange(of: scenePhase) { _, phase in
            // 退到后台时把 cookie 快照进钥匙串：会话 cookie 被换新了也不会丢
            guard phase != .active else { return }
            Task { await environment.webBridge.snapshotCookies() }
        }
    }
}
