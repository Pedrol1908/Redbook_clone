import SwiftUI

/// 玻璃层唯一入口。
/// 设计约束（对应 Adopting Liquid Glass）：
/// 1. 只用于导航层与浮层，内容卡片一律实底；
/// 2. 不叠加玻璃（glass on glass）；
/// 3. iOS 26 之前用 Material 等价降级；
/// 4. 开启「降低透明度」或「增强对比度」时自动退回不透明。
enum GlassRole: Equatable {
    case navigation
    case floatingBar
    case chip
    /// 底部悬浮 Dock：胶囊形，高光描边更强、投影更深，和滚动内容拉开层次。
    case dock
}

struct GlassBackground: ViewModifier {
    let role: GlassRole

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppEnvironment.self) private var environment

    private var useOpaque: Bool {
        reduceTransparency || contrast == .increased || environment.settings.prefersReducedGlass
    }

    private var shape: AnyShape {
        switch role {
        case .navigation:
            return AnyShape(Rectangle())
        case .floatingBar:
            return AnyShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        case .chip:
            return AnyShape(Capsule(style: .continuous))
        case .dock:
            return AnyShape(Capsule(style: .continuous))
        }
    }

    func body(content: Content) -> some View {
        if useOpaque {
            content
                .background(Theme.Color.surface, in: shape)
                .overlay(shape.stroke(Theme.Color.separator.opacity(0.6), lineWidth: 0.5))
        } else if role == .dock {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.65),
                                Color.white.opacity(0.10),
                                Color.white.opacity(0.35)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(color: Color.black.opacity(0.20), radius: 20, x: 0, y: 10)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.08), radius: 12, y: 4)
        }
    }
}

extension View {
    /// 用法：view.glassSurface(.floatingBar)
    func glassSurface(_ role: GlassRole = .floatingBar) -> some View {
        modifier(GlassBackground(role: role))
    }
}
