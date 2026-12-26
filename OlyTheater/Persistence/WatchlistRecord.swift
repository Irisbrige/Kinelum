import Foundation
import SwiftData

@Model
final class WatchlistRecord {
  @Attribute(.unique) var canonicalKey: String
  var mediaKindRaw: String
  var tmdbID: Int
  var titleSnapshot: String
  var posterPathSnapshot: String?
  /// 保留历史字段以兼容 SwiftData 轻量迁移；启动时会并入 isInWatchlist 并清零
  var isFavorite: Bool = false
  var isInWatchlist: Bool
  /// 本片/本剧手动锁定的偏好播放源
  var preferredSourceID: UUID?
  /// 本片/本剧记忆的音轨与字幕语言偏好（可选与默认值保障 SwiftData 轻量迁移）
  var preferredAudioLanguage: String?
  var preferredSubtitleLanguage: String?
  var preferredSecondarySubtitleLanguage: String?
  var prefersSubtitlesDisabled: Bool = false
  var updatedAt: Date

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
    updatedAt: Date = .now
  ) {
    self.canonicalKey = canonicalID.storageKey
    self.mediaKindRaw = canonicalID.kind.rawValue
    self.tmdbID = canonicalID.tmdbID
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

  var canonicalID: CanonicalMediaID {
    CanonicalMediaID(kind: MediaKind(rawValue: mediaKindRaw) ?? .movie, tmdbID: tmdbID)
  }

  func toValue() -> WatchlistEntry {
    WatchlistEntry(
      canonicalID: canonicalID,
      titleSnapshot: titleSnapshot,
      posterPathSnapshot: posterPathSnapshot,
      isInWatchlist: isInWatchlist,
      preferredSourceID: preferredSourceID,
      preferredAudioLanguage: preferredAudioLanguage,
      preferredSubtitleLanguage: preferredSubtitleLanguage,
      preferredSecondarySubtitleLanguage: preferredSecondarySubtitleLanguage,
      prefersSubtitlesDisabled: prefersSubtitlesDisabled,
      updatedAt: updatedAt
    )
  }
}
