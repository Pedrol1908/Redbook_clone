import SwiftUI

struct CommentsView: View {
    let noteId: String

    @Environment(AppEnvironment.self) private var environment
    @State private var model = CommentsViewModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.comments) { comment in
                    CommentRow(comment: comment)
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
