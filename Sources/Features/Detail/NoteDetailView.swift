import SwiftUI

struct NoteDetailView: View {
    let note: Note

    @Environment(AppEnvironment.self) private var environment
    @State private var model = NoteDetailViewModel()
    @State private var showComments = false
    @State private var showLogin = false

    private var officialURL: URL? {
        var string = "https://www.xiaohongshu.com/explore/\(note.id)"
        if let token = NoteTokenStore.shared.token(for: note.id), !token.isEmpty {
            string += "?xsec_token=\(token)&xsec_source=pc_feed"
        }
        return URL(string: string)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                media
                detailColumn
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 140)
        }
        .accessibilityIdentifier("note-detail")
        .background(Theme.Color.background)
        .navigationTitle("笔记")
        .navigationBarTitleDisplayMode(.inline)
        // 进入帖子后收起底部 Dock，只有首页层级才显示
        .toolbar(.hidden, for: .tabBar)
        .overlay(alignment: .bottom) { actionBar }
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
            CommentsView(noteId: note.id)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .task {
            environment.telemetry.track(
                TrackEvent(pointId: TrackPoint.detailOpen, moduleId: TrackModule.detail, extra: ["note_id": note.id])
            )
            await model.load(note: note, repository: environment.repository)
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

    // MARK: - 文字栏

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

                statsRow(detail)
            }

            if let errorText = model.errorText {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text(errorText)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)

                    if environment.account?.isLoggedIn != true {
                        // 官方网页版看正文要登录：直接给登录入口，别让人对着空页面猜
                        Text("官方网页版看笔记正文需要登录。")
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                        Button("登录后查看") { showLogin = true }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("重试") {
                            Task { await model.reload(note: note, repository: environment.repository) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
            }

            commentsPreview
        }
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
                    Text(model.detail?.author.name ?? note.authorName)
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Color.primaryText)
                    Text("作者")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                Spacer()

                if let authorId = model.detail?.author.id, !authorId.isEmpty {
                    Button {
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

    // MARK: - 统计

    private func statsRow(_ detail: NoteDetail) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            statTag(icon: "heart", label: "点赞", count: detail.likeCount)
            statTag(icon: "star", label: "收藏", count: detail.collectCount)
            statTag(icon: "bubble.left", label: "评论", count: detail.commentCount)
            if detail.shareCount > 0 {
                statTag(icon: "arrowshape.turn.up.right", label: "分享", count: detail.shareCount)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    private func statTag(icon: String, label: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11))
            Text("\(label) \(NoteCard.likeText(count))")
                .font(Theme.Typography.meta)
        }
        .foregroundStyle(Theme.Color.secondaryText)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.Color.surface, in: Capsule(style: .continuous))
    }

    // MARK: - 评论预览

    private var commentsPreview: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("评论 \(model.detail?.commentCount ?? 0)")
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
                Text("还没有评论")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    // MARK: - 底部操作条（评论输入 + 点赞 / 收藏 / 评论）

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
                        Task {
                            await model.sendComment(
                                note: note,
                                repository: environment.repository,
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

                HStack(spacing: Theme.Spacing.l) {
                    engageButton(
                        icon: model.detail?.isLiked == true ? "heart.fill" : "heart",
                        count: model.detail?.likeCount ?? note.likeCount,
                        active: model.detail?.isLiked == true
                    ) {
                        Task { await model.toggleLike(noteId: note.id, client: environment.webClient) }
                    }

                    engageButton(
                        icon: model.detail?.isCollected == true ? "star.fill" : "star",
                        count: model.detail?.collectCount ?? 0,
                        active: model.detail?.isCollected == true
                    ) {
                        Task { await model.toggleCollect(noteId: note.id, client: environment.webClient) }
                    }

                    engageButton(
                        icon: "bubble.right",
                        count: model.detail?.commentCount ?? 0,
                        active: false
                    ) {
                        showComments = true
                    }

                    Spacer()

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
