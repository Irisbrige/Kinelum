import Foundation

/// 搜索历史持久化存储（UserDefaults 驱动，按最近使用去重排序，最多保留 12 条）
nonisolated final class SearchHistoryStore: @unchecked Sendable {
  static let shared = SearchHistoryStore()

  private let defaults: UserDefaults
  private let storageKey: String
  private let maxItems: Int

  init(
    defaults: UserDefaults = .standard,
    storageKey: String = "olytheater.search.history.v1",
    maxItems: Int = 12
  ) {
    self.defaults = defaults
    self.storageKey = storageKey
    self.maxItems = max(maxItems, 1)
  }

  func load() -> [String] {
    defaults.stringArray(forKey: storageKey) ?? []
  }

  @discardableResult
  func record(_ rawQuery: String) -> [String] {
    let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return load() }

    var list = load()
    list.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    list.insert(trimmed, at: 0)
    if list.count > maxItems {
      list = Array(list.prefix(maxItems))
    }
    defaults.set(list, forKey: storageKey)
    return list
  }

  @discardableResult
  func remove(_ query: String) -> [String] {
    var list = load()
    list.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
    defaults.set(list, forKey: storageKey)
    return list
  }

  @discardableResult
  func clear() -> [String] {
    defaults.removeObject(forKey: storageKey)
    return []
  }
}
