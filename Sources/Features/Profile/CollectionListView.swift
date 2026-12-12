import SwiftUI

/// 赞过 / 收藏 / 浏览历史：本地记录（官方网页版没有对应列表接口）
struct CollectionListView: View {
    let kind: InteractionLog.Kind

    @Environment(AppEnvironment.self) private var environment
    @State private var entries: [InteractionEntry] = []
    @State private var columns = 2

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                if entries.isEmpty {
                    VStack(spacing: Theme.Spacing.m) {
                        Image(systemName: "tray")
                            .font(.system(size: 32))
                            .foregroundStyle(Theme.Color.secondaryText)
                        Text(emptyText)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else {
                    WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
                        ForEach(entries) { entry in
                            NavigationLink(value: DetailRoute.note(entry.asNote)) {
                                NoteCard(note: entry.asNote)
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
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        environment.interactions.clear(kind)
                        entries = []
                        Haptics.warning()
                    }
                }
            }
        }
        .task(id: environment.account?.userId) { entries = environment.interactions.list(kind) }
        .refreshable { entries = environment.interactions.list(kind) }
    }

    private var emptyText: String {
        switch kind {
        case .liked: return "还没有赞过的笔记\n在详情页点一下爱心就会记在这里"
        case .collected: return "还没有收藏的笔记\n点一下星星就会记在这里"
        case .history: return "还没有浏览记录"
        }
    }
}
