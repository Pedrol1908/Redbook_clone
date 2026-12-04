import SwiftUI

/// 多个玻璃元素的收敛容器：iOS 26 的 GlassEffectContainer，
/// 让相邻玻璃在靠近时融合成一整块，而不是各自为政。
struct GlassGroup<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            content
        }
    }
}
