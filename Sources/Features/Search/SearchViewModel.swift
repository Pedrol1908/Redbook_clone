import Foundation
import Observation

@Observable
final class SearchViewModel {
    var keyword: String = ""
    var notes: [Note] = []
    var isSearching = false
    var errorText: String?
    var history: [String] = ["咖啡", "露营", "通勤穿搭"]
    /// 输入联想（来自官方搜索页状态）
    var suggestions: [String] = []

    func submit(repository: NoteRepository, telemetry: Telemetry) async {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        errorText = nil
        telemetry.track(TrackEvent(pointId: TrackPoint.searchSubmit, moduleId: TrackModule.search, extra: ["keyword": query]))
        do {
            notes = try await repository.search(keyword: query, page: 1)
            if !history.contains(query) {
                history.insert(query, at: 0)
                if history.count > 10 { history.removeLast() }
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isSearching = false
    }

    func updateSuggestions(bridge: XHSWebBridge, keyword: String) async {
        let raw = await bridge.readSearchSuggestions(keyword: keyword)
        guard let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else { return }
        suggestions = list
    }

    func clearHistory() {
        history.removeAll()
    }
}
