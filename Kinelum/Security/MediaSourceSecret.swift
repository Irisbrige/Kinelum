import Foundation

/// 播放源敏感凭据（仅在内存中短暂存在，落盘必须经 CredentialVault AES-256-GCM 加密）
nonisolated struct MediaSourceSecret: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  var accessToken: String
  var userID: String?
  var username: String?
  var password: String?
  var customHeaders: [String: String]

  init(
    accessToken: String,
    userID: String? = nil,
    username: String? = nil,
    password: String? = nil,
    customHeaders: [String: String] = [:]
  ) {
    self.accessToken = accessToken
    self.userID = userID
    self.username = username
    self.password = password
    self.customHeaders = customHeaders
  }

  var description: String { "<MediaSourceSecret: redacted>" }
  var debugDescription: String { "<MediaSourceSecret: redacted>" }
}
