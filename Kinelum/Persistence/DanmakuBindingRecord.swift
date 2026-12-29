import Foundation
import SwiftData

/// 弹幕绑定持久化记录（支持单集绑定与同剧同季系列复用，自动轻量迁移）
@Model
final class DanmakuBindingRecord {
  @Attribute(.unique) var bindingKey: String
  var scopeRaw: String
  var canonicalKey: String?
  var animeID: Int
  var animeTitle: String
  var episodeID: Int?
  var episodeTitle: String?
  var sourceTag: String?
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
    self.scopeRaw = scope.rawValue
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

  func toValue() -> DanmakuBinding {
    DanmakuBinding(
      bindingKey: bindingKey,
      scope: DanmakuBindingScope(rawValue: scopeRaw) ?? .episode,
      canonicalKey: canonicalKey,
      animeID: animeID,
      animeTitle: animeTitle,
      episodeID: episodeID,
      episodeTitle: episodeTitle,
      sourceTag: sourceTag,
      timeOffsetSeconds: timeOffsetSeconds,
      episodeNumberOffset: episodeNumberOffset,
      isManualOverride: isManualOverride,
      updatedAt: updatedAt
    )
  }
}
