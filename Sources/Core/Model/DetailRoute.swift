import Foundation

/// 详情栈里的路由：笔记 / 话题 / 用户
enum DetailRoute: Hashable {
    case note(Note)
    case tag(String)
    case user(String)
}
