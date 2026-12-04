import SwiftUI

struct NoteDetailView: View {
    let note: Note

    @Environment(AppEnvironment.self) private var environment
    @State private var model = NoteDetailViewModel()
    @State private var showComments = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                MediaCarousel(
                    images: model.detail?.images ?? [],
                    fallback: note.coverURL,
                    aspectRatio: note.aspectRatio
                )

                header

                if let detail = model.detail {
                    if !detail.body.isEmpty {
                        Text(detail.body)
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.Color.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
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
                    }

                    statsRow(detail)
                }

                if let errorText = model.errorText {
                    Text(errorText)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                commentsPreview
            }
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(Theme.Color.background)
        .navigationTitle("笔记")
        .navigationBarTitleDisplayMode(.inline)
        // 进入帖子后收起底部 Dock，只有首页层级才显示
        .toolbar(.hidden, for: .tabBar)
        .overlay(alignment: .bottom) {
            GlassGroup { actionBar }
                .padding(.bottom, Theme.Spacing.s)
        }
        .sheet(isPresented: $showComments) {
            CommentsView(noteId: note.id)
                .presentationDetents([.large])
        }
        .task {
            environment.telemetry.track(
                TrackEvent(pointId: TrackPoint.detailOpen, moduleId: TrackModule.detail, extra: ["note_id": note.id])
            )
            await model.load(note: note, repository: environment.repository)
        }
    }

    /// 点赞 / 收藏 / 评论 三个统计标签
    private func statsRow(_ detail: NoteDetail) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            statTag(icon: "heart", label: "点赞", count: detail.likeCount)
            statTag(icon: "star", label: "收藏", count: detail.collectCount)
            statTag(icon: "bubble.left", label: "评论", count: detail.commentCount)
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

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(model.detail?.title ?? note.title)
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.Color.primaryText)

            HStack(spacing: Theme.Spacing.s) {
                RemoteImage(url: model.detail?.author.avatarURL ?? note.authorAvatarURL, maxPixel: 96, showsProgress: false)
                    .frame(width: 24, height: 24)
                    .clipShape(Circle())
                Text(model.detail?.author.name ?? note.authorName)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                Spacer()
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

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

    private var actionBar: some View {
        HStack(spacing: Theme.Spacing.l) {
            Button {
                showComments = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "bubble.right")
                    Text("\(model.detail?.commentCount ?? 0)")
                }
                .font(Theme.Typography.meta)
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                Image(systemName: "heart")
                Text(NoteCard.likeText(model.detail?.likeCount ?? note.likeCount))
            }
            .font(Theme.Typography.meta)

            HStack(spacing: 4) {
                Image(systemName: "star")
                Text(NoteCard.likeText(model.detail?.collectCount ?? 0))
            }
            .font(Theme.Typography.meta)

            Spacer()
        }
        .foregroundStyle(Theme.Color.primaryText)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, 10)
        .glassSurface(.floatingBar)
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.s)
    }
}
