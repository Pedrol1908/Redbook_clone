import Photos
import SwiftUI
import UIKit

/// 详情页顶部图集：分页 TabView + 页码指示。
/// 单张图支持双指缩放、双击放大、长按保存到相册（保存前先申请相册权限）。
struct MediaCarousel: View {
    let images: [URL]
    let fallback: URL?
    var aspectRatio: CGFloat = 0.75

    @State private var index = 0
    @State private var toastText: String?

    private var items: [URL] {
        images.isEmpty ? [fallback].compactMap { $0 } : images
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    ZoomableImage(url: pair.element) { saved in
                        withAnimation { toastText = saved ? "已保存到相册" : "未获得相册权限" }
                        Task {
                            try? await Task.sleep(nanoseconds: 1_600_000_000)
                            withAnimation { toastText = nil }
                        }
                    }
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
    /// 保存回调：true = 已保存，false = 没权限或失败
    var onSaved: (Bool) -> Void = { _ in }

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        RemoteImage(url: url, maxPixel: 1400)
            .scaleEffect(scale)
            .offset(offset)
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
            .simultaneousGesture(
                DragGesture()
                    .onChanged { value in
                        guard scale > 1 else { return }
                        offset = CGSize(
                            width: lastOffset.width + value.translation.width,
                            height: lastOffset.height + value.translation.height
                        )
                    }
                    .onEnded { _ in
                        lastOffset = offset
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
                onSaved(true)
            }
        }
    }
}
