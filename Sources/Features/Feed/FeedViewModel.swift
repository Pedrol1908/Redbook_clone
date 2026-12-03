import Foundation
import Observation

@Observable
final class FeedViewModel {
    var notes: [Note] = []
    var isLoading = false
    var errorText: String?
    var keyword: String = "推荐"
    var hasLoadedOnce = false

    static let suggestedKeywords = ["推荐", "咖啡", "旅行", "穿搭", "美食", "露营", "通勤妆"]

    func load(repository: NoteRepository, force: Bool = false) async {
        if hasLoadedOnce && !force { return }
        isLoading = true
        errorText = nil
        do {
            let page = try await repository.search(keyword: keyword, page: 1)
            notes = page.notes
            hasLoadedOnce = true
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func select(keyword: String, repository: NoteRepository) async {
        guard keyword != self.keyword else { return }
        self.keyword = keyword
        notes = []
        hasLoadedOnce = false
        await load(repository: repository, force: true)
    }
}
