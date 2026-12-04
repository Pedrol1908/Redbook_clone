import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable {
        case feed, search, compose, inbox, profile
    }

    @State private var selection: AppTab = .feed
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        // iOS 26 起直接用系统 TabView：胶囊玻璃、位置、滚动收起全部由系统决定。
        TabView(selection: $selection) {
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
    }
}
