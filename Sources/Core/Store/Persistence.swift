import Foundation

// 这里原本是 SwiftData 的 CachedNote / Persistence。
//
// 已经整层删掉，原因是它只服务于一个「首页缓存」的展示需求，却把
// ModelContainer 的打开、schema 迁移和一次 try! 兜底全部放进了 App.init 的同步路径里。
// 真机上只要 store 损坏或迁移失败，就是启动即崩，而界面上根本看不出是哪一层。
//
// 现在缓存退化成 NoteRepository 里的一个内存数组（进程内有效），
// 启动路径上不再有任何数据库文件读写。
enum PersistenceLayer {
    /// 仅用于诊断面板展示「缓存层」状态
    static let description = "内存缓存（SwiftData 已移除）"
}
