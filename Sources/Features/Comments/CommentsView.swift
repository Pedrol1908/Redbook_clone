import SwiftUI

struct CommentsView: View {
    let noteId: String

    @Environment(AppEnvironment.self) private var environment
    @State private var model = CommentsViewModel()
    @Environment(\.dismiss) private var dismiss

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
                            Task { await model.toggleLike(comment, client: environment.webClient) }
                        })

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

                            if model.expanded.contains(comment.id) {
                                VStack(alignment: .leading, spacing: 4) {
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
                    }
                    .listRowSeparator(.hidden)
                    .onAppear {
                        if comment.id == model.comments.last?.id {
                            Task { await model.loadMore(noteId: noteId, repository: environment.repository) }
                        }
                    }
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
            .task {
                await model.loadFirst(noteId: noteId, repository: environment.repository)
            }
            .refreshable {
                await model.loadFirst(noteId: noteId, repository: environment.repository)
            }
        }
    }
}
