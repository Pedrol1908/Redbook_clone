import SwiftUI

struct SearchView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = SearchViewModel()
    @State private var suggestionTask: Task<Void, Never>?

    /// 宽屏（iPad / 大屏 iPhone 横屏）用三列
    private var columns: Int { sizeClass == .regular ? 3 : 2 }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    searchField

                    if !model.suggestions.isEmpty && model.notes.isEmpty {
                        suggestionSection
                    }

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
            .onChange(of: model.keyword) { _, newValue in
                suggestionTask?.cancel()
                let keyword = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keyword.isEmpty else {
                    model.suggestions = []
                    return
                }
                suggestionTask = Task {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    guard !Task.isCancelled else { return }
                    await model.updateSuggestions(bridge: environment.webBridge, keyword: keyword)
                }
            }
            .onChange(of: environment.dataSourceVersion) { _, _ in
                let keyword = model.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keyword.isEmpty else { return }
                Task { await model.submit(repository: environment.repository, telemetry: environment.telemetry) }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .note(let note):
                    NoteDetailView(note: note)
                case .tag(let tag):
                    TagResultsView(keyword: tag)
                }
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

    private var suggestionSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("联想")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
            ForEach(model.suggestions, id: \.self) { item in
                Button {
                    model.keyword = item
                    model.suggestions = []
                    Task { await model.submit(repository: environment.repository, telemetry: environment.telemetry) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.Color.secondaryText)
                        Text(item)
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.Color.primaryText)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("最近搜索")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                Spacer()
                Button("清空") { model.clearHistory() }
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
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
