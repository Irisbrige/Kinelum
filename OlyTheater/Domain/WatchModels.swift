import Foundation

/// 跨源统一的观看进度值模型
nonisolated struct WatchProgress: Identifiable, Hashable, Sendable {
  var id: String { progressKey }
  let progressKey: String
  let canonicalID: CanonicalMediaID
  let seasonNumber: Int?
  let episodeNumber: Int?
  let positionSeconds: TimeInterval
  let durationSeconds: TimeInterval
  let isWatched: Bool
  let lastSourceID: UUID?
  let lastPlayedAt: Date
  let updatedAt: Date

  var progressFraction: Double {
    guard durationSeconds > 0 else { return 0 }
    return min(max(positionSeconds / durationSeconds, 0), 1)
  }
}

/// 收藏 / 想看 / 本片偏好源值模型
nonisolated struct WatchlistEntry: Identifiable, Hashable, Sendable {
  var id: String { canonicalID.storageKey }
  let canonicalID: CanonicalMediaID
  let titleSnapshot: String
  let posterPathSnapshot: String?
  let isFavorite: Bool
  let isInWatchlist: Bool
  let preferredSourceID: UUID?
  let updatedAt: Date
}
