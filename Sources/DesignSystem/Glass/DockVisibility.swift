import Foundation
import Observation

/// 底部 Dock 的显示/隐藏状态。
/// 向下滚动（内容上移）时收起，向上滚动或回到顶部时恢复，
/// 对应 iOS 26 系统 TabBar 的 tabBarMinimizeBehavior(.onScrollDown)。
@Observable
final class DockVisibility {
    private(set) var isHidden = false

    /// 累计位移超过这个值才切换，避免手指微抖导致 Dock 反复伸缩
    private let threshold: CGFloat = 24
    private var accumulated: CGFloat = 0

    /// 由各滚动视图的 onScrollGeometryChange 喂入 contentOffset.y
    func update(old: CGFloat, new: CGFloat) {
        guard old != new else { return }
        if new <= 0 {
            accumulated = 0
            set(false)
            return
        }
        accumulated += new - old
        if accumulated > threshold {
            accumulated = 0
            set(true)
        } else if accumulated < -threshold {
            accumulated = 0
            set(false)
        }
    }

    /// 切换 Tab 时强制恢复，避免上一个页面的滚动状态带过来
    func show() {
        accumulated = 0
        set(false)
    }

    private func set(_ hidden: Bool) {
        guard isHidden != hidden else { return }
        isHidden = hidden
    }
}
