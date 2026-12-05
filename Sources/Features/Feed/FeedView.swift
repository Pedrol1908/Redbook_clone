import SwiftUI

struct FeedView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = FeedViewModel()
    @State private var showLogin = false

    /// 按可用宽度算列数：iPhone 2 列，iPad 竖屏 3 列，横屏 4~5 列
    @State private var columns = 2
    @State private var path: [DetailRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    keywordBar
                    content
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.bottom, Theme.Spacing.xl)
            }
            .background(Theme.Color.background)
            .reportWidth { columns = AdaptiveColumns.count(for: $0) }
            .navigationTitle("发现")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .note(let note):
                    NoteDetailView(note: note).id(note.id)
                case .tag(let tag):
                    TagResultsView(keyword: tag)
                }
            }
            .refreshable {
                await model.refresh(repository: environment.repository)
            }
            .task {
                await model.load(repository: environment.repository)
            }
            .onChange(of: environment.dataSourceVersion) { _, _ in
                Task { await model.load(repository: environment.repository, force: true) }
            }
            .sheet(isPresented: $showLogin) {
                LoginView()
            }
            .overlay(alignment: .top) {
                if model.isLoading && !model.notes.isEmpty {
                    Text("正在同步最新内容…")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassSurface(.chip)
                        .padding(.top, Theme.Spacing.s)
                }
            }
        }
    }

    private var keywordBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(FeedViewModel.suggestedKeywords, id: \.self) { keyword in
                    Button {
                        Task {
                            environment.telemetry.track(
                                TrackEvent(pointId: TrackPoint.searchSubmit, moduleId: TrackModule.feed, extra: ["keyword": keyword])
                            )
                            await model.select(keyword: keyword, repository: environment.repository)
                        }
                    } label: {
                        Text(keyword)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(keyword == model.keyword ? Color.white : Theme.Color.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                keyword == model.keyword ? Theme.Color.accent : Theme.Color.surface,
                                in: Capsule(style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.notes.isEmpty {
            SkeletonFeed(columns: columns)
        } else if let errorText = model.errorText, model.notes.isEmpty {
            VStack(spacing: Theme.Spacing.m) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.Color.secondaryText)
                Text(errorText)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    Task { await model.load(repository: environment.repository, force: true) }
                }
                .buttonStyle(.borderedProminent)

                if environment.settings.useWebSource && environment.account?.isLoggedIn != true {
                    Button("登录小红书") { showLogin = true }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        } else if model.notes.isEmpty && !model.isLoading {
            Text("没有找到内容，换个关键词试试")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.top, 80)
        } else {
            WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                ForEach(model.notes) { note in
                    NavigationLink(value: DetailRoute.note(note)) {
                        NoteCard(note: note)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("note-card")
                    .onAppear {
                        environment.telemetry.track(
                            TrackEvent(pointId: TrackPoint.feedImpression, moduleId: TrackModule.feed, extra: ["note_id": note.id])
                        )
                    }
                }
            }
        }
    }
}
