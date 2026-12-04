import Foundation
import SwiftData
import CoreGraphics

@Model
final class CachedNote {
    @Attribute(.unique) var id: String
    var title: String
    var authorName: String
    var coverURLString: String?
    var authorAvatarURLString: String?
    var aspectRatio: Double
    var likeCount: Int
    var isVideo: Bool
    var cachedAt: Date

    init(note: Note) {
        id = note.id
        title = note.title
        authorName = note.authorName
        coverURLString = note.coverURL?.absoluteString
        authorAvatarURLString = note.authorAvatarURL?.absoluteString
        aspectRatio = Double(note.aspectRatio)
        likeCount = note.likeCount
        isVideo = note.isVideo
        cachedAt = Date()
    }

    var asNote: Note {
        Note(
            id: id,
            title: title,
            authorName: authorName,
            authorAvatarURL: authorAvatarURLString.flatMap { URL(xhsSafe: $0) },
            coverURL: coverURLString.flatMap(URL.init(string:)),
            aspectRatio: CGFloat(aspectRatio),
            likeCount: likeCount,
            isVideo: isVideo
        )
    }
}

/// SwiftData 容器：磁盘（App 运行）与内存（预览/测试）两种。
final class Persistence {
    static let shared = Persistence(inMemory: false)
    static let inMemory = Persistence(inMemory: true)

    let container: ModelContainer

    init(inMemory: Bool) {
        let schema = Schema([CachedNote.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            // 容器损坏时退化为内存模式，避免启动崩溃。
            container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        }
    }
}
