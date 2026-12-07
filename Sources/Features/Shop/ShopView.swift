import SwiftUI

/// 「购物」：官方没有开放商城的网页接口，这里按「好物」关键词取官方笔记，
/// 保持和首页一样的瀑布流观感，不做假数据。
struct ShopView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var notes: [Note] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var columns = 2
    @State private var path: [DetailRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if isLoading && notes.isEmpty {
                    SkeletonFeed(columns: columns)
                        .padding(.horizontal, Theme.Spacing.m)
                        .padding(.top, Theme.Spacing.m)
                } else if notes.isEmpty {
                    VStack(spacing: Theme.Spacing.m) {
                        Image(systemName: "bag")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.Color.secondaryText)
                        Text(errorText ?? "还没有读到好物内容")
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                        Button("重试") { Task { await load(force: true) } }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else {
                    WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                        ForEach(notes) { note in
                            NavigationLink(value: DetailRoute.note(note)) {
                                NoteCard(note: note)
                            }
                            .buttonStyle(.plain)
                            .id(note.id)
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.top, Theme.Spacing.m)
                    .padding(.bottom, 120)
                }
            }
            .background { AppBackdrop() }
            .reportWidth { columns = AdaptiveColumns.count(for: $0) }
            .navigationTitle("购物")
            .navigationBarTitleDisplayMode(.inline)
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
            .refreshable { await load(force: true) }
            .task { await load(force: false) }
        }
    }

    private func load(force: Bool) async {
        if isLoading { return }
        if !force && !notes.isEmpty { return }
        isLoading = true
        errorText = nil
        do {
            let result = try await environment.repository.search(keyword: "好物", page: 1)
            notes = result
            if result.isEmpty { errorText = "官方没有返回好物内容" }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "读取失败"
        }
        isLoading = false
    }
}
