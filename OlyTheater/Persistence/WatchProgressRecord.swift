import Foundation
import SwiftData

@Model
final class WatchProgressRecord {
  /// 电影："tmdb:movie:693134"；剧集单集："tmdb:tv:1399:s1:e4"
  @Attribute(.unique) var progressKey: String
  /// "tmdb:movie:693134" 或 "tmdb:tv:1399"
  var canonicalKey: String
  var mediaKindRaw: String
  var tmdbID: Int
  var seasonNumber: Int?
  var episodeNumber: Int?
  var positionSeconds: TimeInterval
  var durationSeconds: TimeInterval
  var isWatched: Bool
  var isDismissedFromContinueWatching: Bool = false
  /// 记忆上次成功播放的源，供下次自动优先
  var lastSourceID: UUID?
  var titleSnapshot: String?
  var episodeTitleSnapshot: String?
  var backdropPathSnapshot: String?
  var posterPathSnapshot: String?
  var lastPlayedAt: Date
  var updatedAt: Date

  init(
    canonicalID: CanonicalMediaID,
    seasonNumber: Int? = nil,
    episodeNumber: Int? = nil,
    positionSeconds: TimeInterval = 0,
    durationSeconds: TimeInterval = 0,
    isWatched: Bool = false,
    isDismissedFromContinueWatching: Bool = false,
    lastSourceID: UUID? = nil,
    titleSnapshot: String? = nil,
    episodeTitleSnapshot: String? = nil,
    backdropPathSnapshot: String? = nil,
    posterPathSnapshot: String? = nil,
    lastPlayedAt: Date = .now,
    updatedAt: Date = .now
  ) {
    self.progressKey = canonicalID.progressKey(season: seasonNumber, episode: episodeNumber)
    self.canonicalKey = canonicalID.storageKey
    self.mediaKindRaw = canonicalID.kind.rawValue
    self.tmdbID = canonicalID.tmdbID
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.positionSeconds = positionSeconds
    self.durationSeconds = durationSeconds
    self.isWatched = isWatched
    self.isDismissedFromContinueWatching = isDismissedFromContinueWatching
    self.lastSourceID = lastSourceID
    self.titleSnapshot = titleSnapshot
    self.episodeTitleSnapshot = episodeTitleSnapshot
    self.backdropPathSnapshot = backdropPathSnapshot
    self.posterPathSnapshot = posterPathSnapshot
    self.lastPlayedAt = lastPlayedAt
    self.updatedAt = updatedAt
  }

  var canonicalID: CanonicalMediaID {
    CanonicalMediaID(kind: MediaKind(rawValue: mediaKindRaw) ?? .movie, tmdbID: tmdbID)
  }

  func toValue() -> WatchProgress {
    WatchProgress(
      progressKey: progressKey,
      canonicalID: canonicalID,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      positionSeconds: positionSeconds,
      durationSeconds: durationSeconds,
      isWatched: isWatched,
      isDismissedFromContinueWatching: isDismissedFromContinueWatching,
      lastSourceID: lastSourceID,
      titleSnapshot: titleSnapshot,
      episodeTitleSnapshot: episodeTitleSnapshot,
      backdropPathSnapshot: backdropPathSnapshot,
      posterPathSnapshot: posterPathSnapshot,
      lastPlayedAt: lastPlayedAt,
      updatedAt: updatedAt
    )
  }
}
