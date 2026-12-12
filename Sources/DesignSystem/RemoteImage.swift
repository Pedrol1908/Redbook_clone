import SwiftUI

/// 统一图片入口：走 ImageLoader 的 downsample + 两级缓存。
struct RemoteImage: View {
    let url: URL?
    var maxPixel: CGFloat = 900
    var contentMode: ContentMode = .fill
    /// 小尺寸头像不需要转圈
    var showsProgress: Bool = true

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else if failed {
                Theme.Color.surface
                    .overlay(Image(systemName: "photo").foregroundStyle(Theme.Color.secondaryText))
            } else {
                Theme.Color.surface
                    .overlay {
                        if showsProgress {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
        .task(id: url) {
            image = nil
            guard let url else { failed = true; return }
            failed = false
            let loaded = await ImageLoader.shared.image(for: url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                image = loaded
                failed = loaded == nil
            }
        }
    }
}
