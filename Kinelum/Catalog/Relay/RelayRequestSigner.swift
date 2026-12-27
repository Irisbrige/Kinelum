import CryptoKit
import Foundation

/// KinelumRelay 请求签名器（严格遵循 KinelumRelay CLIENT_INTEGRATION.md）
nonisolated enum RelayRequestSigner {
  /// 为 URLRequest 注入 X-Kinelum-* 防重放签名头
  static func sign(
    request: inout URLRequest,
    configuration: RelayConfiguration,
    clientID: String,
    clockOffsetSeconds: TimeInterval = 0,
    now: Date = .now,
    nonce: String = UUID().uuidString.lowercased()
  ) {
    guard let url = request.url,
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return }

    let method = (request.httpMethod ?? "GET").uppercased()
    let path = components.percentEncodedPath
    let sortedQuery = canonicalSortedQuery(from: components.queryItems ?? [])
    let timestamp = String(Int((now.timeIntervalSince1970 + clockOffsetSeconds).rounded()))

    let canonical = [method, path, sortedQuery, timestamp, nonce, clientID].joined(separator: "\n")
    let mac = HMAC<SHA256>.authenticationCode(
      for: Data(canonical.utf8),
      using: SymmetricKey(data: configuration.signingSecret)
    )
    let signature = Data(mac)
      .base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")

    request.setValue(configuration.signingKeyID, forHTTPHeaderField: "X-Kinelum-Key-Id")
    request.setValue(timestamp, forHTTPHeaderField: "X-Kinelum-Timestamp")
    request.setValue(nonce, forHTTPHeaderField: "X-Kinelum-Nonce")
    request.setValue(clientID, forHTTPHeaderField: "X-Kinelum-Client-Id")
    request.setValue(signature, forHTTPHeaderField: "X-Kinelum-Signature")
  }

  /// 按 key 升序（同 key 按 value 升序）RFC 3986 编码生成规范 Query 串
  static func canonicalSortedQuery(from items: [URLQueryItem]) -> String {
    guard !items.isEmpty else { return "" }
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    return items
      .map { item -> (String, String) in
        let k = item.name.addingPercentEncoding(withAllowedCharacters: allowed) ?? item.name
        let v = (item.value ?? "").addingPercentEncoding(withAllowedCharacters: allowed) ?? (item.value ?? "")
        return (k, v)
      }
      .sorted { lhs, rhs in
        lhs.0 != rhs.0 ? lhs.0 < rhs.0 : lhs.1 < rhs.1
      }
      .map { "\($0.0)=\($0.1)" }
      .joined(separator: "&")
  }

  /// 将系统/用户语言代码归一化为 KinelumRelay 标准缓存分桶语言码
  static func normalizedLanguageCode(_ raw: String? = Locale.preferredLanguages.first) -> String {
    guard let raw, !raw.isEmpty else { return "zh-CN" }
    let lower = raw.lowercased()
    if lower.hasPrefix("zh-hans") || lower == "zh-cn" || lower == "zh-sg" || lower == "zh" {
      return "zh-CN"
    }
    if lower.hasPrefix("zh-hant") || lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" {
      return "zh-TW"
    }
    if lower.hasPrefix("en") { return "en-US" }
    if lower.hasPrefix("ja") { return "ja-JP" }
    if lower.hasPrefix("ko") { return "ko-KR" }
    if lower.hasPrefix("fr") { return "fr-FR" }
    if lower.hasPrefix("de") { return "de-DE" }
    if lower.hasPrefix("es") { return "es-ES" }
    if lower.hasPrefix("it") { return "it-IT" }
    if lower.hasPrefix("pt") { return "pt-BR" }
    if lower.hasPrefix("vi") { return "vi-VN" }
    if lower.hasPrefix("ms") { return "ms-MY" }
    return "en-US"
  }
}
