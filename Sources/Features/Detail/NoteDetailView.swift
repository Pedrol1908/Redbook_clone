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
                                Text("#\(tag)")
                                    .font(Theme.Typography.meta)
                                    .foregroundStyle(Theme.Color.accent)
                            }
                        }
                    }
                }

                if let errorText = model.errorText {
                    Text(errorText)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                commentsPreview
            }
            .padding(.bottom, Theme.Dock.detailContentInset)
        }
        .background(Theme.Color.background)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y
        } action: { oldValue, newValue in
            environment.dock.update(old: oldValue, new: newValue)
        }
        .navigationTitle("笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .overlay(alignment: .bottom) {
            GlassGroup { actionBar }
                .padding(.bottom, Theme.Dock.overlayBottom)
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

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(model.detail?.title ?? note.title)
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.Color.primaryText)

            HStack(spacing: Theme.Spacing.s) {
                RemoteImage(url: model.detail?.author.avatarURL ?? note.authorAvatarURL, maxPixel: 80)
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
