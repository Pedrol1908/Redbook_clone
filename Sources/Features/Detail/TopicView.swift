import SwiftUI

/// 话题详情：简介、笔记数、最新 / 最热切换
struct TopicView: View {
    let keyword: String

    @Environment(AppEnvironment.self) private var environment
    @State private var model = SearchViewModel()
    @State private var sort: SearchSort = .general
    @State private var columns = 2

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                header
                sortPicker

                if model.isSearching && model.notes.isEmpty {
                    SkeletonFeed(columns: columns)
                } else if let errorText = model.errorText, model.notes.isEmpty {
                    Text(errorText)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                } else if model.notes.isEmpty {
                    Text("这个话题还没有内容")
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
        .task { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("#\(keyword)")
                .font(Theme.Typography.scaled(22, weight: .bold, relativeTo: .title2))
                .foregroundStyle(Theme.Color.primaryText)
            Text("\(model.notes.count) 篇相关笔记")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Spacing.s)
    }

    private var sortPicker: some View {
        Picker("排序", selection: $sort) {
            ForEach(SearchSort.allCases, id: \.self) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: sort) { _, _ in
            Haptics.selection()
            Task { await load() }
        }
    }

    private func load() async {
        model.useHistory(environment.searchHistory)
        model.keyword = keyword
        model.notes = []
        await model.submit(
            repository: environment.repository,
            telemetry: environment.telemetry,
            client: environment.webClient
        )
        if sort != .general {
            let filtered = try? await environment.webClient.searchFiltered(
                keyword: keyword,
                sort: sort.apiValue,
                onlyVideo: false
            )
            if let filtered, !filtered.isEmpty { model.notes = filtered }
        }
    }
}
