import Photos
import SwiftUI
import UIKit

struct FeedView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = FeedViewModel()
    @State private var loginMode: LoginView.Mode?
    @State private var showSearch = false
    @State private var columns = 2
    @State private var path: [DetailRoute] = []
    @State private var toast: String?
    @State private var sheetKind: InteractionLog.Kind?
    @State private var showSettings = false

    private var hasAccount: Bool { environment.account?.isLoggedIn == true }

    private var cityName: String {
        let raw = environment.account?.location ?? environment.account?.ipLocation ?? ""
        if raw.count >= 2 { return String(raw.suffix(2)) }
        return "同城"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    if model.notes.first?.isFromPublicFeed == true {
                        publicFeedBanner
                    } else {
                        if !model.notes.isEmpty, let failure = model.failure {
                            HStack {
                                Text(failure.message)
                                    .foregroundStyle(Theme.Color.secondaryText)
                                if failure.requiresLogin {
                                    Button("重新登录") { loginMode = .reauthenticate }
                                }
                            }
                            .font(Theme.Typography.meta)
                        }
                    }
                    content
                    if !model.visibleNotes.isEmpty, feedClient == nil || model.hasMore || model.paginationFailure != nil {
                        paginationFooter
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, Theme.Spacing.l)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if model.channel == .recommend, model.channels.count > 1, model.notes.first?.isFromPublicFeed != true {
                    channelBar
                }
            }
            .background(Theme.Color.background)
            .reportWidth { columns = AdaptiveColumns.count(for: $0) }
            .navigationTitle("首页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { browseMenu }
                if environment.kernel.kind == .web {
                    ToolbarItem(placement: .principal) { channelSegments }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("搜索", systemImage: "magnifyingglass") { showSearch = true }
                        .labelStyle(.iconOnly)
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
            .refreshable { await refresh() }
            .task(id: selection) {
                guard !environment.safeMode else { return }
                let requested = selection
                let client = feedClient
                await model.load(requested, repository: environment.repository, client: client)
                guard !Task.isCancelled else { return }
                await model.loadChannels(client: client, sourceVersion: requested.sourceVersion)
            }
            .sheet(isPresented: $showSearch) { SearchView() }
            .sheet(item: $loginMode) { LoginView(mode: $0) }
            .onChange(of: loginMode) { old, new in
                if old == .explore, new == nil {
                    Task { await refresh() }
                }
            }
            .onChange(of: environment.browseSessionNeedsLogin) { _, needsLogin in
                if needsLogin, !hasAccount { model.sessionExpired() }
            }
            .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
            .sheet(item: $sheetKind) { kind in
                NavigationStack {
                    CollectionListView(kind: kind)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("关闭") { sheetKind = nil }
                            }
                        }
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
                        .padding(.bottom, Theme.Spacing.m)
                }
            }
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
        }
    }

    private var publicFeedBanner: some View {
        let failure = model.failure ?? model.accountFeedFailure
        let needsLogin = failure?.requiresLogin == true || environment.browseSessionNeedsLogin
        return HStack {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("公开推荐")
                if let failure {
                    Text(failure.message)
                } else if hasAccount {
                    Text(needsLogin ? "浏览会话已失效。" : "账号推荐暂不可用。")
                }
            }
            .foregroundStyle(Theme.Color.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            if needsLogin {
                Button("重新登录") { loginMode = .reauthenticate }
            } else if hasAccount {
                Button("重试账号推荐") { Task { await refresh() } }
                    .disabled(model.isLoading)
            } else {
                Button("登录小红书") { loginMode = .signIn }
            }
        }
        .font(Theme.Typography.meta)
    }

    // MARK: - 频道

    private var visibleChannels: [FeedChannel] {
        guard environment.kernel.kind == .web, hasAccount else { return [.recommend] }
        return FeedChannel.allCases.filter { item in
            switch item {
            case .recommend: return true
            case .following: return model.channels.contains("关注")
            case .city: return cityName != "同城" && model.channels.contains(cityName)
            }
        }
    }

    private var channelSegments: some View {
        HStack(spacing: 20) {
            ForEach(visibleChannels, id: \.self) { item in
                let title = item == .city ? cityName : item.title
                Button {
                    if model.channel == item {
                        if item == .recommend, model.selectedChannel != "推荐" { model.selectedChannel = "推荐" }
                        else { Task { await refresh() } }
                        return
                    }
                    model.channel = item
                    if item == .recommend { model.selectedChannel = "推荐" }
                    Haptics.selection()
                } label: {
                    VStack(spacing: 3) {
                        Text(title)
                            .font(Theme.Typography.scaled(16, weight: model.channel == item ? .semibold : .regular, relativeTo: .body))
                            .foregroundStyle(model.channel == item ? Theme.Color.primaryText : Theme.Color.secondaryText)
                        Capsule()
                            .fill(model.channel == item ? Theme.Color.accent : Color.clear)
                            .frame(width: 22, height: 3)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
            }
        }
    }

    // MARK: - 频道栏

    private var channelBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.channels.filter { $0 != "关注" && $0 != cityName }, id: \.self) { name in
                        let active = name == model.selectedChannel
                        Button {
                            if active { Task { await refresh() } }
                            else { model.selectedChannel = name }
                            Haptics.selection()
                        } label: {
                            Text(name)
                                .font(.subheadline.weight(active ? .semibold : .regular))
                                .foregroundStyle(active ? Theme.Color.primaryText : Theme.Color.secondaryText)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(active ? Color.primary.opacity(0.07) : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("频道 " + name)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(name)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .onChange(of: model.selectedChannel) { _, name in
                withAnimation(.snappy) { proxy.scrollTo(name, anchor: .center) }
            }
        }
        .background(.bar)
    }

    private var browseMenu: some View {
        Menu {
            if environment.currentAccountId != nil {
                Button("打开官网首页", systemImage: "safari") { loginMode = .explore }
            }
            Button("浏览记录", systemImage: "clock.arrow.circlepath") { sheetKind = .history }
            Button("我的收藏", systemImage: "star") { sheetKind = .collected }
            Button("赞过", systemImage: "heart") { sheetKind = .liked }
            Button("设置", systemImage: "gearshape") { showSettings = true }
        } label: {
            Label("浏览菜单", systemImage: "line.3.horizontal")
                .labelStyle(.iconOnly)
        }
    }

    // MARK: - 内容

    private var feedClient: WebViewClient? {
        environment.kernel.kind == .web ? WebViewClient(bridge: environment.feedBridge) : nil
    }

    private var selection: FeedViewModel.Selection {
        let channel: FeedChannel = environment.kernel.kind == .web ? model.channel : .recommend
        return FeedViewModel.Selection(
            channel: channel,
            topic: channel == .recommend ? model.selectedChannel : "推荐",
            city: channel == .city ? cityName : "",
            sourceVersion: environment.dataSourceVersion
        )
    }

    private func refresh() async {
        await model.load(selection, repository: environment.repository, client: feedClient, refreshing: true)
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.notes.isEmpty {
            SkeletonFeed(columns: columns)
        } else if let failure = model.failure, model.notes.isEmpty {
            VStack(spacing: Theme.Spacing.m) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.Color.secondaryText)
                Text(failure.message)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .multilineTextAlignment(.center)
                if failure.requiresLogin || (!hasAccount && feedClient != nil) {
                    Button(environment.currentAccountId != nil ? "重新登录" : "登录小红书") {
                        loginMode = environment.currentAccountId != nil ? .reauthenticate : .signIn
                    }
                    .buttonStyle(.borderedProminent)
                }
                if !failure.requiresLogin || environment.currentAccountId != nil {
                    Button("重试") { Task { await refresh() } }
                        .buttonStyle(.bordered)
                }
                if environment.currentAccountId != nil {
                    Button("打开官网首页") { loginMode = .explore }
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
            WaterfallLayout(columns: columns, spacing: 6) {
                ForEach(model.visibleNotes) { note in
                    NavigationLink(value: DetailRoute.note(note)) {
                        NoteCard(note: note, loadsImagesWhenVisible: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("note-card")
                    .accessibilityLabel("\(note.authorName) 的笔记：\(note.title)")
                    .id(note.id)
                    .contextMenu {
                        Button { saveCover(note) } label: {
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
                            toast = "已在本次浏览中隐藏"
                            clearToastLater()
                        } label: {
                            Label("隐藏这篇笔记", systemImage: "hand.thumbsdown")
                        }
                    }
                    .onAppear {
                        environment.telemetry.track(
                            TrackEvent(pointId: TrackPoint.feedImpression, moduleId: TrackModule.feed, extra: ["note_id": note.id])
                        )
                    }
                }
            }
        }
    }

    private var paginationFooter: some View {
        Group {
            if model.isLoadingMore {
                ProgressView("正在加载更多…")
            } else if let failure = model.paginationFailure {
                VStack(spacing: Theme.Spacing.s) {
                    Text(failure.message)
                    if failure.requiresLogin {
                        Button("重新登录") { loginMode = .reauthenticate }
                    } else {
                        Button("重试加载更多") { requestNextPage() }
                    }
                }
            } else if model.hasMore {
                Button("加载更多") { requestNextPage() }
            } else {
                Text(model.notes.first?.isFromPublicFeed == true ? "公开推荐仅提供首屏" : "当前推荐已加载完")
            }
        }
        .font(Theme.Typography.meta)
        .foregroundStyle(Theme.Color.secondaryText)
        .frame(maxWidth: .infinity, minHeight: 44)
        .onScrollVisibilityChange(threshold: 0.6) { visible in
            if visible, model.paginationFailure == nil {
                requestNextPage()
            }
        }
    }

    private func requestNextPage() {
        guard model.hasMore, !model.isLoadingMore else { return }
        let requested = selection
        let repository = environment.repository
        let client = feedClient
        Task { await model.loadMore(requested, repository: repository, client: client) }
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
