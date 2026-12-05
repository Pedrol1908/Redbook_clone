import SwiftUI

/// 用户主页：头像、昵称、小红书号、简介、关注/粉丝（可点进去）+ 笔记 / 收藏 / 赞过 三个分栏。
struct UserProfileView: View {
    let userId: String

    @Environment(AppEnvironment.self) private var environment
    @State private var account: XHSAccount?
    @State private var notes: [Note] = []
    @State private var isLoading = false
    @State private var isWorking = false
    @State private var toastText: String?
    @State private var tab: Tab = .note
    @State private var columns = 2

    private enum Tab: String, CaseIterable, Hashable {
        case note, collect, liked

        var title: String {
            switch self {
            case .note: return "笔记"
            case .collect: return "收藏"
            case .liked: return "赞过"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                if let account {
                    header(account)
                    stats(account)
                    if !account.desc.isEmpty { descBlock(account) }
                } else if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }

                tabBar
                notesSection
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(Theme.Color.background)
        .reportWidth { columns = AdaptiveColumns.count(for: $0) }
        .navigationTitle(account?.nickname.isEmpty == false ? (account?.nickname ?? "用户") : "用户")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .overlay(alignment: .top) {
            if let toastText {
                Text(toastText)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(.top, Theme.Spacing.m)
            }
        }
        .task { await load(tab: .note) }
        .refreshable { await load(tab: tab) }
    }

    private func header(_ account: XHSAccount) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            if let avatar = account.avatarURL {
                RemoteImage(url: avatar, maxPixel: 240, showsProgress: false)
                    .frame(width: 64, height: 64)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(Theme.Color.surface)
                    .frame(width: 64, height: 64)
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(account.nickname.isEmpty ? "小红书用户" : account.nickname)
                    .font(Theme.Typography.scaled(18, weight: .semibold, relativeTo: .headline))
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
            }

            Spacer(minLength: 0)

            Button {
                Task { await toggleFollow() }
            } label: {
                Text(account.isFollowed ? "已关注" : "关注")
                    .font(Theme.Typography.scaled(13, weight: .semibold, relativeTo: .footnote))
                    .foregroundStyle(account.isFollowed ? Theme.Color.secondaryText : Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(account.isFollowed ? Theme.Color.surface : Theme.Color.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityLabel(account.isFollowed ? "取消关注" : "关注")
        }
    }

    private func stats(_ account: XHSAccount) -> some View {
        HStack(spacing: 0) {
            NavigationLink {
                FollowListView(userId: userId, kind: "follows")
            } label: {
                statCell("关注", account.follows)
            }
            .buttonStyle(.plain)

            Divider().frame(height: 28)

            NavigationLink {
                FollowListView(userId: userId, kind: "fans")
            } label: {
                statCell("粉丝", account.fans)
            }
            .buttonStyle(.plain)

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

    private var tabBar: some View {
        Picker("分栏", selection: $tab) {
            ForEach(Tab.allCases, id: \.self) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: tab) { _, newValue in
            Haptics.selection()
            Task { await load(tab: newValue) }
        }
    }

    private var notesSection: some View {
        Group {
            if notes.isEmpty && !isLoading {
                Text(tab == .note ? "主页没有读到公开笔记" : "这个分栏没有公开内容")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            } else {
                WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                    ForEach(notes) { note in
                        NavigationLink(value: DetailRoute.note(note)) {
                            NoteCard(note: note)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func load(tab: Tab) async {
        isLoading = true
        if let raw = await environment.webBridge.readProfileRaw(userId: userId),
           let parsed = XHSAccount(bridgeJSON: raw) {
            account = parsed
        }
        if tab != .note {
            _ = await environment.webBridge.selectUserTab(tab.rawValue)
        }
        let cards = await environment.webBridge.readProfileNotes(userId: userId)
        notes = WebViewClient.notes(fromCards: cards)
        isLoading = false
    }

    private func toggleFollow() async {
        guard !isWorking else { return }
        isWorking = true
        Haptics.tap()
        do {
            let followed = try await environment.webClient.toggleFollow(userId: userId)
            account?.isFollowed = followed
            toastText = followed ? "已关注" : "已取消关注"
            if followed { Haptics.success() }
        } catch {
            toastText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isWorking = false
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        toastText = nil
    }
}
