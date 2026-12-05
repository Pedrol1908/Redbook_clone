import SwiftUI
import UIKit

/// 全屏图片查看器：横向翻页、双击缩放、下滑关闭。
struct ImageGalleryView: View {
    let images: [URL]
    @State var index: Int

    @Environment(\.dismiss) private var dismiss
    @State private var dragOffset: CGFloat = 0
    @State private var isZoomed = false
    @State private var currentID: Int?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(images.enumerated()), id: \.offset) { pair in
                        ZoomableImage(url: pair.element, isZoomed: $isZoomed) { _ in }
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(pair.offset)
                    }
                }
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $currentID)
            .scrollDisabled(isZoomed)
            .offset(y: dragOffset)
            .opacity(1 - min(abs(dragOffset) / 400, 0.6))
            .gesture(
                DragGesture()
                    .onChanged { value in
                        guard !isZoomed, abs(value.translation.height) > abs(value.translation.width) else { return }
                        dragOffset = value.translation.height
                    }
                    .onEnded { value in
                        if abs(value.translation.height) > 120 {
                            dismiss()
                        } else {
                            withAnimation(.snappy) { dragOffset = 0 }
                        }
                    }
            )

            HStack(spacing: Theme.Spacing.m) {
                Text("\((currentID ?? index) + 1) / \(images.count)")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.white)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.top, Theme.Spacing.l)
        }
        .onAppear { currentID = index }
        .statusBarHidden()
    }
}
