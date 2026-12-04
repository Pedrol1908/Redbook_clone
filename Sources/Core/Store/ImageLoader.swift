import UIKit

/// 图片管线：downsample -> 内存缓存 -> 磁盘缓存。
/// AsyncImage 无法控制解码尺寸，瀑布流会 OOM，所以自己来。
actor ImageLoader {
    static let shared = ImageLoader()

    private let memory = NSCache<NSString, UIImage>()
    private let diskURL: URL
    private let session: URLSession

    init() {
        memory.countLimit = 200
        memory.totalCostLimit = 96 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        diskURL = caches.appendingPathComponent("RemoteImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskURL, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    func image(for url: URL, maxPixel: CGFloat) async -> UIImage? {
        let key = "\(url.absoluteString)#\(Int(maxPixel))" as NSString
        if let cached = memory.object(forKey: key) { return cached }

        let file = diskURL.appendingPathComponent(Self.hash(url.absoluteString))
        if let data = try? Data(contentsOf: file), let img = Self.downsample(data: data, maxPixel: maxPixel) {
            memory.setObject(img, forKey: key, cost: Self.cost(img))
            return img
        }

        guard let (data, _) = try? await session.data(from: url) else { return nil }
        try? data.write(to: file, options: .atomic)
        guard let img = Self.downsample(data: data, maxPixel: maxPixel) else { return nil }
        memory.setObject(img, forKey: key, cost: Self.cost(img))
        return img
    }

    /// 诊断面板用：磁盘缓存张数 / 字节数 + 内存缓存上限
    func stats() -> (diskCount: Int, memoryLimit: Int, diskBytes: Int) {
        let files = (try? FileManager.default.contentsOfDirectory(at: diskURL, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var total = 0
        for file in files {
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += size
            }
        }
        return (files.count, memory.totalCostLimit, total)
    }

    /// 清空两级缓存
    func clearDiskCache() {
        memory.removeAllObjects()
        let files = (try? FileManager.default.contentsOfDirectory(at: diskURL, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func hash(_ s: String) -> String {
        var h: UInt64 = 5381
        for b in s.utf8 { h = (h &* 33) &+ UInt64(b) }
        return String(h, radix: 16)
    }

    private static func cost(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 0 }
        return cg.bytesPerRow * cg.height
    }

    static func downsample(data: Data, maxPixel: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
