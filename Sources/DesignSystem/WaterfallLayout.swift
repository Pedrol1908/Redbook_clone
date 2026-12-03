import SwiftUI

/// 双列不等高瀑布流。
/// 不能直接用 LazyVGrid：XHS 的排布是「插入当前最矮的列」，
/// 用 Layout 协议自己算，滚动时才不会跳。
struct WaterfallLayout: Layout {
    var columns: Int = 2
    var spacing: CGFloat = 8

    struct Cache {
        var frames: [CGRect] = []
        var totalHeight: CGFloat = 0
        var width: CGFloat = 0
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? 0
        guard width > 0, !subviews.isEmpty else { return .zero }
        layout(width: width, subviews: subviews, cache: &cache)
        return CGSize(width: width, height: cache.totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        if cache.width != bounds.width || cache.frames.count != subviews.count {
            layout(width: bounds.width, subviews: subviews, cache: &cache)
        }
        for (index, subview) in subviews.enumerated() where index < cache.frames.count {
            let frame = cache.frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func layout(width: CGFloat, subviews: Subviews, cache: inout Cache) {
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var heights = Array(repeating: CGFloat.zero, count: columns)
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)

        for subview in subviews {
            let measured = subview.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
            let column = heights.enumerated().min { $0.element < $1.element }?.offset ?? 0
            let origin = CGPoint(x: CGFloat(column) * (columnWidth + spacing), y: heights[column])
            frames.append(CGRect(origin: origin, size: CGSize(width: columnWidth, height: measured.height)))
            heights[column] = heights[column] + measured.height + spacing
        }

        cache.frames = frames
        cache.totalHeight = (heights.max() ?? 0) - spacing
        cache.width = width
    }
}
