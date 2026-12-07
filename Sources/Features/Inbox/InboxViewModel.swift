import Foundation
import Observation

@Observable
final class InboxViewModel {
    var items: [NotificationItem] = []
    var isLoading = false
    var isLoadingMore = false
    var errorText: String?

    func load(kind: NotificationItem.Kind, client: WebViewClient) async {
        isLoading = true
        errorText = nil
        do {
            items = try await client.notifications(kind: kind)
            if items.isEmpty {
                errorText = "官方消息中心没读到内容（可能没有新消息，或页面结构变了）"
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    /// 加载更多：先把官方消息列表滚到底，再读一次，按 id 去重合并
    func loadMore(kind: NotificationItem.Kind, client: WebViewClient) async {
        guard !isLoadingMore, !items.isEmpty else { return }
        isLoadingMore = true
        await client.scrollNotifications()
        let fresh = (try? await client.notifications(kind: kind)) ?? []
        var known = Set(items.map(\.id))
        for item in fresh where !known.contains(item.id) {
            items.append(item)
            known.insert(item.id)
        }
        isLoadingMore = false
    }
}
