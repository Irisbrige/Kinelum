import Foundation

/// 首页目录快照（按语言隔离，供 App 重启时零延迟恢复首屏内容并在后台静默比对更新）
nonisolated struct HomeCatalogSnapshot: Codable, Equatable, Sendable {
  let languageCode: String
  let trending: [MediaSummary]
  let nowPlayingMovies: [MediaSummary]
  let onTheAirTV: [MediaSummary]
  let popularMovies: [MediaSummary]
  let popularTV: [MediaSummary]
  let topRatedMovies: [MediaSummary]
  let topRatedTV: [MediaSummary]
  let curatedPlatformItemsByID: [String: [MediaSummary]]
  let heroLogoPaths: [String: String]
  let updatedAt: Date

  var isEmpty: Bool {
    trending.isEmpty
      && nowPlayingMovies.isEmpty
      && onTheAirTV.isEmpty
      && popularMovies.isEmpty
      && popularTV.isEmpty
      && topRatedMovies.isEmpty
      && topRatedTV.isEmpty
  }

  /// 仅比较实际展示数据，忽略 `updatedAt`，避免无实质变化时触发界面刷新与重复落盘
  func hasSameContent(as other: HomeCatalogSnapshot) -> Bool {
    languageCode == other.languageCode
      && trending == other.trending
      && nowPlayingMovies == other.nowPlayingMovies
      && onTheAirTV == other.onTheAirTV
      && popularMovies == other.popularMovies
      && popularTV == other.popularTV
      && topRatedMovies == other.topRatedMovies
      && topRatedTV == other.topRatedTV
      && curatedPlatformItemsByID == other.curatedPlatformItemsByID
      && heroLogoPaths == other.heroLogoPaths
  }
}

/// 首页快照二级缓存（内存 + 磁盘 JSON），支持同步首屏加载与无变化跳过写入
@MainActor
final class HomeSnapshotStore {
  private let diskDirectory: URL?
  private var memoryCache: [String: HomeCatalogSnapshot] = [:]
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()

  init(directory: URL? = nil, enableDiskCache: Bool = true) {
    if enableDiskCache {
      if let directory {
        self.diskDirectory = directory
      } else if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
        self.diskDirectory = nil
      } else {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
          ?? FileManager.default.temporaryDirectory
        self.diskDirectory = base.appendingPathComponent("OlyTheater/HomeSnapshotCache", isDirectory: true)
      }
      if let dir = self.diskDirectory {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      }
    } else {
      self.diskDirectory = nil
    }
  }

  func loadSnapshot(languageCode: String) -> HomeCatalogSnapshot? {
    let key = Self.normalizedKey(for: languageCode)
    if let cached = memoryCache[key] {
      return cached
    }
    guard let url = fileURL(for: key),
          let data = try? Data(contentsOf: url),
          let decoded = try? decoder.decode(HomeCatalogSnapshot.self, from: data),
          !decoded.isEmpty
    else { return nil }
    memoryCache[key] = decoded
    return decoded
  }

  /// 仅在内容实际发生变化时更新内存与磁盘快照，返回是否发生了更新
  @discardableResult
  func saveSnapshotIfChanged(_ snapshot: HomeCatalogSnapshot) -> Bool {
    guard !snapshot.isEmpty else { return false }
    let key = Self.normalizedKey(for: snapshot.languageCode)
    if let existing = memoryCache[key] ?? loadSnapshot(languageCode: key),
       existing.hasSameContent(as: snapshot)
    {
      return false
    }
    memoryCache[key] = snapshot
    if let url = fileURL(for: key),
       let encoded = try? encoder.encode(snapshot)
    {
      try? encoded.write(to: url, options: .atomic)
    }
    return true
  }

  func diskCacheSizeBytes() -> Int64 {
    guard let dir = diskDirectory else { return 0 }
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: [.fileSizeKey],
      options: [.skipsHiddenFiles]
    ) else { return 0 }
    var total: Int64 = 0
    for url in urls {
      if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        total += Int64(size)
      }
    }
    return total
  }

  func clear() {
    memoryCache.removeAll()
    guard let dir = diskDirectory else { return }
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }

  private func fileURL(for key: String) -> URL? {
    diskDirectory?.appendingPathComponent("home-\(key).json")
  }

  private static func normalizedKey(for languageCode: String) -> String {
    let normalized = RelayRequestSigner.normalizedLanguageCode(languageCode)
    return normalized.replacingOccurrences(of: "/", with: "_")
  }
}
