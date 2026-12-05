import Photos
import SwiftUI
import UIKit

/// 详情页顶部图集：横向分页 ScrollView + 页码指示 + 全屏入口。
/// 单张图支持双指缩放、双击放大、长按保存到相册。
///
/// 分页故意不用 TabView(.page)：它的内部滚动视图会吃掉左边缘手势，
/// 详情页就左滑不回去了；换成 ScrollView + scrollTargetBehavior(.paging) 后，
/// 停在第一张时系统左滑返回可以正常触发。
struct MediaCarousel: View {
    let images: [URL]
    let fallback: URL?
    var aspectRatio: CGFloat = 0.75

    @State private var currentID: Int?
    @State private var isZoomed = false
    @State private var toastText: String?
    @State private var showGallery = false
    @State private var galleryIndex = 0

    private var items: [URL] {
        images.isEmpty ? [fallback].compactMap { $0 } : images
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { pair in
                        ZoomableImage(url: pair.element, isZoomed: $isZoomed) { saved in
                            withAnimation { toastText = saved ? "已保存到相册" : "未获得相册权限" }
                            Task {
                                try? await Task.sleep(nanoseconds: 1_600_000_000)
                                withAnimation { toastText = nil }
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .aspectRatio(aspectRatio, contentMode: .fit)
                        .clipped()
                        .id(pair.offset)
                    }
                }
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $currentID)
            .scrollDisabled(isZoomed)
            .background(Theme.Color.surface)

            HStack {
                if items.count > 1 {
                    Text("\((currentID ?? 0) + 1)/\(items.count)")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: Capsule())
                }
                Spacer()
                Button {
                    galleryIndex = currentID ?? 0
                    showGallery = true
                    Haptics.tap()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .accessibilityLabel("全屏查看图片")
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.bottom, Theme.Spacing.m)
        }
        .onAppear {
            if currentID == nil { currentID = 0 }
        }
        .fullScreenCover(isPresented: $showGallery) {
            ImageGalleryView(images: items, index: galleryIndex)
        }
        .overlay(alignment: .top) {
            if let toastText {
                Text(toastText)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.top, Theme.Spacing.m)
            }
        }
    }
}

/// 单张图片：双指缩放、双击放大、长按保存
struct ZoomableImage: View {
    let url: URL?
    /// 是否处于放大状态：外层分页据此关掉横向滚动，避免和拖拽手势打架
    @Binding var isZoomed: Bool
    /// 保存回调：true = 已保存，false = 没权限或失败
    var onSaved: (Bool) -> Void = { _ in }

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        content
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = max(1, min(4, lastScale * value))
                    }
                    .onEnded { _ in
                        lastScale = scale
                        if scale <= 1 {
                            withAnimation(.snappy) {
                                scale = 1
                                offset = .zero
                                lastOffset = .zero
                            }
                            lastScale = 1
                        }
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappy) {
                    if scale > 1 {
                        scale = 1
                        lastScale = 1
                        offset = .zero
                        lastOffset = .zero
                    } else {
                        scale = 2
                        lastScale = 2
                    }
                }
            }
            .onLongPressGesture(minimumDuration: 0.6) {
                save()
            }
            .onChange(of: scale) { _, newValue in
                isZoomed = newValue > 1
            }
    }

    /// 只有放大之后才挂拖拽手势：scale == 1 时不拦截左边缘的返回手势。
    @ViewBuilder
    private var content: some View {
        let base = RemoteImage(url: url, maxPixel: 1600)
            .scaleEffect(scale)
            .offset(offset)

        if scale > 1 {
            base.gesture(
                DragGesture()
                    .onChanged { value in
                        offset = CGSize(
                            width: lastOffset.width + value.translation.width,
                            height: lastOffset.height + value.translation.height
                        )
                    }
                    .onEnded { _ in
                        lastOffset = offset
                    }
            )
        } else {
            base
        }
    }

    private func save() {
        guard let url else {
            onSaved(false)
            return
        }
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                await MainActor.run { onSaved(false) }
                return
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else {
                await MainActor.run { onSaved(false) }
                return
            }
            await MainActor.run {
                UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                Haptics.success()
                onSaved(true)
            }
        }
    }
}
