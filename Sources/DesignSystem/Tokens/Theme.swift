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

    enum Typography {
        static let title = Font.system(size: 20, weight: .semibold)
        static let cardTitle = Font.system(size: 14, weight: .regular)
        static let meta = Font.system(size: 12, weight: .regular)
        static let body = Font.system(size: 15, weight: .regular)
    }
}
