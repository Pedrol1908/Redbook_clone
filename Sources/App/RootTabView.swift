import SwiftUI

struct RootTabView: View {
    enum Tab: Hashable {
        case feed, search, compose, inbox, profile
    }

    @State private var selection: Tab = .feed
    @Environment(AppEnvironment.self) private var environment

    private var dockItems: [FloatingDock<Tab>.Item] {
        [
            .init(tab: .feed, title: "首页", systemImage: "house"),
            .init(tab: .search, title: "搜索", systemImage: "magnifyingglass"),
            .init(tab: .compose, title: "发布", systemImage: "plus.circle"),
            .init(tab: .inbox, title: "消息", systemImage: "bubble.left"),
            .init(tab: .profile, title: "我", systemImage: "person")
        ]
    }

    var body: some View {
        TabView(selection: $selection) {
            FeedView()
                .toolbar(.hidden, for: .tabBar)
                .tag(Tab.feed)

            SearchView()
                .toolbar(.hidden, for: .tabBar)
                .tag(Tab.search)

            PlaceholderView(title: "发布", systemImage: "plus.circle", note: "只读版本：第三方接口不支持发布，此处为后续预留")
                .toolbar(.hidden, for: .tabBar)
                .tag(Tab.compose)

            PlaceholderView(title: "消息", systemImage: "bubble.left", note: "只读版本：私信需要登录态，暂不接入")
                .toolbar(.hidden, for: .tabBar)
                .tag(Tab.inbox)

            ProfileView()
                .toolbar(.hidden, for: .tabBar)
                .tag(Tab.profile)
        }
        .toolbar(.hidden, for: .tabBar)
        // 系统 TabBar 隐藏后由悬浮 Dock 接管导航；内容会从 Dock 背后穿过，玻璃才有东西可透。
        .overlay(alignment: .bottom) {
            FloatingDock(selection: $selection, items: dockItems)
                .frame(maxWidth: 520)
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.bottom, Theme.Dock.bottomOffset)
                .offset(y: environment.dock.isHidden ? Theme.Dock.height + 48 : 0)
                .opacity(environment.dock.isHidden ? 0 : 1)
                .animation(.snappy(duration: 0.28), value: environment.dock.isHidden)
                .allowsHitTesting(!environment.dock.isHidden)
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .onChange(of: selection) { _, _ in
            environment.dock.show()
        }
    }
}
