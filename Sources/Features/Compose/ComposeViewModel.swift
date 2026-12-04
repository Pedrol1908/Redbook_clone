import Foundation
import Observation
import UIKit

@Observable
final class ComposeViewModel {
    var title = ""
    var body = ""
    var tagsText = ""
    /// 已经压过的 JPEG（最多 1280 边长），注入官方发布页时用
    var images: [Data] = []
    var drafts: [ComposeDraft] = []
    var toastText: String?

    private let store = DraftStore()

    var tags: [String] {
        tagsText
            .split(separator: " ")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
    }

    var publishBody: String {
        let tagLine = tags.map { "#\($0)" }.joined(separator: " ")
        return tagLine.isEmpty ? body : body + "\n" + tagLine
    }

    func loadDrafts() {
        drafts = store.list()
    }

    func addImage(_ data: Data) {
        guard let image = UIImage(data: data) else { return }
        let maxSide: CGFloat = 1280
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return }
        images.append(jpeg)
    }

    func removeImage(at index: Int) {
        guard images.indices.contains(index) else { return }
        images.remove(at: index)
    }

    func saveDraft() {
        var draft = ComposeDraft()
        draft.title = title
        draft.body = body
        draft.tags = tags
        draft.imageFileNames = images.enumerated().map { index, data in
            let name = "\(draft.id.uuidString)-\(index).jpg"
            store.saveImageData(data, name: name)
            return name
        }
        draft.updatedAt = Date()
        store.save(draft)
        drafts = store.list()
        toastText = "草稿已保存"
    }

    func apply(_ draft: ComposeDraft) {
        title = draft.title
        body = draft.body
        tagsText = draft.tags.joined(separator: " ")
        images = draft.imageFileNames.compactMap { store.loadImageData(name: $0) }
        toastText = "已载入草稿"
    }

    func delete(_ draft: ComposeDraft) {
        store.remove(draft)
        drafts = store.list()
    }
}
