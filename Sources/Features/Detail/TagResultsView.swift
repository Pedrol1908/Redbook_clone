import SwiftUI

/// 话题聚合页：详情页点 #话题 进来
struct TagResultsView: View {
    let keyword: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = SearchViewModel()

    @State private var columns = 2

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text("#\(keyword)")
                    .font(Theme.Typography.title)
                    .padding(.top, Theme.Spacing.s)

                if model.isSearching && model.notes.isEmpty {
                    SkeletonFeed(columns: columns)
                } else if let errorText = model.errorText, model.notes.isEmpty {
                    Text(errorText)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                } else if model.notes.isEmpty {
                    Text("没有找到相关内容")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                } else {
                    WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                        ForEach(model.notes) { note in
                            NavigationLink(value: DetailRoute.note(note)) {
                                NoteCard(note: note)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(Theme.Color.background)
        .reportWidth { columns = AdaptiveColumns.count(for: $0) }
        .navigationTitle("#\(keyword)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task {
            model.keyword = keyword
            await model.submit(repository: environment.repository, telemetry: environment.telemetry)
        }
    }
}
