import SwiftUI
import UIKit

enum Theme {
    enum Color {
        static let accent = SwiftUI.Color(red: 0.98, green: 0.17, blue: 0.26)
        static let background = SwiftUI.Color(.systemGroupedBackground)
        static let surface = SwiftUI.Color(.secondarySystemGroupedBackground)
        static let primaryText = SwiftUI.Color(.label)
        static let secondaryText = SwiftUI.Color(.secondaryLabel)
        static let tertiaryText = SwiftUI.Color(.tertiaryLabel)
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

    /// 全部走 UIFontMetrics：系统调大字体时正文会跟着放大，不再是一堆死字号。
    enum Typography {
        static let title = scaled(20, weight: .semibold, relativeTo: .title3)
        static let cardTitle = scaled(14, relativeTo: .subheadline)
        static let meta = scaled(12, relativeTo: .caption1)
        static let body = scaled(15, relativeTo: .body)

        static func scaled(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: UIFont.TextStyle = .body) -> Font {
            let base = UIFont.systemFont(ofSize: size, weight: uiWeight(weight))
            return Font(UIFontMetrics(forTextStyle: style).scaledFont(for: base))
        }

        private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
            switch weight {
            case .ultraLight: return .ultraLight
            case .thin: return .thin
            case .light: return .light
            case .medium: return .medium
            case .semibold: return .semibold
            case .bold: return .bold
            case .heavy: return .heavy
            case .black: return .black
            default: return .regular
            }
        }
    }
}

extension View {
    /// 可缩放字号：正文类文字统一用它，别再写死 .system(size:)
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: UIFont.TextStyle = .body) -> some View {
        font(Theme.Typography.scaled(size, weight: weight, relativeTo: style))
    }
}
