import Photos
import SwiftUI
import UIKit

struct FeedView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = FeedViewModel()
    @State private var showLogin = false
    @State private var columns = 2
    @State private var path: [DetailRoute] = []
    @State private var toast: String?
    @State private var topNoteId: String?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        channelBar
                        content
                    }
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.bottom, Theme.Spacing.xl)
                }
                .onAppear {
                    guard let anchor = topNoteId else { return }
                    proxy.scrollTo(anchor, anchor: .top)
                }
            }
            .background(Theme.Color.background)
            .reportWidth { columns = AdaptiveColumns.count(for: $0) }
            .navigationTitle("发现")
            .navigationBarTitleDisplayMode(.inline)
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
            .refreshable { await refresh() }
            .task {
                await model.load(repository: environment.repository)
                await model.loadChannels(client: environment.webClient)
            }
            .onChange(of: environment.dataSourceVersion) { _, _ in
                Task { await model.load(repository: environment.repository, force: true) }
            }
            .onChange(of: model.channel) { _, newValue in
                Task {
                    if newValue == .following {
                        await model.loadFollowing(client: environment.webClient)
                    } else {
                        await model.load(repository: environment.repository, force: true)
                    }
                }
            }
            .sheet(isPresented: $showLogin) { LoginView() }
            .overlay(alignment: .top) {
                if model.isLoading && !model.notes.isEmpty {
                    Text("正在同步最新内容…")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassSurface(.chip)
                        .padding(.top, Theme.Spacing.s)
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(.bottom, 90)
                }
            }
        }
    }

    private func refresh() async {
        switch model.channel {
        case .recommend:
            await model.refresh(repository: environment.repository)
        case .following:
            await model.loadFollowing(client: environment.webClient)
        }
    }

    // MARK: - 频道栏

    private var channelBar: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Picker("频道", selection: $model.channel) {
                ForEach(FeedChannel.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)

            if model.channel == .recommend {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.s) {
                        ForEach(model.channels, id: \.self) { name in
                            Button {
                                Haptics.selection()
                                Task { await model.selectChannel(name, client: environment.webClient) }
                            } label: {
                                Text(name)
                                    .font(Theme.Typography.meta)
                                    .foregroundStyle(name == model.selectedChannel ? Color.white : Theme.Color.primaryText)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        name == model.selectedChannel ? Theme.Color.accent : Theme.Color.surface,
                                        in: Capsule(style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("频道 \(name)")
                        }
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.notes.isEmpty {
            SkeletonFeed(columns: columns)
        } else if let errorText = model.errorText, model.notes.isEmpty {
            VStack(spacing: Theme.Spacing.m) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.Color.secondaryText)
                Text(errorText)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .multilineTextAlignment(.center)
                Button("重试") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent)

                if environment.settings.useWebSource && environment.account?.isLoggedIn != true {
                    Button("登录小红书") { showLogin = true }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        } else if model.visibleNotes.isEmpty && !model.isLoading {
            Text("没有找到内容，换个频道试试")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.top, 80)
        } else {
            WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                ForEach(model.visibleNotes) { note in
                    NavigationLink(value: DetailRoute.note(note)) {
                        NoteCard(note: note)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("note-card")
                    .accessibilityLabel("\(note.authorName) 的笔记：\(note.title)")
                    .id(note.id)
                    .contextMenu {
                        Button {
                            saveCover(note)
                        } label: {
                            Label("保存封面", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            UIPasteboard.general.string = noteLink(note)
                            Haptics.success()
                            toast = "链接已复制"
                            clearToastLater()
                        } label: {
                            Label("复制链接", systemImage: "link")
                        }
                        Button(role: .destructive) {
                            model.hide(note)
                            toast = "已减少此类内容"
                            clearToastLater()
                        } label: {
                            Label("不感兴趣", systemImage: "hand.thumbsdown")
                        }
                    }
                    .onAppear {
                        if topNoteId == nil { topNoteId = note.id }
                        environment.telemetry.track(
                            TrackEvent(pointId: TrackPoint.feedImpression, moduleId: TrackModule.feed, extra: ["note_id": note.id])
                        )
                    }
                }
            }
        }
    }

    private func noteLink(_ note: Note) -> String {
        "https://www.xiaohongshu.com/explore/\(note.id)"
    }

    private func clearToastLater() {
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            toast = nil
        }
    }

    private func saveCover(_ note: Note) {
        guard let url = note.coverURL else { return }
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                toast = "未获得相册权限"
                return
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else {
                toast = "封面下载失败"
                return
            }
            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            Haptics.success()
            toast = "封面已保存"
            clearToastLater()
        }
    }
}
