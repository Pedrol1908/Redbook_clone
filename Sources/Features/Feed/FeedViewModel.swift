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
            notes = try await repository.search(keyword: keyword, page: 1)
            hasLoadedOnce = true
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    /// 下拉刷新：拿一批新的；拿不到就回落到重新拉首页
    func refresh(repository: NoteRepository) async {
        guard !isLoading else { return }
        isLoading = true
        errorText = nil
        do {
            var fresh = try await repository.refreshFeed()
            if fresh.isEmpty {
                fresh = try await repository.search(keyword: keyword, page: 1)
            }
            if !fresh.isEmpty {
                notes = fresh
                hasLoadedOnce = true
            }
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
