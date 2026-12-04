import SwiftUI

enum Theme {
    enum Color {
        static let accent = SwiftUI.Color(red: 0.98, green: 0.17, blue: 0.26)
        static let background = SwiftUI.Color(.systemGroupedBackground)
        static let surface = SwiftUI.Color(.secondarySystemGroupedBackground)
        static let primaryText = SwiftUI.Color(.label)
        static let secondaryText = SwiftUI.Color(.secondaryLabel)
        static let separator = SwiftUI.Color(.separator)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let card: CGFloat = 12
        static let chip: CGFloat = 999
        static let panel: CGFloat = 20
    }

    /// 底部悬浮 Dock 的尺寸约定。
    /// 位置一律从「屏幕底边」量，不依赖安全区——系统 TabBar 隐藏后残留的布局偏移会把手感带偏。
    enum Dock {
        /// Dock 胶囊本体高度
        static let height: CGFloat = 64
        /// 胶囊底边到屏幕底边的距离（贴在 Home 指示条上方）
        static let bottomOffset: CGFloat = 24
        /// 胶囊顶边到屏幕底边的距离
        static var topFromScreenBottom: CGFloat { height + bottomOffset }
        /// 浮层（详情页操作条）底边到屏幕底边的距离：Dock 顶边之上 12pt
        static var overlayBottom: CGFloat { topFromScreenBottom + 12 }
        /// 滚动内容底部留白（相对各自安全区；无 Home 指示条的机型也够用）
        static let contentInset: CGFloat = 96
        /// 详情页滚动内容底部留白（还要让出操作条）
        static let detailContentInset: CGFloat = 134
    }

    enum Typography {
        static let title = Font.system(size: 20, weight: .semibold)
        static let cardTitle = Font.system(size: 14, weight: .regular)
        static let meta = Font.system(size: 12, weight: .regular)
        static let body = Font.system(size: 15, weight: .regular)
    }
}
