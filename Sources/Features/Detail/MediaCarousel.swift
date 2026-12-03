import SwiftUI

/// 详情页顶部图集：分页 TabView + 页码指示。
struct MediaCarousel: View {
    let images: [URL]
    let fallback: URL?
    var aspectRatio: CGFloat = 0.75

    @State private var index = 0

    private var items: [URL] {
        images.isEmpty ? [fallback].compactMap { $0 } : images
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    RemoteImage(url: pair.element, maxPixel: 1400)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .tag(pair.offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .aspectRatio(aspectRatio, contentMode: .fit)
            .background(Theme.Color.surface)

            if items.count > 1 {
                Text("\(index + 1)/\(items.count)")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.35), in: Capsule())
                    .padding(.bottom, Theme.Spacing.m)
            }
        }
    }
}
