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
  let isDismissedFromContinueWatching: Bool
  let isUpNextPlaceholder: Bool
  let lastSourceID: UUID?
  let titleSnapshot: String?
  let episodeTitleSnapshot: String?
  let backdropPathSnapshot: String?
  let posterPathSnapshot: String?
  let lastPlayedAt: Date
  let updatedAt: Date

  init(
    progressKey: String,
    canonicalID: CanonicalMediaID,
    seasonNumber: Int? = nil,
    episodeNumber: Int? = nil,
    positionSeconds: TimeInterval,
    durationSeconds: TimeInterval,
    isWatched: Bool,
    isDismissedFromContinueWatching: Bool = false,
    isUpNextPlaceholder: Bool = false,
    lastSourceID: UUID? = nil,
    titleSnapshot: String? = nil,
    episodeTitleSnapshot: String? = nil,
    backdropPathSnapshot: String? = nil,
    posterPathSnapshot: String? = nil,
    lastPlayedAt: Date,
    updatedAt: Date
  ) {
    self.progressKey = progressKey
    self.canonicalID = canonicalID
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.positionSeconds = positionSeconds
    self.durationSeconds = durationSeconds
    self.isWatched = isWatched
    self.isDismissedFromContinueWatching = isDismissedFromContinueWatching
    self.isUpNextPlaceholder = isUpNextPlaceholder
    self.lastSourceID = lastSourceID
    self.titleSnapshot = titleSnapshot
    self.episodeTitleSnapshot = episodeTitleSnapshot
    self.backdropPathSnapshot = backdropPathSnapshot
    self.posterPathSnapshot = posterPathSnapshot
    self.lastPlayedAt = lastPlayedAt
    self.updatedAt = updatedAt
  }

  var progressFraction: Double {
    guard durationSeconds > 0 else { return 0 }
    return min(max(positionSeconds / durationSeconds, 0), 1)
  }

  var remainingSeconds: TimeInterval {
    max(durationSeconds - positionSeconds, 0)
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
  let preferredAudioLanguage: String?
  let preferredSubtitleLanguage: String?
  let preferredSecondarySubtitleLanguage: String?
  let prefersSubtitlesDisabled: Bool
  let updatedAt: Date

  init(
    canonicalID: CanonicalMediaID,
    titleSnapshot: String,
    posterPathSnapshot: String? = nil,
    isFavorite: Bool = false,
    isInWatchlist: Bool = false,
    preferredSourceID: UUID? = nil,
    preferredAudioLanguage: String? = nil,
    preferredSubtitleLanguage: String? = nil,
    preferredSecondarySubtitleLanguage: String? = nil,
    prefersSubtitlesDisabled: Bool = false,
    updatedAt: Date
  ) {
    self.canonicalID = canonicalID
    self.titleSnapshot = titleSnapshot
    self.posterPathSnapshot = posterPathSnapshot
    self.isFavorite = isFavorite
    self.isInWatchlist = isInWatchlist
    self.preferredSourceID = preferredSourceID
    self.preferredAudioLanguage = preferredAudioLanguage
    self.preferredSubtitleLanguage = preferredSubtitleLanguage
    self.preferredSecondarySubtitleLanguage = preferredSecondarySubtitleLanguage
    self.prefersSubtitlesDisabled = prefersSubtitlesDisabled
    self.updatedAt = updatedAt
  }
}
