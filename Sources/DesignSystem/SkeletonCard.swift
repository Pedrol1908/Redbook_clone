import SwiftUI

/// 首屏骨架卡片：等官方页面把数据拉回来时占位，避免空白。
struct SkeletonCard: View {
    var height: CGFloat = 180

    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Color(.systemGray5))
                .frame(height: height)
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.systemGray5))
                .frame(width: 120, height: 12)
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.systemGray5))
                .frame(width: 80, height: 10)
        }
        .opacity(pulse ? 0.5 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
    }
}

/// 骨架瀑布流
struct SkeletonFeed: View {
    var columns: Int = 2

    private let heights: [CGFloat] = [200, 150, 230, 170, 210, 160]

    var body: some View {
        WaterfallLayout(columns: columns, spacing: Theme.Spacing.s) {
            ForEach(heights.indices, id: \.self) { index in
                SkeletonCard(height: heights[index])
            }
        }
    }
}
