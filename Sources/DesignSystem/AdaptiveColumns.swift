import CoreGraphics
import SwiftUI

enum AdaptiveColumns {
    /// 卡片理想宽度约 240pt：iPhone 2 列，iPad 竖屏 3 列，横屏 4~5 列
    static func count(for width: CGFloat) -> Int {
        guard width > 0 else { return 2 }
        return max(2, min(5, Int(width / 240)))
    }
}

private struct WidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// 把可用宽度报上去（瀑布流据此算列数）。
    /// 用 PreferenceKey + onPreferenceChange：在布局结束后才回调，不在布局过程中改状态。
    func reportWidth(_ handler: @escaping (CGFloat) -> Void) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: WidthPreferenceKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(WidthPreferenceKey.self) { newValue in
            guard newValue > 0 else { return }
            handler(newValue)
        }
    }
}
