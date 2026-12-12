import SwiftUI

struct NoteDetailView: View {
    let note: Note

    @Environment(AppEnvironment.self) private var environment
    @State private var model = NoteDetailViewModel()
    @State private var showComments = false
    @State private var showLogin = false
    @State private var officialPage: XHSWebBridge?
    @FocusState private var composing: Bool

    private var repository: NoteRepository {
        environment.noteRepository(isFromPublicFeed: note.isFromPublicFeed)
    }

    private var officialURL: URL? {
        var string = "https://www.xiaohongshu.com/explore/\(note.id)"
        if let token = NoteTokenStore.shared.token(for: note.id), !token.isEmpty {
            string += "?xsec_token=\(token)&xsec_source=pc_feed"
        }
        return URL(string: string)
    }

    /// 分享用的链接（不带 xsec_token，外部打开更稳）
    private var shareURL: URL {
        URL(string: "https://www.xiaohongshu.com/explore/\(note.id)")
            ?? URL(string: "https://www.xiaohongshu.com")!
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                authorBar
                media
                detailColumn
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .padding(.bottom, Theme.Spacing.m)
        }
        .accessibilityIdentifier("note-detail")
        .background(Color(.systemBackground))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: shareURL) { Image(systemName: "arrowshape.turn.up.right") }
                    .accessibilityLabel("分享笔记")
            }
            if environment.kernel.kind == .web {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("在官网查看", systemImage: "safari") {
                        let page = XHSWebBridge(dataStore: environment.webBridge.dataStore)
                        page.userFacingActive = true
                        officialPage = page
                    }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起") { composing = false }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .overlay(alignment: .top) {
            if let toast = model.toastText {
                Text(toast)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(.top, Theme.Spacing.m)
            }
        }
        .sheet(isPresented: $showComments) {
            CommentsView(noteId: note.id, isFromPublicFeed: note.isFromPublicFeed)
                .presentationDetents([.fraction(0.68), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: Binding(get: { officialPage != nil }, set: { if !$0 { officialPage = nil } })) {
            if let officialPage, let officialURL {
                NavigationStack {
                    WebViewHost(bridge: officialPage, initialURL: officialURL.absoluteString)
                        .navigationTitle("小红书官网")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { self.officialPage = nil }
                            }
                        }
                }
            }
        }
        .task(id: environment.dataSourceVersion) {
            environment.telemetry.track(
                TrackEvent(pointId: TrackPoint.detailOpen, moduleId: TrackModule.detail, extra: ["note_id": note.id])
            )
            let source = repository
            let log = environment.interactions
            await model.load(note: note, repository: source)
            guard !Task.isCancelled else { return }
            log.record(note, kind: .history)
            if let detail = model.detail {
                environment.rememberInteraction(note: note, detail: detail, source: source)
                if environment.kernel.kind == .web {
                    await model.loadRelated(note: note, client: environment.webClient)
                }
            }
        }
    }

    // MARK: - 媒体

    @ViewBuilder
    private var media: some View {
        if let detail = model.detail, let videoURL = detail.videoURL {
            VideoPlayerView(
                url: videoURL,
                backupURLs: detail.videoBackupURLs,
                poster: detail.images.first ?? note.coverURL,
                aspectRatio: note.aspectRatio,
                officialURL: officialURL
            )
        } else {
            MediaCarousel(
                images: model.detail?.images ?? [],
                fallback: note.coverURL,
                aspectRatio: note.aspectRatio
            )
        }
    }

    // MARK: - 文字栏（标题 / 作者 / 正文 / 话题 / 评论预览）
    // 点赞、收藏、评论、分享只在底部操作条出现一次，正文下方不再重复。

    @ViewBuilder
    private var detailColumn: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            let title = model.detail?.title ?? note.title
            if !title.isEmpty {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(Theme.Color.primaryText)
                    .padding(.horizontal, Theme.Spacing.m)
            }

            if let detail = model.detail {
                if !detail.body.isEmpty {
                    Text(detail.body)
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Color.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.Spacing.m)
                }

                if !detail.tags.isEmpty {
                    FlowRow(spacing: 6) {
                        ForEach(detail.tags, id: \.self) { tag in
                            NavigationLink(value: DetailRoute.tag(tag)) {
                                Text("#\(tag)")
                                    .font(Theme.Typography.meta)
                                    .foregroundStyle(Theme.Color.accent)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.m)
                }
            }

            if let failure = model.failure {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text(failure.message)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)

                    HStack {
                        Button("重试") {
                            Task { await model.load(note: note, repository: repository, retrying: true) }
                        }
                        .buttonStyle(.bordered)
                        if note.isFromPublicFeed {
                            Link("在小红书打开", destination: shareURL)
                                .buttonStyle(.bordered)
                        } else if failure.requiresLogin, environment.account?.isLoggedIn != true {
                            Button("登录后查看") { showLogin = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
            } else if model.isLoading, model.detail == nil {
                ProgressView("正在加载帖子…")
                    .padding(.horizontal, Theme.Spacing.m)
            }

            if model.detail != nil {
                commentsPreview
            }

            if !model.related.isEmpty {
                relatedSection
            }
        }
    }

    private var relatedSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("相关推荐")
                .font(Theme.Typography.scaled(15, weight: .semibold, relativeTo: .headline))
                .foregroundStyle(Theme.Color.primaryText)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.s) {
                    ForEach(model.related) { item in
                        NavigationLink(value: DetailRoute.note(item)) {
                            VStack(alignment: .leading, spacing: 4) {
                                RemoteImage(url: item.coverURL, maxPixel: 480)
                                    .frame(width: 120, height: 160)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                                Text(item.title)
                                    .font(Theme.Typography.meta)
                                    .foregroundStyle(Theme.Color.primaryText)
                                    .lineLimit(2)
                                    .frame(width: 120, alignment: .leading)
                                HStack(spacing: 3) {
                                    Image(systemName: "heart")
                                        .font(.system(size: 9))
                                    Text(NoteCard.likeText(item.likeCount))
                                        .font(Theme.Typography.meta)
                                }
                                .foregroundStyle(Theme.Color.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    // MARK: - 头部（作者 + 关注）

    private var authorBar: some View {
        let id = model.detail?.author.id ?? note.authorId
        return HStack(spacing: 10) {
            NavigationLink(value: DetailRoute.user(id)) {
                HStack(spacing: 9) {
                    RemoteImage(url: model.detail?.author.avatarURL ?? note.authorAvatarURL, maxPixel: 120)
                        .frame(width: 36, height: 36).clipShape(Circle())
                    Text(model.detail?.author.name ?? note.authorName)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .disabled(id.isEmpty)
            Spacer()
            if !id.isEmpty, id != environment.currentAccountId, model.detail != nil {
                let followed = model.detail?.isFollowed == true
                Button(followed ? "已关注" : "关注") {
                    guard environment.account != nil else { showLogin = true; return }
                    Haptics.tap()
                    Task { await model.toggleFollow(authorId: id, client: environment.webClient) }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(followed ? Theme.Color.secondaryText : Theme.Color.accent)
                .padding(.horizontal, 19).padding(.vertical, 6)
                .overlay(Capsule().strokeBorder(followed ? Theme.Color.separator : Theme.Color.accent))
                .buttonStyle(.plain).disabled(model.isWorking)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    // MARK: - 评论预览

    private var commentsPreview: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text(model.previewUnavailable ? "评论" : "评论 \(model.detail?.commentCount ?? 0)")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                Spacer()
                Button("查看全部") { showComments = true }
                    .font(Theme.Typography.meta)
            }

            ForEach(model.previewComments) { comment in
                CommentRow(comment: comment, isLiked: comment.isLiked)
            }

            if model.previewComments.isEmpty && !model.isLoading {
                Text(model.previewUnavailable ? "暂时无法加载评论" : "还没有评论")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    // MARK: - 底部操作条

    private var actionBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                if !composing && !canSend { Image(systemName: "pencil.line").foregroundStyle(.secondary) }
                TextField("说点什么…", text: $model.commentText, axis: .vertical)
                    .font(.subheadline).lineLimit(1...4)
                    .focused($composing)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            if composing || canSend {
                Button("发送") {
                    guard environment.account != nil else { showLogin = true; return }
                    Task {
                        await model.sendComment(note: note, repository: repository, client: environment.webClient)
                        if model.commentText.isEmpty { composing = false }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSend || model.isWorking || model.detail == nil)
            } else {
                reactionButton("点赞", symbol: "heart", active: model.detail?.isLiked ?? note.isLiked,
                               count: model.detail?.likeCount ?? note.likeCount, tint: Theme.Color.accent) {
                    react(like: true)
                }
                reactionButton("收藏", symbol: "star", active: model.detail?.isCollected == true,
                               count: model.detail?.collectCount ?? 0, tint: .orange) {
                    react(like: false)
                }
                reactionButton("评论", symbol: "bubble.right", active: false,
                               count: model.detail?.commentCount ?? 0, tint: Theme.Color.primaryText) {
                    showComments = true
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
    }

    private func react(like: Bool) {
        guard environment.account != nil else { showLogin = true; return }
        guard model.detail != nil, !model.isWorking else { return }
        Haptics.tap()
        let source = repository
        let client = environment.webClient
        Task {
            if like { await model.toggleLike(noteId: note.id, client: client) }
            else { await model.toggleCollect(noteId: note.id, client: client) }
            if let detail = model.detail {
                environment.rememberInteraction(note: note, detail: detail, source: source)
            }
        }
    }

    private var canSend: Bool {
        !model.commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func reactionButton(_ name: String, symbol: String, active: Bool,
                                count: Int, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: active ? symbol + ".fill" : symbol)
                    .font(.system(size: 20))
                    .symbolEffect(.bounce, value: active)
                Text(count > 0 ? NoteCard.likeText(count) : name)
                    .font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(active ? tint : Theme.Color.primaryText)
            .frame(minWidth: 37, minHeight: 44)
        }
        .accessibilityLabel((active ? "取消" : "") + name)
        .accessibilityValue(String(count))
        .buttonStyle(.plain)
        .disabled(model.isWorking || model.detail == nil)
    }
}
