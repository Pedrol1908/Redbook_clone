import SwiftUI

/// 关注 / 粉丝列表
struct FollowListView: View {
    let userId: String
    /// "follows" 或 "fans"
    let kind: String

    @Environment(AppEnvironment.self) private var environment
    @State private var users: [UserCard] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                if isLoading && users.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if users.isEmpty {
                    Text(errorText ?? "没有内容")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else {
                    ForEach(users) { user in
                        NavigationLink(value: DetailRoute.user(user.id)) {
                            HStack(spacing: Theme.Spacing.m) {
                                RemoteImage(url: user.avatarURL, maxPixel: 120, showsProgress: false)
                                    .frame(width: 44, height: 44)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(user.nickname)
                                        .font(Theme.Typography.scaled(15, weight: .medium, relativeTo: .subheadline))
                                        .foregroundStyle(Theme.Color.primaryText)
                                    if !user.desc.isEmpty {
                                        Text(user.desc)
                                            .font(Theme.Typography.meta)
                                            .foregroundStyle(Theme.Color.secondaryText)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(Theme.Color.background)
        .navigationTitle(kind == "fans" ? "粉丝" : "关注")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        let raw = await environment.webBridge.readFollowList(userId: userId, kind: kind)
        if let data = raw.data(using: .utf8),
           let json = try? JSONDecoder().decode(JSONValue.self, from: data),
           let items = json.arrayValue {
            users = items.compactMap(UserCard.init(json:))
        }
        if users.isEmpty {
            errorText = "没读到列表（官方弹窗结构可能变了）"
        }
        isLoading = false
    }
}
