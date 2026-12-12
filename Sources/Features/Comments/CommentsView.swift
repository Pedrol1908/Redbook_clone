import SwiftUI

struct CommentsView: View {
    let noteId: String
    var isFromPublicFeed = false

    @Environment(AppEnvironment.self) private var environment
    @State private var model = CommentsViewModel()
    @State private var showLogin = false
    @Environment(\.dismiss) private var dismiss

    private var repository: NoteRepository {
        environment.noteRepository(isFromPublicFeed: isFromPublicFeed)
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("排序", selection: $model.sort) {
                    ForEach(CommentSort.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                .onChange(of: model.sort) { _, _ in Haptics.selection() }

                ForEach(model.sorted) { comment in
                    VStack(alignment: .leading, spacing: 6) {
                        CommentRow(comment: comment, isLiked: comment.isLiked, onLike: {
                            guard environment.account != nil else { showLogin = true; return }
                            Task { await model.toggleLike(comment, noteId: noteId, client: environment.webClient) }
                        })

                        HStack(spacing: Theme.Spacing.m) {
                            Button("回复") {
                                if environment.account == nil { showLogin = true }
                                else { model.beginReply(comment) }
                            }
                                .font(Theme.Typography.meta)
                                .foregroundStyle(Theme.Color.secondaryText)
                                .buttonStyle(.plain)

                            if !comment.replies.isEmpty {
                                Button {
                                    model.toggleExpand(comment.id)
                                } label: {
                                    Text(model.expanded.contains(comment.id)
                                         ? "收起回复"
                                         : "查看 \(comment.replies.count) 条回复")
                                        .font(Theme.Typography.meta)
                                        .foregroundStyle(Theme.Color.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.leading, 34)

                        if model.expanded.contains(comment.id) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(comment.replies) { reply in
                                    HStack(alignment: .top, spacing: 6) {
                                        RemoteImage(url: reply.author.avatarURL, maxPixel: 64, showsProgress: false)
                                            .frame(width: 20, height: 20)
                                            .clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(reply.author.name)
                                                .font(Theme.Typography.meta)
                                                .foregroundStyle(Theme.Color.secondaryText)
                                            Text(reply.text)
                                                .font(Theme.Typography.cardTitle)
                                                .foregroundStyle(Theme.Color.primaryText)
                                        }
                                    }
                                }
                            }
                            .padding(.leading, 34)
                        }
                    }
                    .listRowSeparator(.hidden)
                }

                if model.hasMore && !model.isLoading {
                    Button("加载更多评论") {
                        Task { await model.loadMore(noteId: noteId, repository: repository) }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .onScrollVisibilityChange(threshold: 0.7) { visible in
                        if visible, model.errorText == nil {
                            Task { await model.loadMore(noteId: noteId, repository: repository) }
                        }
                    }
                } else if model.comments.isEmpty && !model.isLoading && model.errorText == nil {
                    ContentUnavailableView("还没有评论", systemImage: "bubble.left.and.bubble.right")
                        .listRowSeparator(.hidden)
                }

                if model.isLoading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .listRowSeparator(.hidden)
                }

                if let errorText = model.errorText {
                    Text(errorText)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .navigationTitle("评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let target = model.replyingTo {
                    replyBar(target)
                }
            }
            .sheet(isPresented: $showLogin) { LoginView() }
            .task {
                await model.loadFirst(noteId: noteId, repository: repository)
            }
            .refreshable {
                await model.loadFirst(noteId: noteId, repository: repository)
            }
        }
    }

    private func replyBar(_ target: Comment) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("回复 @\(target.author.name)")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                TextField("写回复…", text: $model.replyText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
            }
            Button {
                Task { await model.sendReply(noteId: noteId, repository: repository, client: environment.webClient) }
            } label: {
                if model.isSendingReply {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "paperplane.fill")
                        .foregroundStyle(Theme.Color.accent)
                }
            }
            .buttonStyle(.plain)
            .disabled(model.replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isSendingReply)

            Button {
                model.cancelReply()
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(Theme.Color.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消回复")
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .background(.thinMaterial)
    }
}
