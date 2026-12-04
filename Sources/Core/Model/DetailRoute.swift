import Foundation

/// 导航路由：笔记详情 / 话题聚合
enum DetailRoute: Hashable {
    case note(Note)
    case tag(String)
}
