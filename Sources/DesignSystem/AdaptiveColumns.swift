import CoreGraphics
import SwiftUI

enum AdaptiveColumns {
    /// 卡片理想宽度约 240pt：iPhone 2 列，iPad 竖屏 3 列，横屏 4~5 列
    static func count(for width: CGFloat) -> Int {
        guard width > 0 else { return 2 }
        return max(2, min(5, Int(width / 240)))
    }
}

extension View {
    /// 把可用宽度报上去（瀑布流据此算列数、详情页据此决定要不要双栏）
    func reportWidth(_ handler: @escaping (CGFloat) -> Void) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { handler(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, newValue in handler(newValue) }
            }
        )
    }
}
