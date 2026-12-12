import SwiftUI

struct ProfileView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showLogin = false

    var body: some View {
        NavigationStack {
            Group {
                if let account = environment.account, account.isLoggedIn {
                    ProfilePage(userID: account.userId)
                        .id(account.userId)
                } else {
                    ScrollView { guestBlock }
                        .background { AppBackdrop() }
                }
            }
            .navigationTitle("我")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        CollectionListView(kind: .history)
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel("浏览记录")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("设置")
                }
            }
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .note(let note): NoteDetailView(note: note).id(note.id)
                case .tag(let tag): TopicView(keyword: tag)
                case .user(let userId): UserProfileView(userId: userId)
                }
            }
            .sheet(isPresented: $showLogin) {
                LoginView(mode: environment.currentAccountId == nil ? .signIn : .reauthenticate)
            }
        }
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
