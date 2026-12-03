import Foundation
import Observation

/// 埋点字段对齐逆向树里的 tracker.json：point_id / module_id / target_type / action。
/// 将来换数据源或接自家后台，只需要换 sink。
struct TrackEvent {
    let pointId: Int
    let moduleId: Int
    let targetType: Int
    let action: Int
    let extra: [String: String]

    init(pointId: Int, moduleId: Int, targetType: Int = 1, action: Int = 1, extra: [String: String] = [:]) {
        self.pointId = pointId
        self.moduleId = moduleId
        self.targetType = targetType
        self.action = action
        self.extra = extra
    }
}

/// 模块号沿用逆向分析出的分区习惯，方便和设计稿/看板对齐。
enum TrackModule {
    static let feed = 43590
    static let search = 43591
    static let detail = 43592
    static let comments = 43593
}

enum TrackPoint {
    static let feedImpression = 75396
    static let feedTap = 75397
    static let searchSubmit = 75410
    static let detailOpen = 75420
    static let commentSend = 75430
}

@Observable
final class Telemetry {
    private let settings: AppSettings
    private(set) var recent: [TrackEvent] = []

    init(settings: AppSettings) {
        self.settings = settings
    }

    func track(_ event: TrackEvent) {
        recent.append(event)
        if recent.count > 200 { recent.removeFirst(recent.count - 200) }
        #if DEBUG
        print("[track] point=\(event.pointId) module=\(event.moduleId) action=\(event.action) \(event.extra)")
        #endif
    }
}
