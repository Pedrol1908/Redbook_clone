import SwiftUI

/// 用户主页：头像、昵称、小红书号、简介、关注/粉丝 + 他的公开笔记。
struct UserProfileView: View {
    let userId: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var account: XHSAccount?
    @State private var notes: [Note] = []
    @State private var isLoading = false
    @State private var isWorking = false
    @State private var toastText: String?

    @State private var columns = 2
    private var titleText: String {
        if let nickname = account?.nickname, !nickname.isEmpty { return nickname }
        return "用户"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                if let account {
                    header(account)
                    stats(account)
                    if !account.desc.isEmpty {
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
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }

                notesSection
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(Theme.Color.background)
        .reportWidth { columns = AdaptiveColumns.count(for: $0) }
        .navigationTitle(titleText)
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
        .task { await load() }
        .refreshable { await load() }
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
                    .font(.system(size: 18, weight: .semibold))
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
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(account.isFollowed ? Theme.Color.secondaryText : Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(account.isFollowed ? Theme.Color.surface : Theme.Color.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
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
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.Color.primaryText)
            Text(title)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("笔记")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Color.primaryText)
                Spacer()
                if isLoading { ProgressView().controlSize(.small) }
            }

            if notes.isEmpty && !isLoading {
                Text("主页没有读到公开笔记")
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

    private func load() async {
        isLoading = true
        if let raw = await environment.webBridge.readProfileRaw(userId: userId),
           let parsed = XHSAccount(bridgeJSON: raw) {
            account = parsed
        }
        let cards = await environment.webBridge.readProfileNotes(userId: userId)
        notes = WebViewClient.notes(fromCards: cards)
        isLoading = false
    }

    private func toggleFollow() async {
        guard !isWorking else { return }
        isWorking = true
        do {
            let followed = try await environment.webClient.toggleFollow(userId: userId)
            account?.isFollowed = followed
            toastText = followed ? "已关注" : "已取消关注"
        } catch {
            toastText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isWorking = false
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        toastText = nil
    }
}
