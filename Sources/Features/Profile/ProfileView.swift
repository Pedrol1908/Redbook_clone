import SwiftUI

/// 「我」：账号细节 + 四 Tab（笔记 / 评论 / 收藏 / 赞过）+ 三张功能卡。
struct ProfileView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showLogin = false
    @State private var isLoadingNotes = false
    @State private var myNotes: [Note] = []
    @State private var notesError: String?
    @State private var columns = 2
    @State private var tab: ProfileTab = .note
    @State private var localEntries: [InteractionEntry] = []

    private enum ProfileTab: String, CaseIterable, Hashable {
        case note, comment, collect, liked

        var title: String {
            switch self {
            case .note: return "笔记"
            case .comment: return "评论"
            case .collect: return "收藏"
            case .liked: return "赞过"
            }
        }
    }

    private var account: XHSAccount? { environment.account }
    private var isLoggedIn: Bool { account?.isLoggedIn ?? false }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    if isLoggedIn, let account {
                        header(account)
                        stats(account)
                        if !account.desc.isEmpty { descBlock(account) }
                        shortcutCards
                        tabBar
                        tabContent
                    } else {
                        guestBlock
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.top, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.l)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background { AppBackdrop() }
            .reportWidth { columns = AdaptiveColumns.count(for: $0) }
            .navigationTitle("我")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置")
                }
            }
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .note(let note):
                    NoteDetailView(note: note).id(note.id)
                case .tag(let tag):
                    TopicView(keyword: tag)
                case .user(let userId):
                    UserProfileView(userId: userId)
                }
            }
            .refreshable {
                await environment.refreshAccount(reloadPage: true)
                await loadMyNotes()
                reloadLocal()
            }
            .task(id: account?.userId) {
                await loadMyNotes()
                reloadLocal()
            }
            .onChange(of: tab) { _, newValue in
                Haptics.selection()
                reloadLocal()
                if newValue == .note && myNotes.isEmpty {
                    Task { await loadMyNotes() }
                }
            }
            .sheet(isPresented: $showLogin) {
                LoginView(mode: environment.currentAccountId == nil ? .signIn : .reauthenticate)
            }
        }
    }

    private func reloadLocal() {
        switch tab {
        case .collect:
            localEntries = environment.interactions.list(.collected)
        case .liked:
            localEntries = environment.interactions.list(.liked)
        default:
            localEntries = []
        }
    }

    // MARK: - 头部

    private func header(_ account: XHSAccount) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            if let avatar = account.avatarURL {
                RemoteImage(url: avatar, maxPixel: 240, showsProgress: false)
                    .frame(width: 72, height: 72)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(Theme.Color.surface)
                    .frame(width: 72, height: 72)
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(account.nickname.isEmpty ? "小红书用户" : account.nickname)
                    .font(Theme.Typography.scaled(20, weight: .semibold, relativeTo: .title3))
                    .foregroundStyle(Theme.Color.primaryText)

                if !account.redId.isEmpty {
                    Text("小红书号：\(account.redId)")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }
                if !account.ipLocation.isEmpty {
                    Text("IP属地：\(account.ipLocation)")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }
                if !account.location.isEmpty {
                    Text("所在地：\(account.location)")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func stats(_ account: XHSAccount) -> some View {
        HStack(spacing: 0) {
            statCell("关注", account.follows)
            Divider().frame(height: 28)
            statCell("粉丝", account.fans)
            Divider().frame(height: 28)
            statCell("获赞与收藏", account.interaction)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.m)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private func statCell(_ title: String, _ value: Int) -> some View {
        VStack(spacing: 4) {
            Text(value > 0 ? NoteCard.likeText(value) : "—")
                .font(Theme.Typography.scaled(17, weight: .semibold, relativeTo: .headline))
                .foregroundStyle(Theme.Color.primaryText)
            Text(title)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private func descBlock(_ account: XHSAccount) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("简介")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
            Text(account.desc)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Color.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.m)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    // MARK: - 三张功能卡

    private var shortcutCards: some View {
        HStack(spacing: Theme.Spacing.s) {
            shortcutCard("浏览记录", subtitle: "看过的笔记", icon: "clock.arrow.circlepath", kind: .history)
            shortcutCard("我的收藏", subtitle: "收藏的笔记", icon: "star", kind: .collected)
            shortcutCard("赞过", subtitle: "点过爱心", icon: "heart", kind: .liked)
        }
    }

    private func shortcutCard(_ title: String, subtitle: String, icon: String, kind: InteractionLog.Kind) -> some View {
        NavigationLink {
            CollectionListView(kind: kind)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.Color.primaryText)
                Text(title)
                    .font(Theme.Typography.scaled(13, weight: .medium, relativeTo: .footnote))
                    .foregroundStyle(Theme.Color.primaryText)
                Text(subtitle)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.m)
            .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - 四 Tab

    private var tabBar: some View {
        HStack(spacing: 24) {
            ForEach(ProfileTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    VStack(spacing: 4) {
                        Text(item.title)
                            .font(Theme.Typography.scaled(15, weight: tab == item ? .semibold : .regular, relativeTo: .subheadline))
                            .foregroundStyle(tab == item ? Theme.Color.primaryText : Theme.Color.secondaryText)
                        Capsule()
                            .fill(tab == item ? Theme.Color.accent : Color.clear)
                            .frame(width: 16, height: 2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
            }
            Spacer()
        }
        .padding(.top, Theme.Spacing.s)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .note:
            if isLoadingNotes {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
            } else if myNotes.isEmpty {
                emptyState("发布你的第一篇笔记", subtitle: "主页没有读到公开笔记")
            } else {
                WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                    ForEach(myNotes) { note in
                        NavigationLink(value: DetailRoute.note(note)) {
                            NoteCard(note: note)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        case .comment:
            emptyState("还没有评论", subtitle: "官方网页版不提供个人评论列表")
        case .collect, .liked:
            if localEntries.isEmpty {
                emptyState(tab == .collect ? "还没有收藏" : "还没有赞过",
                           subtitle: "在详情页点一下" + (tab == .collect ? "星星" : "爱心") + "就会记在这里")
            } else {
                WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                    ForEach(localEntries) { entry in
                        NavigationLink(value: DetailRoute.note(entry.asNote)) {
                            NoteCard(note: entry.asNote)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func emptyState(_ title: String, subtitle: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(Theme.Typography.scaled(15, weight: .medium, relativeTo: .subheadline))
                .foregroundStyle(Theme.Color.primaryText)
            Text(subtitle)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func loadMyNotes() async {
        guard let account, account.isLoggedIn, !account.userId.isEmpty else {
            myNotes = []
            notesError = nil
            return
        }
        isLoadingNotes = true
        notesError = nil
        let raw = await environment.webBridge.readProfileNotes(userId: account.userId)
        guard !Task.isCancelled, account.userId == environment.currentAccountId else { return }
        myNotes = WebViewClient.notes(fromCards: raw)
        isLoadingNotes = false
    }

    private var guestBlock: some View {
        VStack(spacing: Theme.Spacing.m) {
            Circle()
                .fill(Theme.Color.surface)
                .frame(width: 72, height: 72)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.Color.secondaryText)
                }

            Text(environment.currentAccountId == nil ? "未登录" : "官网尚未确认账号")
                .font(Theme.Typography.title)

            Text("使用小红书官网登录后，这里会显示你的资料和笔记，首页会加载该账号的推荐。")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
                .multilineTextAlignment(.center)

            Button(environment.currentAccountId == nil ? "登录小红书" : "重新登录") { showLogin = true }
                .buttonStyle(.borderedProminent)

            NavigationLink {
                SettingsView()
            } label: {
                Text("打开设置")
                    .font(Theme.Typography.meta)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}
