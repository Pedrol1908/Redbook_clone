import SwiftUI

/// 消息：官方消息中心的三类通知（评论和@ / 赞和收藏 / 新增关注）。
/// 数据来自官方全局 store 里的 notification.notificationMap，条目结构做了多候选兜底。
struct InboxView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = InboxViewModel()
    @State private var kind: NotificationItem.Kind = .mentions
    @State private var showOfficial = false
    @State private var path: [DetailRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("类型", selection: $kind) {
                    ForEach(NotificationItem.Kind.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.s)

                content
            }
            .background(Theme.Color.background)
            .navigationTitle("消息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("官方消息页") { openOfficial() }
                        .font(Theme.Typography.meta)
                }
            }
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .note(let note):
                    NoteDetailView(note: note).id(note.id)
                case .tag(let tag):
                    TagResultsView(keyword: tag)
                }
            }
            .task { await model.load(kind: kind, client: environment.webClient) }
            .onChange(of: kind) { _, newValue in
                Task { await model.load(kind: newValue, client: environment.webClient) }
            }
            .refreshable { await model.load(kind: kind, client: environment.webClient) }
            .sheet(isPresented: $showOfficial) { officialSheet }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.items.isEmpty {
            VStack {
                ProgressView().padding(.top, 60)
                Spacer()
            }
        } else if model.items.isEmpty {
            VStack(spacing: Theme.Spacing.m) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.Color.secondaryText)
                Text(model.errorText ?? "没有新消息")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Spacing.xl)
                Button("打开官方消息页") { openOfficial() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(model.items) { item in
                row(item)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
        }
    }

    private func row(_ item: NotificationItem) -> some View {
        Button {
            guard item.hasNote else { return }
            if !item.xsecToken.isEmpty {
                NoteTokenStore.shared.set(item.xsecToken, for: item.noteId)
            }
            let note = Note(
                id: item.noteId,
                title: item.noteTitle,
                authorName: item.userName,
                authorAvatarURL: item.userAvatarURL,
                coverURL: item.noteCoverURL,
                aspectRatio: 0.75,
                likeCount: 0,
                isVideo: false
            )
            path.append(.note(note))
        } label: {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                RemoteImage(url: item.userAvatarURL, maxPixel: 96, showsProgress: false)
                    .frame(width: 36, height: 36)
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(item.userName)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.Color.primaryText)
                        Spacer()
                        Text(item.timeText)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
                    if !item.text.isEmpty {
                        Text(item.text)
                            .font(Theme.Typography.cardTitle)
                            .foregroundStyle(Theme.Color.primaryText)
                            .lineLimit(3)
                    }
                    if !item.noteTitle.isEmpty {
                        Text(item.noteTitle)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                            .lineLimit(1)
                    }
                }

                if let cover = item.noteCoverURL {
                    RemoteImage(url: cover, maxPixel: 160)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private var officialSheet: some View {
        NavigationStack {
            WebViewHost(bridge: environment.webBridge)
                .onAppear { environment.webBridge.userFacingActive = true }
                .onDisappear { environment.webBridge.userFacingActive = false }
                .navigationTitle("官方消息中心")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") { showOfficial = false }
                    }
                }
        }
    }

    private func openOfficial() {
        Task {
            _ = await environment.webBridge.loadPage("https://www.xiaohongshu.com/notification")
            showOfficial = true
        }
    }
}
