import SwiftUI

struct SearchView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = SearchViewModel()
    @State private var suggestionTask: Task<Void, Never>?
    @State private var columns = 2
    @State private var loginMode: LoginView.Mode?
    @Environment(\.dismiss) private var dismiss

    private var hasResults: Bool { !model.notes.isEmpty || !model.users.isEmpty }
    private var hasAccount: Bool { environment.account?.isLoggedIn == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    searchField
                    scopePicker
                    if model.scope == .notes { filterBar }

                    if !model.suggestions.isEmpty && !hasResults {
                        suggestionSection
                    }

                    if !model.hotWords.isEmpty && !hasResults && !model.isSearching {
                        hotSection
                    }

                    if !model.history.isEmpty && !hasResults && !model.isSearching {
                        historySection
                    }

                    if let errorText = model.errorText {
                        Text(errorText)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                            .padding(.vertical, Theme.Spacing.m)
                        if model.requiresLogin {
                            Button(hasAccount ? "重新登录" : "登录小红书") {
                                loginMode = hasAccount ? .reauthenticate : .signIn
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if model.searchUnavailable, let url = URL.xhsOfficialSearch(keyword: model.keyword) {
                            HStack {
                                if !model.requiresLogin {
                                    Button("重试站内搜索") { Task { await submit() } }
                                }
                                Link("在小红书搜索", destination: url)
                            }
                            .buttonStyle(.bordered)
                        }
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
                guard environment.kernel.kind == .web else {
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
                Task { await submit() }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .note(let note):
                    NoteDetailView(note: note).id(note.id)
                case .tag(let tag):
                    TopicView(keyword: tag)
                case .user(let userId):
                    UserProfileView(userId: userId)
                }
            }
            .sheet(item: $loginMode) { LoginView(mode: $0) }
            .task(id: environment.account?.userId) {
                model.useHistory(environment.searchHistory)
                await model.loadHotWords(client: environment.kernel.kind == .web ? environment.webClient : nil)
            }
        }
    }

    private func submit() async {
        let repository = environment.repository
        await model.submit(
            repository: repository,
            telemetry: environment.telemetry,
            client: environment.kernel.kind == .web ? environment.webClient : nil
        )
        if model.requiresLogin, !Task.isCancelled {
            environment.markBrowseSessionNeedsLogin(repository: repository)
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
                .onSubmit { Task { await submit() } }
            if !model.keyword.isEmpty {
                Button {
                    model.keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Color.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索框")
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
            Haptics.selection()
            let keyword = model.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { return }
            Task { await submit() }
        }
    }

    private var filterBar: some View {
        HStack(spacing: Theme.Spacing.s) {
            Picker("排序", selection: $model.sort) {
                ForEach(SearchSort.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: model.sort) { _, _ in
                Haptics.selection()
                let keyword = model.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keyword.isEmpty else { return }
                Task { await submit() }
            }

            Menu {
                ForEach(MediaFilter.allCases, id: \.self) { item in
                    Button {
                        model.media = item
                        Haptics.selection()
                        let keyword = model.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !keyword.isEmpty else { return }
                        Task { await submit() }
                    } label: {
                        if model.media == item {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "line.3.horizontal.decrease")
                    Text(model.media.title)
                }
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.Color.surface, in: Capsule())
            }
            .accessibilityLabel("内容类型")
        }
    }

    private var hotSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("热搜")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
            FlowRow(spacing: Theme.Spacing.s) {
                ForEach(Array(model.hotWords.enumerated()), id: \.offset) { pair in
                    Button {
                        model.keyword = pair.element
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(pair.offset + 1)")
                                .font(Theme.Typography.meta)
                                .foregroundStyle(pair.offset < 3 ? Theme.Color.accent : Theme.Color.secondaryText)
                            Text(pair.element)
                                .font(Theme.Typography.meta)
                                .foregroundStyle(Theme.Color.primaryText)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Theme.Color.surface, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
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
                    Task { await submit() }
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
                Button("清空") {
                    model.clearHistory()
                    Haptics.warning()
                }
                .font(Theme.Typography.meta)
            }
            FlowRow(spacing: Theme.Spacing.s) {
                ForEach(model.history, id: \.self) { item in
                    HStack(spacing: 4) {
                        Button {
                            model.keyword = item
                            Task { await submit() }
                        } label: {
                            Text(item)
                                .font(Theme.Typography.meta)
                        }
                        .buttonStyle(.plain)

                        Button {
                            model.removeHistory(item)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.Color.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除历史 \(item)")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Theme.Color.surface, in: Capsule(style: .continuous))
                }
            }
        }
    }

    private var userSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("用户")
                .font(Theme.Typography.scaled(15, weight: .semibold, relativeTo: .headline))
                .foregroundStyle(Theme.Color.primaryText)

            ForEach(model.users) { user in
                NavigationLink(value: DetailRoute.user(user.id)) {
                    HStack(spacing: Theme.Spacing.m) {
                        RemoteImage(url: user.avatarURL, maxPixel: 120, showsProgress: false)
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text(user.nickname)
                                .font(Theme.Typography.scaled(15, weight: .medium, relativeTo: .subheadline))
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
                .font(Theme.Typography.scaled(15, weight: .semibold, relativeTo: .headline))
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
