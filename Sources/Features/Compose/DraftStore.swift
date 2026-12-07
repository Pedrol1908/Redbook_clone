import Foundation

/// 发布草稿：标题、正文、话题、图片文件名（图片落在 Caches/ComposeDrafts）。
struct ComposeDraft: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String = ""
    var body: String = ""
    var tags: [String] = []
    var imageFileNames: [String] = []
    var updatedAt: Date = Date()
}

final class DraftStore {
    private let defaults: UserDefaults
    private let key = "xhs.compose.drafts"
    private let folder: URL

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = caches.appendingPathComponent("ComposeDrafts", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func list() -> [ComposeDraft] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([ComposeDraft].self, from: data) else { return [] }
        return list.sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(_ draft: ComposeDraft) {
        var list = list()
        if let index = list.firstIndex(where: { $0.id == draft.id }) {
            list[index] = draft
        } else {
            list.append(draft)
        }
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: key)
    }

    func remove(_ draft: ComposeDraft) {
        var list = list()
        list.removeAll { $0.id == draft.id }
        for name in draft.imageFileNames {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: key)
    }

    func saveImageData(_ data: Data, name: String) {
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    func loadImageData(name: String) -> Data? {
        try? Data(contentsOf: folder.appendingPathComponent(name))
    }
}
