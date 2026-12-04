import SwiftUI

/// 底部悬浮玻璃 Dock：替代系统 TabBar，浮在内容之上，内容从它背后穿过。
/// 约束（对应 Adopting Liquid Glass）：
/// 1. 只承担导航，不放内容；
/// 2. 只有一层玻璃，选中态用实底胶囊，不做玻璃叠玻璃；
/// 3. 开启「降低透明度 / 增强对比度 / 关闭玻璃效果」时整体退回不透明。
struct FloatingDock<Tab: Hashable>: View {
    struct Item: Identifiable {
        let tab: Tab
        let title: String
        let systemImage: String

        var id: Tab { tab }
    }

    @Binding var selection: Tab
    let items: [Item]

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppEnvironment.self) private var environment
    @Namespace private var pill

    private var useOpaque: Bool {
        reduceTransparency || contrast == .increased || environment.settings.prefersReducedGlass
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = selection == item.tab
                Button {
                    withAnimation(.snappy(duration: 0.25)) {
                        selection = item.tab
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 18, weight: .medium))
                            .symbolVariant(isSelected ? .fill : .none)
                            .frame(height: 22)
                        Text(item.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(isSelected ? Theme.Color.accent : Theme.Color.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(useOpaque ? Theme.Color.surface : Color.primary.opacity(0.10))
                                .matchedGeometryEffect(id: "dock.selection", in: pill)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .glassSurface(.dock)
    }
}
