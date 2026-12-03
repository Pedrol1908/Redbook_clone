import SwiftUI

struct RootTabView: View {
    enum Tab: Hashable {
        case feed, search, compose, inbox, profile
    }

    @State private var selection: Tab = .feed
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        TabView(selection: $selection) {
            FeedView()
                .tabItem { Label("首页", systemImage: "house") }
                .tag(Tab.feed)

            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(Tab.search)

            PlaceholderView(title: "发布", systemImage: "plus.circle", note: "只读版本：第三方接口不支持发布，此处为后续预留")
                .tabItem { Label("发布", systemImage: "plus.circle") }
                .tag(Tab.compose)

            PlaceholderView(title: "消息", systemImage: "bubble.left", note: "只读版本：私信需要登录态，暂不接入")
                .tabItem { Label("消息", systemImage: "bubble.left") }
                .tag(Tab.inbox)

            ProfileView()
                .tabItem { Label("我", systemImage: "person") }
                .tag(Tab.profile)
        }
    }
}
