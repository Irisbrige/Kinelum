import Foundation
import SwiftData

@Model
final class WatchlistRecord {
  @Attribute(.unique) var canonicalKey: String
  var mediaKindRaw: String
  var tmdbID: Int
  var titleSnapshot: String
  var posterPathSnapshot: String?
  var isFavorite: Bool
  var isInWatchlist: Bool
  /// 本片/本剧手动锁定的偏好播放源
  var preferredSourceID: UUID?
  var updatedAt: Date

  init(
    canonicalID: CanonicalMediaID,
    titleSnapshot: String,
    posterPathSnapshot: String? = nil,
    isFavorite: Bool = false,
    isInWatchlist: Bool = false,
    preferredSourceID: UUID? = nil,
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
      isFavorite: isFavorite,
      isInWatchlist: isInWatchlist,
      preferredSourceID: preferredSourceID,
      updatedAt: updatedAt
    )
  }
}
