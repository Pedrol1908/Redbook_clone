import SwiftUI

/// 「我」：当前登录账号的细节 + 赞过 / 收藏 / 浏览历史入口。设置入口在右上角。
struct ProfileView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showLogin = false
    @State private var isLoadingNotes = false
    @State private var myNotes: [Note] = []
    @State private var notesError: String?
    @State private var columns = 2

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
                        infoSection(account)
                        shortcutSection
                        notesSection
                    } else {
                        guestBlock
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.top, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.xl)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.Color.background)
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
            }
            .task {
                if environment.account == nil {
                    await environment.refreshAccount(reloadPage: false)
                }
                await loadMyNotes()
            }
            .sheet(isPresented: $showLogin) { LoginView() }
        }
    }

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

    private func infoSection(_ account: XHSAccount) -> some View {
        VStack(spacing: 0) {
            infoRow("用户 ID", account.userId.isEmpty ? "—" : account.userId)
            Divider()
            infoRow("数据源", environment.settings.useWebSource ? "官方网页" : (environment.settings.useFixtures ? "本地样例" : "中转服务"))
            Divider()
            infoRow("登录态", "已登录（cookie 存钥匙串）")
        }
        .padding(.horizontal, Theme.Spacing.m)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Text(title)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Color.primaryText)
            Spacer(minLength: 0)
            Text(value)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 10)
    }

    private var shortcutSection: some View {
        HStack(spacing: Theme.Spacing.s) {
            shortcut("赞过", icon: "heart", kind: .liked)
            shortcut("收藏", icon: "star", kind: .collected)
            shortcut("浏览历史", icon: "clock.arrow.circlepath", kind: .history)
        }
    }

    private func shortcut(_ title: String, icon: String, kind: InteractionLog.Kind) -> some View {
        NavigationLink {
            CollectionListView(kind: kind)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.Color.primaryText)
                Text(title)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.primaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.m)
            .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("我的笔记")
                    .font(Theme.Typography.scaled(15, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Theme.Color.primaryText)
                Spacer()
                if isLoadingNotes {
                    ProgressView().controlSize(.small)
                }
            }

            if let notesError {
                Text(notesError)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            } else if myNotes.isEmpty && !isLoadingNotes {
                Text("主页没有读到公开笔记（可能仅自己可见，或页面结构与首页不同）")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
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
        }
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

            Text("未登录")
                .font(Theme.Typography.title)

            Text("登录后这里显示账号头像、昵称、小红书号、简介、关注与粉丝，以及你主页的笔记。")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
                .multilineTextAlignment(.center)

            Button("登录小红书") { showLogin = true }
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
