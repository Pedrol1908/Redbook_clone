import Foundation
import Observation

@MainActor
@Observable
final class ProfileTimeline {
    var section: ProfileSection = .note
    private(set) var details: XHSAccount?
    private(set) var notes: [Note] = []
    private(set) var isLoading = false
    private(set) var showingLocal = false
    private(set) var message: String?
    @ObservationIgnored private var revision = UUID()

    func load(userID: String, environment: AppEnvironment) async {
        let id = UUID()
        revision = id
        let requested = section
        let bridge = environment.webBridge
        let own = userID == environment.account?.userId
        isLoading = true
        notes = []
        showingLocal = false
        message = nil
        defer { if revision == id { isLoading = false } }
        func stillCurrent() -> Bool {
            !Task.isCancelled && id == revision && requested == section && environment.webBridge === bridge
        }
        func unavailable(_ reason: String) {
            guard stillCurrent() else { return }
            if own, userID == environment.account?.userId, let kind = requested.localKind {
                let cached = environment.interactions.list(kind).map(\.asNote)
                if !cached.isEmpty {
                    notes = cached
                    showingLocal = true
                }
            }
            message = reason
        }

        guard !userID.isEmpty, await bridge.loadPage("https://www.xiaohongshu.com/user/profile/\(userID)", forceReload: true) else {
            unavailable("暂时无法打开主页")
            return
        }
        guard stillCurrent() else { return }
        if own, requested != .note {
            do { try await bridge.verifyFeedOwner() }
            catch { unavailable("官网未确认当前账号"); return }
        }
        let profile = await bridge.currentProfile(userID: userID)
        guard stillCurrent() else { return }
        if let profile { details = profile }
        guard await bridge.openProfileSection(requested, userID: userID) else {
            unavailable("官网未显示该分栏的内容")
            return
        }
        guard stillCurrent() else { return }
        let raw = await bridge.readDOMCards(timeoutMs: 4500)
        guard stillCurrent() else { return }
        let cards = WebViewClient.notes(fromCards: raw)
        guard !cards.isEmpty else { unavailable("此分栏暂无可见笔记"); return }
        notes = cards
    }

    func setFollowed(_ followed: Bool) {
        details?.isFollowed = followed
    }
}
