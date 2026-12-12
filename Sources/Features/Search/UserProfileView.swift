import SwiftUI

struct UserProfileView: View {
    let userId: String

    var body: some View {
        ProfilePage(userID: userId)
            .id(userId)
            .navigationTitle("个人主页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
    }
}

struct ProfilePage: View {
    let userID: String
    @Environment(AppEnvironment.self) private var environment
    @State private var timeline = ProfileTimeline()
    @State private var columns = 2
    @State private var working = false
    @State private var feedback: String?
    @State private var showLogin = false
    @Namespace private var underline

    private var own: Bool { environment.account?.userId == userID }
    private var account: XHSAccount? {
        if own, let viewer = environment.account {
            return timeline.details.map { viewer.merging($0) } ?? viewer
        }
        return timeline.details
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                if let account { header(account) }
                Section {
                    if timeline.isLoading {
                        ProgressView("正在加载\(timeline.section.rawValue)…")
                            .padding(.top, 44)
                    } else {
                        if let message = timeline.message {
                            VStack(spacing: 8) {
                                Text(timeline.showingLocal ? message + "，以下仅为本机记录" : message)
                                Button("重新加载") { Task { await reload() } }
                            }
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                            .padding()
                        }
                        WaterfallLayout(columns: columns, spacing: 6) {
                            ForEach(timeline.notes) { note in
                                NavigationLink(value: DetailRoute.note(note)) {
                                    NoteCard(note: note, loadsImagesWhenVisible: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(6)
                    }
                } header: { tabs }
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Color.background)
        .reportWidth { columns = AdaptiveColumns.count(for: $0) }
        .task(id: timeline.section) { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $showLogin) { LoginView() }
    }

    private var tabs: some View {
        HStack(spacing: 36) {
            ForEach(ProfileSection.allCases, id: \.self) { item in
                let selected = timeline.section == item
                Button {
                    Haptics.selection()
                    withAnimation(.snappy) { timeline.section = item }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.Color.primaryText : Theme.Color.secondaryText)
                        .frame(minWidth: 44, minHeight: 46)
                        .overlay(alignment: .bottom) {
                            if selected {
                                Capsule().fill(Theme.Color.accent)
                                    .frame(width: 26, height: 3)
                                    .matchedGeometryEffect(id: "profile-tab", in: underline)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.Color.surface)
    }

    private func header(_ person: XHSAccount) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Group {
                    if let avatar = person.avatarURL {
                        RemoteImage(url: avatar, maxPixel: 260)
                    } else {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 58))
                    }
                }
                .frame(width: 76, height: 76)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.75), lineWidth: 2))
                VStack(alignment: .leading, spacing: 5) {
                    Text(person.nickname.isEmpty ? "小红书用户" : person.nickname)
                        .font(.title3.bold()).lineLimit(1)
                    if !person.redId.isEmpty { Text("小红书号 \(person.redId)").font(.caption) }
                    if !person.ipLocation.isEmpty { Text("IP 属地 \(person.ipLocation)").font(.caption) }
                }
                Spacer(minLength: 0)
            }
            if !person.desc.isEmpty {
                Text(person.desc).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 18) {
                NavigationLink { FollowListView(userId: userID, kind: "follows") } label: {
                    stat("关注", person.follows)
                }
                NavigationLink { FollowListView(userId: userID, kind: "fans") } label: {
                    stat("粉丝", person.fans)
                }
                stat("获赞与收藏", person.interaction)
                Spacer(minLength: 0)
                if !own {
                    Button(person.isFollowed ? "已关注" : "关注") {
                        guard environment.account != nil else { showLogin = true; return }
                        Task { await toggleFollow() }
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .background(person.isFollowed ? Color.white.opacity(0.18) : Theme.Color.accent, in: Capsule())
                    .disabled(working)
                }
            }
            .buttonStyle(.plain)
            if let feedback { Text(feedback).font(.caption) }
        }
        .foregroundStyle(.white)
        .padding(20)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Color(red: 0.2, green: 0.23, blue: 0.3)
                if let avatar = person.avatarURL {
                    RemoteImage(url: avatar, maxPixel: 200, showsProgress: false)
                        .scaleEffect(1.4).blur(radius: 30)
                }
                LinearGradient(colors: [.black.opacity(0.42), .black.opacity(0.74)], startPoint: .topTrailing, endPoint: .bottomLeading)
            }
            .clipped()
        }
    }

    private func stat(_ title: String, _ count: Int) -> some View {
        VStack(spacing: 4) {
            Text(count > 0 ? NoteCard.likeText(count) : "—").font(.headline)
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.85))
        }
        .frame(minWidth: 38, minHeight: 44)
    }

    private func reload() async {
        await timeline.load(userID: userID, environment: environment)
    }

    private func toggleFollow() async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let followed = try await environment.webClient.toggleFollow(userId: userID)
            timeline.setFollowed(followed)
            feedback = followed ? "已关注" : "已取消关注"
            Haptics.success()
        } catch { feedback = "官网暂未确认关注状态，请刷新后查看。" }
    }
}
