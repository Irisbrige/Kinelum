import Foundation
import OSLog

private nonisolated let relayClientLogger = Logger(subsystem: "com.irisbrige.OlyTheater", category: "relay-client")

nonisolated enum RelayClientError: Error, LocalizedError, Equatable, Sendable {
  case missingSigningSecret
  case invalidURL
  case invalidSignature
  case nonceReplayed
  case pathNotAllowed
  case rateLimited(retryAfterSeconds: Int?)
  case upstreamUnavailable(statusCode: Int, message: String)
  case decodingFailed(String)
  case networkFailure(String)

  var errorDescription: String? {
    switch self {
    case .missingSigningSecret:
      "Relay signing secret is not configured. Copy Config/Relay.local.xcconfig.example to Config/Relay.local.xcconfig and set OLY_RELAY_SIGNING_SECRET."
    case .invalidURL:
      "Failed to build Relay request URL."
    case .invalidSignature:
      "Relay rejected the request signature. Please verify OLY_RELAY_SIGNING_SECRET and OLY_RELAY_SIGNING_KEY_ID."
    case .nonceReplayed:
      "Relay detected a replayed request nonce."
    case .pathNotAllowed:
      "Requested Relay path or image size is not allowed."
    case let .rateLimited(retryAfter):
      if let retryAfter {
        "Rate limited by Relay. Please retry after \(retryAfter)s."
      } else {
        "Rate limited by Relay. Please try again shortly."
      }
    case let .upstreamUnavailable(statusCode, message):
      "Relay upstream error (\(statusCode)): \(message)"
    case let .decodingFailed(detail):
      "Failed to decode catalog response: \(detail)"
    case let .networkFailure(detail):
      "Network request failed: \(detail)"
    }
  }
}

private nonisolated struct RelayErrorEnvelope: Decodable {
  struct Body: Decodable {
    let code: String?
    let message: String?
    let serverTime: TimeInterval?
  }
  let error: Body?
}

/// 并发安全的 OlyTheaterRelay HTTP 客户端：
/// - 统一注入 HMAC-SHA256 防重放签名头
/// - 遇到 401 ERR_TIMESTAMP_EXPIRED 自动校准本地时钟偏移并以全新 Nonce 静默重试 1 次
/// - 提供轻量内存 TTL 响应缓存，避免短时间重复请求
actor RelayCatalogClient {
  private struct CacheEntry {
    let data: Data
    let expiresAt: Date
  }

  let configuration: RelayConfiguration
  private let session: URLSession
  private let clientIDProvider: any ClientIDProvider
  private var cachedClientID: String?
  private var clockOffsetSeconds: TimeInterval = 0
  private var memoryCache: [String: CacheEntry] = [:]
  private let decoder: JSONDecoder

  init(
    configuration: RelayConfiguration = .fromBundle(),
    session: URLSession = .shared,
    clientIDProvider: any ClientIDProvider = KeychainClientIDStore()
  ) {
    self.configuration = configuration
    self.session = session
    self.clientIDProvider = clientIDProvider
    self.decoder = JSONDecoder()
  }

  /// 构造带签名的图片 URLRequest（供 PosterImageLoader 使用）
  func signedImageRequest(path: String, size: CatalogImageSize) throws -> URLRequest {
    guard configuration.isConfigured else {
      throw RelayClientError.missingSigningSecret
    }
    let cleanFile = path.hasPrefix("/") ? String(path.dropFirst()) : path
    guard !cleanFile.isEmpty,
          let url = URL(string: "/v1/img/\(size.rawValue)/\(cleanFile)", relativeTo: configuration.baseURL)?.absoluteURL
    else {
      throw RelayClientError.invalidURL
    }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = 15
    RelayRequestSigner.sign(
      request: &request,
      configuration: configuration,
      clientID: resolveClientID(),
      clockOffsetSeconds: clockOffsetSeconds
    )
    return request
  }

  /// 执行 `/v1/tmdb/*` JSON GET 请求并解码
  func getJSON<T: Decodable & Sendable>(
    tmdbPath: String,
    queryItems: [URLQueryItem] = [],
    cacheTTL: TimeInterval = 300
  ) async throws -> T {
    guard configuration.isConfigured else {
      throw RelayClientError.missingSigningSecret
    }

    let normalizedPath = tmdbPath.hasPrefix("/") ? tmdbPath : "/\(tmdbPath)"
    let fullPath = "/v1/tmdb\(normalizedPath)"
    guard var components = URLComponents(url: configuration.baseURL, resolvingAgainstBaseURL: false) else {
      throw RelayClientError.invalidURL
    }
    components.path = fullPath
    if !queryItems.isEmpty {
      components.queryItems = queryItems
    }
    guard let url = components.url else {
      throw RelayClientError.invalidURL
    }

    let cacheKey = "\(fullPath)?\(RelayRequestSigner.canonicalSortedQuery(from: queryItems))"
    if cacheTTL > 0, let entry = memoryCache[cacheKey], entry.expiresAt > .now {
      return try decode(T.self, from: entry.data)
    }

    let data = try await performSignedRequest(url: url, allowClockRetry: true)
    let decoded = try decode(T.self, from: data)

    if cacheTTL > 0 {
      memoryCache[cacheKey] = CacheEntry(data: data, expiresAt: Date.now.addingTimeInterval(cacheTTL))
      pruneCacheIfNeeded()
    }
    return decoded
  }

  /// 检查 Relay 健康状态并返回服务端 Unix 时间戳
  func checkHealth() async throws -> TimeInterval {
    guard let url = URL(string: "/health", relativeTo: configuration.baseURL)?.absoluteURL else {
      throw RelayClientError.invalidURL
    }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = 6
    let (data, response) = try await send(request)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw RelayClientError.upstreamUnavailable(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Health check failed")
    }
    struct HealthPayload: Decodable { let status: String; let ts: TimeInterval }
    let payload = try decode(HealthPayload.self, from: data)
    clockOffsetSeconds = payload.ts - Date.now.timeIntervalSince1970
    return payload.ts
  }

  /// 更新本地时钟偏移（例如图片请求遇到 401 ERR_TIMESTAMP_EXPIRED 时同步）
  func updateClockOffset(serverTime: TimeInterval) {
    clockOffsetSeconds = serverTime - Date.now.timeIntervalSince1970
  }

  func currentClockOffset() -> TimeInterval {
    clockOffsetSeconds
  }

  // MARK: - Private

  private func performSignedRequest(url: URL, allowClockRetry: Bool) async throws -> Data {
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = 15
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    RelayRequestSigner.sign(
      request: &request,
      configuration: configuration,
      clientID: resolveClientID(),
      clockOffsetSeconds: clockOffsetSeconds
    )

    let (data, response) = try await send(request)
    guard let http = response as? HTTPURLResponse else {
      relayClientLogger.error("Invalid HTTP response for \(url.path, privacy: .public)")
      throw RelayClientError.networkFailure("Invalid HTTP response")
    }

    if (200..<300).contains(http.statusCode) {
      let cacheStatus = http.value(forHTTPHeaderField: "X-Oly-Cache") ?? "unknown"
      relayClientLogger.debug("GET \(url.path, privacy: .public) -> \(http.statusCode) [cache=\(cacheStatus, privacy: .public)]")
      return data
    }

    let envelope = try? decoder.decode(RelayErrorEnvelope.self, from: data)
    let code = envelope?.error?.code
    let message = envelope?.error?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
    let reqID = http.value(forHTTPHeaderField: "X-Oly-Request-Id") ?? "-"
    relayClientLogger.error(
      "GET \(url.path, privacy: .public) failed: status=\(http.statusCode), code=\(code ?? "none", privacy: .public), message=\(message, privacy: .public), requestId=\(reqID, privacy: .public)"
    )

    if http.statusCode == 401, code == "ERR_TIMESTAMP_EXPIRED", allowClockRetry {
      let headerServerTime = http.value(forHTTPHeaderField: "X-Oly-Server-Time").flatMap(TimeInterval.init)
      if let serverTime = envelope?.error?.serverTime ?? headerServerTime {
        clockOffsetSeconds = serverTime - Date.now.timeIntervalSince1970
        return try await performSignedRequest(url: url, allowClockRetry: false)
      }
    }

    switch (http.statusCode, code) {
    case (401, "ERR_NONCE_REPLAYED"):
      throw RelayClientError.nonceReplayed
    case (401, _):
      throw RelayClientError.invalidSignature
    case (403, _):
      throw RelayClientError.pathNotAllowed
    case (429, _):
      let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
      throw RelayClientError.rateLimited(retryAfterSeconds: retryAfter)
    default:
      throw RelayClientError.upstreamUnavailable(statusCode: http.statusCode, message: message)
    }
  }

  private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
    do {
      return try await session.data(for: request)
    } catch {
      relayClientLogger.error("Network error for \(request.url?.path ?? "<nil>", privacy: .public): \(error.localizedDescription, privacy: .public)")
      throw RelayClientError.networkFailure(error.localizedDescription)
    }
  }

  private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    do {
      return try decoder.decode(type, from: data)
    } catch {
      relayClientLogger.error("Decoding \(String(describing: type), privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
      throw RelayClientError.decodingFailed(error.localizedDescription)
    }
  }

  private func resolveClientID() -> String {
    if let cachedClientID { return cachedClientID }
    let loaded = clientIDProvider.loadOrCreateClientID()
    cachedClientID = loaded
    return loaded
  }

  private func pruneCacheIfNeeded() {
    guard memoryCache.count > 200 else { return }
    let now = Date.now
    memoryCache = memoryCache.filter { $0.value.expiresAt > now }
  }
}
