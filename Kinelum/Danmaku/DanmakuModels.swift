import Foundation

/// 弹幕显示模式
nonisolated enum DanmakuMode: Int, Codable, Hashable, Sendable {
  case scroll = 1
  case bottom = 4
  case top = 5
  case reverseScroll = 6

  init(rawMode: Int) {
    switch rawMode {
    case 1, 2, 3: self = .scroll
    case 4: self = .bottom
    case 5: self = .top
    case 6: self = .reverseScroll
    default: self = .scroll
    }
  }

  var isScrollLike: Bool {
    self == .scroll || self == .reverseScroll
  }
}

/// 单条规范化弹幕
nonisolated struct DanmakuComment: Identifiable, Hashable, Sendable {
  let id: Int64
  let timeSeconds: Double
  let mode: DanmakuMode
  let colorRGB: UInt32
  let text: String
  let sourceTag: String?

  init(
    id: Int64,
    timeSeconds: Double,
    mode: DanmakuMode = .scroll,
    colorRGB: UInt32 = 0xFFFFFF,
    text: String,
    sourceTag: String? = nil
  ) {
    self.id = id
    self.timeSeconds = timeSeconds
    self.mode = mode
    self.colorRGB = colorRGB
    self.text = text
    self.sourceTag = sourceTag
  }
}

/// 已过滤并按出现时间升序排列的不可变弹幕时间轴快照
nonisolated struct DanmakuTimeline: Equatable, Sendable {
  let comments: [DanmakuComment]
  let videoDurationSeconds: Int?
  let sourceLabel: String

  static let empty = DanmakuTimeline(comments: [], videoDurationSeconds: nil, sourceLabel: "")

  init(comments: [DanmakuComment], videoDurationSeconds: Int? = nil, sourceLabel: String = "") {
    self.comments = comments
    self.videoDurationSeconds = videoDurationSeconds
    self.sourceLabel = sourceLabel
  }

  /// 二分查找首个 `timeSeconds >= time` 的下标（O(log N)）
  func lowerBound(for time: TimeInterval) -> Int {
    var low = 0
    var high = comments.count
    while low < high {
      let mid = low + ((high - low) >> 1)
      if comments[mid].timeSeconds < time {
        low = mid + 1
      } else {
        high = mid
      }
    }
    return low
  }
}

/// 弹幕匹配上下文（与目录层/Emby DTO 解耦）
nonisolated struct DanmakuLookupContext: Hashable, Sendable {
  let canonicalID: CanonicalMediaID?
  let sourceItemKey: String
  let title: String
  let originalTitle: String?
  let releaseYear: Int?
  let seasonNumber: Int?
  let episodeNumber: Int?
  let episodeTitle: String?
  let fileName: String?
  let fileSizeBytes: Int64?
  let durationSeconds: TimeInterval?

  var isCatalogBacked: Bool {
    canonicalID != nil
  }

  var episodeBindingKey: String {
    if let canonicalID {
      return canonicalID.progressKey(season: seasonNumber, episode: episodeNumber)
    }
    return sourceItemKey
  }

  var seriesBindingKey: String? {
    guard let canonicalID, canonicalID.kind == .tv, let seasonNumber else {
      return nil
    }
    return "series:\(canonicalID.storageKey):s\(seasonNumber)"
  }
}

nonisolated struct DanmakuSeries: Identifiable, Hashable, Sendable {
  var id: Int { animeID }
  let animeID: Int
  let title: String
  let typeDescription: String?
  let sourceTag: String?
  let releaseYear: Int?
  let episodeCount: Int?
  let imageURLString: String?
}

nonisolated struct DanmakuEpisode: Identifiable, Hashable, Sendable {
  var id: Int { episodeID }
  let episodeID: Int
  let title: String
  let episodeNumberRaw: String
  let parsedEpisodeNumber: Int?
  let seasonID: String?
}

nonisolated struct DanmakuSeriesDetail: Identifiable, Hashable, Sendable {
  var id: Int { animeID }
  let animeID: Int
  let title: String
  let typeDescription: String?
  let sourceTag: String?
  let episodes: [DanmakuEpisode]
}

nonisolated struct DanmakuMatchCandidate: Identifiable, Hashable, Sendable {
  var id: String { "\(animeID):\(episodeID)" }
  let episodeID: Int
  let animeID: Int
  let animeTitle: String
  let episodeTitle: String
  let typeDescription: String?
  let sourceTag: String?
  let shiftSeconds: Double
}

nonisolated struct DanmakuCommentPackage: Equatable, Sendable {
  let commentID: Int
  let animeID: Int?
  let animeTitle: String?
  let episodeTitle: String?
  let sourceTag: String?
  let videoDurationSeconds: Int?
  let comments: [DanmakuComment]

  var displayLabel: String {
    let parts = [animeTitle, episodeTitle].compactMap { value -> String? in
      guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
      }
      return trimmed
    }
    return parts.isEmpty ? "#\(commentID)" : parts.joined(separator: " · ")
  }
}

nonisolated enum DanmakuBindingScope: String, Codable, Sendable {
  case episode
  case series
}

nonisolated struct DanmakuBinding: Equatable, Sendable {
  let bindingKey: String
  let scope: DanmakuBindingScope
  let canonicalKey: String?
  let animeID: Int
  let animeTitle: String
  let episodeID: Int?
  let episodeTitle: String?
  let sourceTag: String?
  var timeOffsetSeconds: Double
  var episodeNumberOffset: Int
  var isManualOverride: Bool
  var updatedAt: Date

  init(
    bindingKey: String,
    scope: DanmakuBindingScope,
    canonicalKey: String?,
    animeID: Int,
    animeTitle: String,
    episodeID: Int? = nil,
    episodeTitle: String? = nil,
    sourceTag: String? = nil,
    timeOffsetSeconds: Double = 0,
    episodeNumberOffset: Int = 0,
    isManualOverride: Bool = false,
    updatedAt: Date = .now
  ) {
    self.bindingKey = bindingKey
    self.scope = scope
    self.canonicalKey = canonicalKey
    self.animeID = animeID
    self.animeTitle = animeTitle
    self.episodeID = episodeID
    self.episodeTitle = episodeTitle
    self.sourceTag = sourceTag
    self.timeOffsetSeconds = timeOffsetSeconds
    self.episodeNumberOffset = episodeNumberOffset
    self.isManualOverride = isManualOverride
    self.updatedAt = updatedAt
  }
}

nonisolated enum DanmakuMatchLevel: String, Equatable, Sendable {
  case episodeBinding
  case seriesBinding
  case autoMatch
  case searchFallback
  case manual
}

nonisolated struct DanmakuLoadResult: Sendable {
  let package: DanmakuCommentPackage
  let resolvedEpisodeID: Int
  let resolvedAnimeID: Int?
  let resolvedAnimeTitle: String?
  let resolvedEpisodeTitle: String?
  let resolvedSourceTag: String?
  let timeOffsetSeconds: Double
  let candidates: [DanmakuMatchCandidate]
  let matchLevel: DanmakuMatchLevel
}

nonisolated struct DanmakuResolutionOutcome: Sendable {
  let result: DanmakuLoadResult?
  let candidates: [DanmakuMatchCandidate]
  let searchSuggestions: [DanmakuSeries]
}
