import Foundation

nonisolated enum MediaKind: String, Codable, CaseIterable, Sendable {
  case movie
  case tv
}

/// 全 App 统一的影视实体标识，解耦目录层、多播放源与观影历史
nonisolated struct CanonicalMediaID: Hashable, Codable, Sendable {
  let kind: MediaKind
  let tmdbID: Int

  /// 持久化主键格式："tmdb:movie:693134" 或 "tmdb:tv:1399"
  var storageKey: String {
    "tmdb:\(kind.rawValue):\(tmdbID)"
  }

  /// 剧集单集进度主键格式："tmdb:tv:1399:s1:e4"，电影与 storageKey 相同
  func progressKey(season: Int? = nil, episode: Int? = nil) -> String {
    if kind == .tv, let season, let episode {
      return "\(storageKey):s\(season):e\(episode)"
    }
    return storageKey
  }

  init(kind: MediaKind, tmdbID: Int) {
    self.kind = kind
    self.tmdbID = tmdbID
  }

  init?(storageKey: String) {
    let parts = storageKey.split(separator: ":")
    guard parts.count == 3,
          parts[0] == "tmdb",
          let kind = MediaKind(rawValue: String(parts[1])),
          let id = Int(parts[2])
    else { return nil }
    self.kind = kind
    self.tmdbID = id
  }
}

/// 供播放源解析器匹配影片的上下文信息
nonisolated struct MediaLookupContext: Hashable, Sendable {
  let canonicalID: CanonicalMediaID
  let imdbID: String?
  let title: String
  let originalTitle: String?
  let releaseYear: Int?

  init(
    canonicalID: CanonicalMediaID,
    imdbID: String? = nil,
    title: String,
    originalTitle: String? = nil,
    releaseYear: Int? = nil
  ) {
    self.canonicalID = canonicalID
    self.imdbID = imdbID
    self.title = title
    self.originalTitle = originalTitle
    self.releaseYear = releaseYear
  }
}
