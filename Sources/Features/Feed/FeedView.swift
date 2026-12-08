import Photos
import SwiftUI
import UIKit

struct FeedView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = FeedViewModel()
    @State private var showLogin = false
    @State private var showSidebar = false
    @State private var columns = 2
    @State private var path: [DetailRoute] = []
    @State private var toast: String?
    @State private var topNoteId: String?
    @State private var sheetKind: InteractionLog.Kind?
    @State private var showSettings = false

    private var cityName: String {
        let raw = environment.account?.location ?? environment.account?.ipLocation ?? ""
        if raw.count >= 2 { return String(raw.suffix(2)) }
        return "同城"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .leading) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                            channelBar
                            content
                        }
                        .padding(.horizontal, Theme.Spacing.m)
                        .padding(.bottom, 120)
                    }
                    .onAppear {
                        guard let anchor = topNoteId else { return }
                        proxy.scrollTo(anchor, anchor: .top)
                    }
                }

                if showSidebar {
                    sidebar
                }
            }
            .background { AppBackdrop() }
            .reportWidth { columns = AdaptiveColumns.count(for: $0) }
            // 系统导航栏整条隐藏：那层大玻璃条会和三个按钮叠在一起
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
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
                await model.loadChannels(client: environment.kernel.kind == .web ? environment.webClient : nil)
            }
            .onChange(of: environment.dataSourceVersion) { _, _ in
                Task { await model.load(repository: environment.repository, force: true) }
            }
            .onChange(of: model.channel) { _, newValue in
                Task {
                    switch newValue {
                    case .following:
                        if environment.kernel.kind == .web {
                            await model.loadFollowing(client: environment.webClient)
                        } else {
                            await model.load(repository: environment.repository, force: true)
                        }
                    case .recommend:
                        await model.load(repository: environment.repository, force: true)
                    case .city:
                        if environment.kernel.kind == .web {
                            await model.loadCity(client: environment.webClient, cityName: cityName)
                        } else {
                            await model.load(repository: environment.repository, force: true)
                        }
                    }
                }
            }
            .sheet(isPresented: $showLogin) { LoginView() }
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
                        .padding(.bottom, 90)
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

    // MARK: - 顶部条（自绘，不带大背景）

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.snappy) { showSidebar = true }
                Haptics.tap()
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.Color.primaryText)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开侧边栏")

            Spacer(minLength: 0)
            channelSegments
            Spacer(minLength: 0)

            Button {
                environment.selectedTab = .compose
                Haptics.tap()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.Color.primaryText)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("发布")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    // MARK: - 顶部三段

    private var visibleChannels: [FeedChannel] {
        environment.kernel.kind == .web ? FeedChannel.allCases : [.recommend]
    }

    private var channelSegments: some View {
        HStack(spacing: 20) {
            ForEach(visibleChannels, id: \.self) { item in
                let title = item == .city ? cityName : item.title
                Button {
                    guard model.channel != item else { return }
                    model.channel = item
                    Haptics.selection()
                } label: {
                    VStack(spacing: 3) {
                        Text(title)
                            .font(Theme.Typography.scaled(16, weight: model.channel == item ? .semibold : .regular, relativeTo: .body))
                            .foregroundStyle(model.channel == item ? Theme.Color.primaryText : Theme.Color.secondaryText)
                        Capsule()
                            .fill(model.channel == item ? Theme.Color.accent : Color.clear)
                            .frame(width: 18, height: 2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
            }
        }
    }

    // MARK: - 频道栏

    private var channelBar: some View {
        HStack(spacing: Theme.Spacing.s) {
            Menu {
                ForEach(ChannelScope.allCases, id: \.self) { item in
                    Button {
                        model.scope = item
                        Haptics.selection()
                        if item == .nearby {
                            toast = "附近需要定位权限，暂未开放"
                            clearToastLater()
                        }
                    } label: {
                        if model.scope == item {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 2) {
                    Text(model.scope.title)
                        .font(Theme.Typography.scaled(14, relativeTo: .subheadline))
                        .foregroundStyle(Theme.Color.primaryText)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.Color.secondaryText)
                }
            }
            .accessibilityLabel("范围")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(model.channels, id: \.self) { name in
                        Button {
                            Haptics.selection()
                            Task { await model.selectChannel(name, repository: environment.repository, client: environment.kernel.kind == .web ? environment.webClient : nil) }
                        } label: {
                            Text(name)
                                .font(Theme.Typography.scaled(14, weight: name == model.selectedChannel ? .semibold : .regular, relativeTo: .subheadline))
                                .foregroundStyle(name == model.selectedChannel ? Theme.Color.primaryText : Theme.Color.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("频道 " + name)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.snappy) { showSidebar = false }
                }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Spacing.m) {
                    if let avatar = environment.account?.avatarURL {
                        RemoteImage(url: avatar, maxPixel: 120, showsProgress: false)
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())
                    } else {
                        Circle().fill(Theme.Color.surface)
                            .frame(width: 44, height: 44)
                            .overlay { Image(systemName: "person.fill").foregroundStyle(Theme.Color.secondaryText) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(environment.account?.nickname.isEmpty == false ? (environment.account?.nickname ?? "") : "未登录")
                            .font(Theme.Typography.scaled(16, weight: .semibold, relativeTo: .body))
                            .foregroundStyle(Theme.Color.primaryText)
                        Text(environment.account?.redId.isEmpty == false ? "小红书号 \(environment.account?.redId ?? "")" : "登录后同步你的数据")
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
                    Spacer()
                }
                .padding(Theme.Spacing.l)

                Divider()

                sidebarRow("浏览记录", icon: "clock.arrow.circlepath") { sheetKind = .history }
                sidebarRow("我的收藏", icon: "star") { sheetKind = .collected }
                sidebarRow("赞过", icon: "heart") { sheetKind = .liked }
                sidebarRow("我的草稿", icon: "doc.text") {
                    showSidebar = false
                    environment.selectedTab = .compose
                }

                Divider().padding(.vertical, Theme.Spacing.s)

                sidebarRow("搜索", icon: "magnifyingglass") {
                    showSidebar = false
                    environment.selectedTab = .search
                }
                sidebarRow("设置", icon: "gearshape") { showSettings = true }

                Spacer()

                Button {
                    withAnimation(.snappy) { showSidebar = false }
                } label: {
                    Text("关闭")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }
                .buttonStyle(.plain)
                .padding(Theme.Spacing.l)
            }
            .frame(width: 300)
            .frame(maxHeight: .infinity)
            .background(.regularMaterial)
            .transition(.move(edge: .leading))
        }
        .transition(.opacity)
    }

    private func sidebarRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            showSidebar = false
            action()
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .frame(width: 24)
                Text(title)
                    .font(Theme.Typography.body)
                Spacer()
            }
            .foregroundStyle(Theme.Color.primaryText)
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 内容

    private func refresh() async {
        switch model.channel {
        case .recommend:
            await model.refresh(repository: environment.repository)
        case .following:
            if environment.kernel.kind == .web {
                await model.loadFollowing(client: environment.webClient)
            } else {
                await model.refresh(repository: environment.repository)
            }
        case .city:
            if environment.kernel.kind == .web {
                await model.loadCity(client: environment.webClient, cityName: cityName)
            } else {
                await model.refresh(repository: environment.repository)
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
                if !XHSNativeClient.lastError.isEmpty, XHSNativeClient.lastError != errorText {
                    Text(XHSNativeClient.lastError)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.Color.tertiaryText)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .padding(.horizontal, 20)
                }
                Button("重试") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent)
                if environment.account?.isLoggedIn != true {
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
