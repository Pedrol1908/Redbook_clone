import SwiftUI

/// 多个玻璃元素的收敛容器。
/// iOS 26 上对应 GlassEffectContainer；当前是 Group 占位，
/// 升级路径见 Docs/liquid-glass.md（只改这一个文件）。
struct GlassGroup<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
    }
}
