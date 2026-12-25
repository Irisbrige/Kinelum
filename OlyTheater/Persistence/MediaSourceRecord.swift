import Foundation
import SwiftData

@Model
final class MediaSourceRecord {
  @Attribute(.unique) var id: UUID
  var kindRaw: String
  var displayName: String
  var baseURLString: String
  var isEnabled: Bool
  var priority: Int
  var syncWatchProgress: Bool
  var enablePlayableIndex: Bool
  var includedLibraryIDsJSON: String
  /// 经 CredentialVault (AES-256-GCM) 加密的敏感凭据密文
  var encryptedSecretBlob: Data
  var createdAt: Date
  var lastConnectedAt: Date?

  init(
    id: UUID = UUID(),
    kind: MediaSourceKind,
    displayName: String,
    baseURLString: String,
    isEnabled: Bool = true,
    priority: Int = 0,
    syncWatchProgress: Bool = true,
    enablePlayableIndex: Bool = false,
    includedLibraryIDs: [String] = [],
    encryptedSecretBlob: Data,
    createdAt: Date = .now,
    lastConnectedAt: Date? = nil
  ) {
    self.id = id
    self.kindRaw = kind.rawValue
    self.displayName = displayName
    self.baseURLString = baseURLString
    self.isEnabled = isEnabled
    self.priority = priority
    self.syncWatchProgress = syncWatchProgress
    self.enablePlayableIndex = enablePlayableIndex
    self.includedLibraryIDsJSON = Self.encodeStringArray(includedLibraryIDs)
    self.encryptedSecretBlob = encryptedSecretBlob
    self.createdAt = createdAt
    self.lastConnectedAt = lastConnectedAt
  }

  var kind: MediaSourceKind {
    MediaSourceKind(rawValue: kindRaw) ?? .emby
  }

  var includedLibraryIDs: [String] {
    get { Self.decodeStringArray(includedLibraryIDsJSON) }
    set { includedLibraryIDsJSON = Self.encodeStringArray(newValue) }
  }

  func toConfig() -> MediaSourceConfig? {
    guard let url = URL(string: baseURLString) else { return nil }
    return MediaSourceConfig(
      id: id,
      kind: kind,
      displayName: displayName,
      baseURL: url,
      isEnabled: isEnabled,
      priority: priority,
      syncWatchProgress: syncWatchProgress,
      enablePlayableIndex: enablePlayableIndex,
      includedLibraryIDs: includedLibraryIDs,
      lastConnectedAt: lastConnectedAt
    )
  }

  private static func encodeStringArray(_ array: [String]) -> String {
    guard let data = try? JSONEncoder().encode(array),
          let text = String(data: data, encoding: .utf8)
    else { return "[]" }
    return text
  }

  private static func decodeStringArray(_ json: String) -> [String] {
    guard let data = json.data(using: .utf8),
          let decoded = try? JSONDecoder().decode([String].self, from: data)
    else { return [] }
    return decoded
  }
}
