import Foundation
import OSLog

private nonisolated let relayConfigLogger = Logger(subsystem: "com.irisbrige.OlyTheater", category: "relay-config")

/// OlyTheaterRelay 客户端接入配置（通过 Config/Relay.xcconfig 注入到 Info.plist）
nonisolated struct RelayConfiguration: Equatable, Sendable {
  let baseURL: URL
  let signingKeyID: String
  let signingSecret: Data

  var isConfigured: Bool {
    !signingKeyID.isEmpty && !signingSecret.isEmpty
  }

  init(baseURL: URL, signingKeyID: String, signingSecret: Data) {
    self.baseURL = baseURL
    self.signingKeyID = signingKeyID
    self.signingSecret = signingSecret
  }

  init(baseURL: URL, signingKeyID: String, signingSecretString: String) {
    self.init(
      baseURL: baseURL,
      signingKeyID: signingKeyID,
      signingSecret: Data(signingSecretString.utf8)
    )
  }

  /// 从主 Bundle 的 Info.plist（由 Config/Relay.xcconfig 注入）读取配置
  static func fromBundle(_ bundle: Bundle = .main) -> RelayConfiguration {
    let rawURL = (bundle.object(forInfoDictionaryKey: "OlyRelayBaseURL") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let fallbackURL = URL(string: "https://tmdb.pureding.org")!
    let baseURL = (rawURL.flatMap { $0.isEmpty ? nil : URL(string: $0) }) ?? fallbackURL

    let keyID = ((bundle.object(forInfoDictionaryKey: "OlyRelaySigningKeyID") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines))
      .flatMap { $0.isEmpty ? nil : $0 } ?? "v1"

    let secretString = (bundle.object(forInfoDictionaryKey: "OlyRelaySigningSecret") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

    let config = RelayConfiguration(
      baseURL: baseURL,
      signingKeyID: keyID,
      signingSecretString: secretString
    )
    relayConfigLogger.info(
      "Loaded RelayConfiguration: baseURL=\(config.baseURL.absoluteString, privacy: .public), keyID=\(config.signingKeyID, privacy: .public), secretConfigured=\(config.isConfigured, privacy: .public), secretByteCount=\(config.signingSecret.count, privacy: .public)"
    )
    return config
  }
}
