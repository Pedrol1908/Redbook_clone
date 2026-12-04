import Foundation
import Observation

@Observable
final class InboxViewModel {
    var items: [NotificationItem] = []
    var isLoading = false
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
}
