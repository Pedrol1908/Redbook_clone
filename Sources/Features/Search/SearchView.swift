import SwiftUI

struct SearchView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = SearchViewModel()
    @State private var suggestionTask: Task<Void, Never>?

    /// 按可用宽度算列数：iPhone 2 列，iPad 竖屏 3 列，横屏 4~5 列
    @State private var columns = 2

    private var hasResults: Bool { !model.notes.isEmpty || !model.users.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    searchField
                    scopePicker

                    if !model.suggestions.isEmpty && !hasResults {
                        suggestionSection
                    }

                    if !model.history.isEmpty && !hasResults && !model.isSearching {
                        historySection
                    }

                    if let errorText = model.errorText {
                        Text(errorText)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                            .padding(.vertical, Theme.Spacing.m)
                    }

                    if model.isSearching && !hasResults {
                        SkeletonFeed(columns: columns)
                    }

                    if !model.users.isEmpty { userSection }
                    if !model.topics.isEmpty { topicSection }
                    if !model.notes.isEmpty { notesSection }
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.bottom, Theme.Spacing.xl)
            }
            .background(Theme.Color.background)
            .reportWidth { columns = AdaptiveColumns.count(for: $0) }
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
                Task {
                    await model.submit(
                        repository: environment.repository,
                        telemetry: environment.telemetry,
                        client: environment.webClient
                    )
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .note(let note):
                    NoteDetailView(note: note).id(note.id)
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
                    Task {
                        await model.submit(
                            repository: environment.repository,
                            telemetry: environment.telemetry,
                            client: environment.webClient
                        )
                    }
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

    private var scopePicker: some View {
        Picker("范围", selection: $model.scope) {
            ForEach(SearchScope.allCases, id: \.self) { scope in
                Text(scope.title).tag(scope)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: model.scope) { _, _ in
            let keyword = model.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { return }
            Task {
                await model.submit(
                    repository: environment.repository,
                    telemetry: environment.telemetry,
                    client: environment.webClient
                )
            }
        }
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
                    Task {
                        await model.submit(
                            repository: environment.repository,
                            telemetry: environment.telemetry,
                            client: environment.webClient
                        )
                    }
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
            }
            FlowRow(spacing: Theme.Spacing.s) {
                ForEach(model.history, id: \.self) { item in
                    Button {
                        model.keyword = item
                        Task {
                            await model.submit(
                                repository: environment.repository,
                                telemetry: environment.telemetry,
                                client: environment.webClient
                            )
                        }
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

    private var userSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("用户")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Color.primaryText)

            ForEach(model.users) { user in
                NavigationLink {
                    UserProfileView(userId: user.id)
                } label: {
                    HStack(spacing: Theme.Spacing.m) {
                        RemoteImage(url: user.avatarURL, maxPixel: 120, showsProgress: false)
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text(user.nickname)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.Color.primaryText)
                            if !user.desc.isEmpty {
                                Text(user.desc)
                                    .font(Theme.Typography.meta)
                                    .foregroundStyle(Theme.Color.secondaryText)
                                    .lineLimit(2)
                            }
                            HStack(spacing: Theme.Spacing.m) {
                                if user.fans > 0 {
                                    Text("粉丝 \(NoteCard.likeText(user.fans))")
                                }
                                if !user.redId.isEmpty {
                                    Text("小红书号 \(user.redId)")
                                }
                            }
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                        }

                        Spacer(minLength: 0)

                        if user.isFollowed {
                            Text("已关注")
                                .font(Theme.Typography.meta)
                                .foregroundStyle(Theme.Color.secondaryText)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var topicSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("相关话题")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Color.primaryText)

            FlowRow(spacing: Theme.Spacing.s) {
                ForEach(model.topics) { topic in
                    NavigationLink(value: DetailRoute.tag(topic.name)) {
                        HStack(spacing: 4) {
                            Text("#\(topic.name)")
                                .font(Theme.Typography.meta)
                            if topic.noteCount > 1 {
                                Text("\(topic.noteCount)")
                                    .font(Theme.Typography.meta)
                                    .foregroundStyle(Theme.Color.secondaryText)
                            }
                        }
                        .foregroundStyle(Theme.Color.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Theme.Color.surface, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var notesSection: some View {
        WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
            ForEach(model.notes) { note in
                NavigationLink(value: DetailRoute.note(note)) {
                    NoteCard(note: note)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("note-card")
            }
        }
    }
}
