import SwiftUI

struct NoteDetailView: View {
    let note: Note

    @Environment(AppEnvironment.self) private var environment
    @State private var model = NoteDetailViewModel()
    @State private var showComments = false
    @State private var showLogin = false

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
                media
                detailColumn
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .padding(.bottom, Theme.Spacing.m)
        }
        .accessibilityIdentifier("note-detail")
        .background(Theme.Color.background)
        .navigationTitle("笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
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
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .task(id: environment.dataSourceVersion) {
            environment.telemetry.track(
                TrackEvent(pointId: TrackPoint.detailOpen, moduleId: TrackModule.detail, extra: ["note_id": note.id])
            )
            let log = environment.interactions
            await model.load(note: note, repository: repository)
            guard !Task.isCancelled else { return }
            log.record(note, kind: .history)
            if let detail = model.detail {
                model.syncLocalLog(note: note, detail: detail, log: log)
                if environment.kernel.kind == .web {
                    await model.loadRelated(note: note, detail: detail, client: environment.webClient)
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
            header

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

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(model.detail?.title ?? note.title)
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.Color.primaryText)

            HStack(spacing: Theme.Spacing.s) {
                RemoteImage(url: model.detail?.author.avatarURL ?? note.authorAvatarURL, maxPixel: 96, showsProgress: false)
                    .frame(width: 32, height: 32)
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    if let authorId = model.detail?.author.id, !authorId.isEmpty {
                        NavigationLink(value: DetailRoute.user(authorId)) {
                            Text(model.detail?.author.name ?? note.authorName)
                                .font(Theme.Typography.body)
                                .foregroundStyle(Theme.Color.primaryText)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(model.detail?.author.name ?? note.authorName)
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.Color.primaryText)
                    }
                    Text("作者")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                Spacer()

                if let authorId = model.detail?.author.id, !authorId.isEmpty {
                    Button {
                        Haptics.tap()
                        Task { await model.toggleFollow(authorId: authorId, client: environment.webClient) }
                    } label: {
                        let followed = model.detail?.isFollowed == true
                        Text(followed ? "已关注" : "关注")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(followed ? Theme.Color.secondaryText : Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(followed ? Theme.Color.surface : Theme.Color.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isWorking)
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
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
                CommentRow(comment: comment)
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
    // 第一行「说点什么」输入框；第二行点赞 / 收藏 / 评论 / 分享。

    private var actionBar: some View {
        GlassGroup {
            VStack(spacing: Theme.Spacing.s) {
                HStack(spacing: Theme.Spacing.s) {
                    TextField("说点什么…", text: $model.commentText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...3)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Theme.Color.surface, in: Capsule())

                    Button {
                        Haptics.tap()
                        Task {
                            await model.sendComment(
                                note: note,
                                repository: repository,
                                client: environment.webClient
                            )
                        }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(canSend ? Theme.Color.accent : Theme.Color.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend || model.isWorking)
                }

                HStack(spacing: 22) {
                    engageButton(
                        icon: model.detail?.isLiked == true ? "heart.fill" : "heart",
                        count: model.detail?.likeCount ?? note.likeCount,
                        active: model.detail?.isLiked == true
                    ) {
                        Haptics.tap()
                        Task { await model.toggleLike(noteId: note.id, client: environment.webClient) }
                    }

                    engageButton(
                        icon: model.detail?.isCollected == true ? "star.fill" : "star",
                        count: model.detail?.collectCount ?? 0,
                        active: model.detail?.isCollected == true
                    ) {
                        Haptics.tap()
                        Task { await model.toggleCollect(noteId: note.id, client: environment.webClient) }
                    }

                    engageButton(
                        icon: "bubble.right",
                        count: model.detail?.commentCount ?? 0,
                        active: false
                    ) {
                        showComments = true
                    }

                    shareButton

                    Spacer(minLength: 0)

                    if model.isWorking {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, 10)
            .glassSurface(.floatingBar)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.bottom, Theme.Spacing.s)
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
    }

    private var shareButton: some View {
        ShareLink(item: shareURL) {
            HStack(spacing: 4) {
                Image(systemName: "arrowshape.turn.up.right")
                    .font(.system(size: 15))
                Text("分享")
                    .font(Theme.Typography.meta)
            }
            .foregroundStyle(Theme.Color.primaryText)
        }
        .buttonStyle(.plain)
    }

    private var canSend: Bool {
        !model.commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func engageButton(icon: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                Text(NoteCard.likeText(count))
                    .font(Theme.Typography.meta)
            }
            .foregroundStyle(active ? Theme.Color.accent : Theme.Color.primaryText)
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
    }
}
