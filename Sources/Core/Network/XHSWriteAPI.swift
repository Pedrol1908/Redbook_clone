import Foundation

/// 写操作与扩展读取：只有官方网页数据源能做（要借页面的登录态与签名）。
/// 实现方式不是自己发请求（裸 fetch 会被网关拒），而是在官方页面里点它自己的按钮、填它自己的输入框。
protocol XHSWriteAPI {
    func toggleLike(noteId: String) async throws -> InteractionState
    func toggleCollect(noteId: String) async throws -> InteractionState
    func toggleFollow(userId: String) async throws -> Bool
    func postComment(noteId: String, text: String) async throws -> Bool
    func searchUsers(keyword: String) async throws -> [UserCard]
    func searchTopics(keyword: String) async throws -> [TopicItem]
    func notifications(kind: NotificationItem.Kind) async throws -> [NotificationItem]
}
