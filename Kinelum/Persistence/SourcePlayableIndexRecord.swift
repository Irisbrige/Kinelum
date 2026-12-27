import Foundation
import SwiftData

@Model
final class SourcePlayableIndexRecord {
  /// "\(sourceID.uuidString):\(canonicalKey)"
  @Attribute(.unique) var compositeKey: String
  var sourceID: UUID
  var canonicalKey: String
  var updatedAt: Date

  init(sourceID: UUID, canonicalKey: String, updatedAt: Date = .now) {
    self.compositeKey = "\(sourceID.uuidString):\(canonicalKey)"
    self.sourceID = sourceID
    self.canonicalKey = canonicalKey
    self.updatedAt = updatedAt
  }
}
