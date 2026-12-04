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

    /// 底部悬浮 Dock 的尺寸约定：内容与浮层按 bottomInset 让位。
    enum Dock {
        /// Dock 胶囊本体高度
        static let height: CGFloat = 64
        /// 内容与浮层需要让出的底部空间（胶囊 + 悬浮间距）
        static let bottomInset: CGFloat = 84
    }

    enum Typography {
        static let title = Font.system(size: 20, weight: .semibold)
        static let cardTitle = Font.system(size: 14, weight: .regular)
        static let meta = Font.system(size: 12, weight: .regular)
        static let body = Font.system(size: 15, weight: .regular)
    }
}
