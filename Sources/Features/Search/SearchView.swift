import SwiftUI

struct SearchView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = SearchViewModel()

    /// 宽屏（iPad / 大屏 iPhone 横屏）用三列
    private var columns: Int { sizeClass == .regular ? 3 : 2 }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    searchField

                    if !model.history.isEmpty && model.notes.isEmpty {
                        historySection
                    }

                    if let errorText = model.errorText {
                        Text(errorText)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                            .padding(.vertical, Theme.Spacing.m)
                    }

                    if !model.notes.isEmpty {
                        WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                            ForEach(model.notes) { note in
                                NavigationLink(value: note) {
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
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Note.self) { note in
                NoteDetailView(note: note)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.Color.secondaryText)
            TextField("搜笔记、用户、话题", text: $model.keyword)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    Task { await model.submit(repository: environment.repository, telemetry: environment.telemetry) }
                }
            if !model.keyword.isEmpty {
                Button {
                    model.keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Color.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, 10)
        .glassSurface(.chip)
        .padding(.top, Theme.Spacing.s)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("最近搜索")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
            FlowRow(spacing: Theme.Spacing.s) {
                ForEach(model.history, id: \.self) { item in
                    Button {
                        model.keyword = item
                        Task { await model.submit(repository: environment.repository, telemetry: environment.telemetry) }
                    } label: {
                        Text(item)
                            .font(Theme.Typography.meta)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Theme.Color.surface, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
