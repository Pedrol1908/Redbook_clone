import SwiftUI

struct FeedView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = FeedViewModel()
    @State private var path: [Note] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    keywordBar
                    content
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.bottom, Theme.Dock.contentInset)
            }
            .background(Theme.Color.background)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { oldValue, newValue in
                environment.dock.update(old: oldValue, new: newValue)
            }
            .navigationTitle("发现")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationDestination(for: Note.self) { note in
                NoteDetailView(note: note)
            }
            .refreshable {
                await model.load(repository: environment.repository, force: true)
            }
            .task {
                await model.load(repository: environment.repository)
            }
            .overlay(alignment: .bottom) {
                if model.isLoading && model.notes.isEmpty {
                    ProgressView().padding(.bottom, 40)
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
        if let errorText = model.errorText, model.notes.isEmpty {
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
            WaterfallLayout(columns: 2, spacing: Theme.Spacing.s) {
                ForEach(model.notes) { note in
                    NavigationLink(value: note) {
                        NoteCard(note: note)
                    }
                    .buttonStyle(.plain)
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
