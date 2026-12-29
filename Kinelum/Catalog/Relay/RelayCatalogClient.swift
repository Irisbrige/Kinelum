import CryptoKit
import Foundation
import OSLog

private nonisolated let relayClientLogger = Logger(subsystem: "com.irisbrige.Kinelum", category: "relay-client")

nonisolated enum RelayClientError: Error, LocalizedError, Equatable, Sendable {
  case missingSigningSecret
  case invalidURL
  case invalidSignature
  case nonceReplayed
  case pathNotAllowed
  case rateLimited(retryAfterSeconds: Int?)
  case imdbUnavailable(retryAfterSeconds: Int?)
  case danmuUnavailable(retryAfterSeconds: Int?)
  case badRequest(String)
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
    case let .imdbUnavailable(retryAfter):
      if let retryAfter {
        "IMDb ratings dataset is unavailable on Relay. Please retry after \(retryAfter)s."
      } else {
        "IMDb ratings dataset is unavailable on Relay."
      }
    case let .danmuUnavailable(retryAfter):
      if let retryAfter {
        "Danmaku relay is unavailable. Please retry after \(retryAfter)s."
      } else {
        "Danmaku relay is not configured or unavailable."
      }
    case let .badRequest(message):
      "Bad request to Relay: \(message)"
    case let .upstreamUnavailable(statusCode, message):
      "Relay upstream error (\(statusCode)): \(message)"
    case let .decodingFailed(detail):
      "Failed to decode catalog response: \(detail)"
    case let .networkFailure(detail):
      "Network request failed: \(detail)"
    }
  }

  var isTransientOrOffline: Bool {
    switch self {
    case .networkFailure:
      true
    case let .upstreamUnavailable(statusCode, _):
      statusCode >= 500 || statusCode == 0
    default:
      false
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

private nonisolated struct CatalogDiskCacheEnvelope: Codable {
  let storedAt: Date
  let ttlSeconds: TimeInterval
  let payload: Data
}

nonisolated struct RelayIMDbDatasetStatus: Decodable, Equatable, Sendable {
  let ready: Bool
  let titles: Int
  let updatedAt: TimeInterval
}

nonisolated struct RelayDanmuStatus: Decodable, Equatable, Sendable {
  let enabled: Bool
  let upstreams: Int
}

nonisolated struct RelayHealthStatus: Decodable, Equatable, Sendable {
  let status: String
  let ts: TimeInterval
  let imdb: RelayIMDbDatasetStatus?
  let danmu: RelayDanmuStatus?
}

private nonisolated struct IMDbBatchRatingsResponseDTO: Decodable, Sendable {
  struct Entry: Decodable, Sendable {
    let averageRating: Double
    let numVotes: Int
  }

  let ratings: [String: Entry]
}

/// 并发安全的 KinelumRelay HTTP 客户端：
/// - 统一注入 HMAC-SHA256 防重放签名头
/// - 遇到 401 ERR_TIMESTAMP_EXPIRED 自动校准本地时钟偏移并以全新 Nonce 静默重试 1 次
/// - 维护内存 + 磁盘二级 JSON 缓存，并在 Relay 暂时不可达时优雅降级返回本地 stale 磁盘缓存
actor RelayCatalogClient {
  private struct CacheEntry {
    let data: Data
    let expiresAt: Date
  }

  private struct IMDbCacheEntry {
    let rating: IMDbRating?
    let expiresAt: Date
  }

  static let defaultIMDbPositiveCacheTTL: TimeInterval = 12 * 3600
  static let defaultIMDbNegativeCacheTTL: TimeInterval = 24 * 3600
  static let maxIMDbBatchSize = 100

  let configuration: RelayConfiguration
  private let session: URLSession
  private let clientIDProvider: any ClientIDProvider
  private let diskCacheDirectory: URL?
  private let maxDiskCacheBytes: Int64
  private let staleFallbackMaxAgeSeconds: TimeInterval
  private var onOfflineStateChange: (@Sendable (Bool) -> Void)?
  private var isServingOfflineStaleCache = false
  private var cachedClientID: String?
  private var clockOffsetSeconds: TimeInterval = 0
  private var memoryCache: [String: CacheEntry] = [:]
  private var imdbMemoryCache: [String: IMDbCacheEntry] = [:]
  private var diskWritesSincePrune = 0
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()

  init(
    configuration: RelayConfiguration = .fromBundle(),
    session: URLSession = .shared,
    clientIDProvider: any ClientIDProvider = LocalClientIDStore(),
    diskCacheDirectory: URL? = nil,
    enableDiskCache: Bool = true,
    maxDiskCacheBytes: Int64 = 50 * 1024 * 1024,
    staleFallbackMaxAgeSeconds: TimeInterval = 7 * 86_400
  ) {
    self.configuration = configuration
    self.session = session
    self.clientIDProvider = clientIDProvider
    self.maxDiskCacheBytes = maxDiskCacheBytes
    self.staleFallbackMaxAgeSeconds = staleFallbackMaxAgeSeconds

    if enableDiskCache {
      if let diskCacheDirectory {
        self.diskCacheDirectory = diskCacheDirectory
      } else if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
        // 单元测试环境默认禁用共享全局目录，避免跨用例污染；专项磁盘缓存测试可显式传入 diskCacheDirectory
        self.diskCacheDirectory = nil
      } else {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
          ?? FileManager.default.temporaryDirectory
        self.diskCacheDirectory = base.appendingPathComponent("Kinelum/CatalogCache", isDirectory: true)
      }
      if let dir = self.diskCacheDirectory {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      }
    } else {
      self.diskCacheDirectory = nil
    }
  }

  func setOfflineStateHandler(_ handler: (@Sendable (Bool) -> Void)?) {
    onOfflineStateChange = handler
  }

  func currentOfflineFallbackState() -> Bool {
    isServingOfflineStaleCache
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

  /// 执行 `/v1/tmdb/*` JSON GET 请求并解码（内存缓存 → 磁盘新鲜缓存 → 签名网络请求 → 弱网 Stale 磁盘回退）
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

    let diskEnvelope = cacheTTL > 0 ? readDiskEnvelope(for: cacheKey) : nil
    if let diskEnvelope,
       diskEnvelope.storedAt.addingTimeInterval(diskEnvelope.ttlSeconds) > .now,
       let decoded = try? decode(T.self, from: diskEnvelope.payload)
    {
      memoryCache[cacheKey] = CacheEntry(
        data: diskEnvelope.payload,
        expiresAt: diskEnvelope.storedAt.addingTimeInterval(diskEnvelope.ttlSeconds)
      )
      return decoded
    }

    do {
      let data = try await performSignedRequest(url: url, allowClockRetry: true)
      let decoded = try decode(T.self, from: data)
      updateOfflineState(false)

      if cacheTTL > 0 {
        memoryCache[cacheKey] = CacheEntry(data: data, expiresAt: Date.now.addingTimeInterval(cacheTTL))
        pruneMemoryCacheIfNeeded()
        writeDiskEnvelope(
          CatalogDiskCacheEnvelope(storedAt: .now, ttlSeconds: cacheTTL, payload: data),
          for: cacheKey
        )
      }
      return decoded
    } catch let error as RelayClientError where error.isTransientOrOffline {
      // 弱网或 Relay 暂时不可达时，优先回退至 7 天内的本地磁盘缓存
      if let diskEnvelope,
         Date.now.timeIntervalSince(diskEnvelope.storedAt) <= staleFallbackMaxAgeSeconds,
         let fallbackDecoded = try? decode(T.self, from: diskEnvelope.payload)
      {
        updateOfflineState(true)
        relayClientLogger.notice("Serving stale disk cache for \(fullPath, privacy: .public)")
        return fallbackDecoded
      }
      throw error
    }
  }

  /// 校验 IMDb tconst 是否符合服务端路由约束（^tt\d{5,12}$）
  static func isValidIMDbID(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("tt") else { return false }
    let digits = trimmed.dropFirst(2)
    guard (5...12).contains(digits.count) else { return false }
    return digits.allSatisfy { $0.isASCII && $0.isNumber }
  }

  /// 查询单条 IMDb 评分（命中 `/v1/imdb/ratings/{tconst}`）：
  /// - 非法 ID 或 404 未收录返回 nil，并对 404 做负缓存
  /// - 成功响应不会清除 TMDB 目录的离线降级状态
  func fetchIMDbRating(
    id: String,
    cacheTTL: TimeInterval = RelayCatalogClient.defaultIMDbPositiveCacheTTL,
    negativeCacheTTL: TimeInterval = RelayCatalogClient.defaultIMDbNegativeCacheTTL
  ) async throws -> IMDbRating? {
    let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
    guard Self.isValidIMDbID(trimmed) else { return nil }
    guard configuration.isConfigured else {
      throw RelayClientError.missingSigningSecret
    }

    if cacheTTL > 0 || negativeCacheTTL > 0,
       let cached = imdbMemoryCache[trimmed],
       cached.expiresAt > .now
    {
      return cached.rating
    }

    guard var components = URLComponents(url: configuration.baseURL, resolvingAgainstBaseURL: false) else {
      throw RelayClientError.invalidURL
    }
    components.path = "/v1/imdb/ratings/\(trimmed)"
    guard let url = components.url else {
      throw RelayClientError.invalidURL
    }

    do {
      let data = try await performSignedRequest(url: url, allowClockRetry: true, logNotFoundAsDebug: true)
      let rating = try decode(IMDbRating.self, from: data)
      if cacheTTL > 0 {
        imdbMemoryCache[trimmed] = IMDbCacheEntry(
          rating: rating,
          expiresAt: Date.now.addingTimeInterval(cacheTTL)
        )
        pruneIMDbCacheIfNeeded()
      }
      return rating
    } catch let error as RelayClientError {
      if case .upstreamUnavailable(statusCode: 404, _) = error {
        if negativeCacheTTL > 0 {
          imdbMemoryCache[trimmed] = IMDbCacheEntry(
            rating: nil,
            expiresAt: Date.now.addingTimeInterval(negativeCacheTTL)
          )
          pruneIMDbCacheIfNeeded()
        }
        return nil
      }
      throw error
    }
  }

  /// 批量查询 IMDb 评分（命中 `/v1/imdb/ratings?ids=...`）：
  /// - 自动过滤非法 ID、去重并按服务端上限 100 切批
  /// - 缺失 ID 会写入负缓存，避免重复请求
  /// - 成功响应不会清除 TMDB 目录的离线降级状态
  func fetchIMDbRatings(
    ids: [String],
    cacheTTL: TimeInterval = RelayCatalogClient.defaultIMDbPositiveCacheTTL,
    negativeCacheTTL: TimeInterval = RelayCatalogClient.defaultIMDbNegativeCacheTTL
  ) async throws -> [String: IMDbRating] {
    var seen = Set<String>()
    var validIDs: [String] = []
    validIDs.reserveCapacity(ids.count)
    for raw in ids {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard Self.isValidIMDbID(trimmed), seen.insert(trimmed).inserted else { continue }
      validIDs.append(trimmed)
    }
    guard !validIDs.isEmpty else { return [:] }
    guard configuration.isConfigured else {
      throw RelayClientError.missingSigningSecret
    }

    let now = Date.now
    var results: [String: IMDbRating] = [:]
    var missingIDs: [String] = []

    for id in validIDs {
      if (cacheTTL > 0 || negativeCacheTTL > 0),
         let cached = imdbMemoryCache[id],
         cached.expiresAt > now
      {
        if let rating = cached.rating {
          results[id] = rating
        }
      } else {
        missingIDs.append(id)
      }
    }

    guard !missingIDs.isEmpty else { return results }

    var startIndex = 0
    while startIndex < missingIDs.count {
      let endIndex = min(startIndex + Self.maxIMDbBatchSize, missingIDs.count)
      let batch = Array(missingIDs[startIndex..<endIndex])
      startIndex = endIndex

      guard var components = URLComponents(url: configuration.baseURL, resolvingAgainstBaseURL: false) else {
        throw RelayClientError.invalidURL
      }
      components.path = "/v1/imdb/ratings"
      components.queryItems = [URLQueryItem(name: "ids", value: batch.joined(separator: ","))]
      guard let url = components.url else {
        throw RelayClientError.invalidURL
      }

      let data = try await performSignedRequest(url: url, allowClockRetry: true)
      let response = try decode(IMDbBatchRatingsResponseDTO.self, from: data)
      let storedAt = Date.now

      for id in batch {
        if let entry = response.ratings[id] {
          let rating = IMDbRating(id: id, averageRating: entry.averageRating, numVotes: entry.numVotes)
          results[id] = rating
          if cacheTTL > 0 {
            imdbMemoryCache[id] = IMDbCacheEntry(
              rating: rating,
              expiresAt: storedAt.addingTimeInterval(cacheTTL)
            )
          }
        } else if negativeCacheTTL > 0 {
          imdbMemoryCache[id] = IMDbCacheEntry(
            rating: nil,
            expiresAt: storedAt.addingTimeInterval(negativeCacheTTL)
          )
        }
      }
    }

    pruneIMDbCacheIfNeeded()
    return results
  }

  /// 弹幕中继 GET 请求（超时默认 35s，不修改 TMDB 目录离线降级状态）
  func getDanmuData(
    path: String,
    queryItems: [URLQueryItem] = [],
    timeoutInterval: TimeInterval = 35
  ) async throws -> Data {
    guard configuration.isConfigured else {
      throw RelayClientError.missingSigningSecret
    }
    guard path.hasPrefix("/v1/danmu/") else {
      throw RelayClientError.pathNotAllowed
    }
    guard var components = URLComponents(url: configuration.baseURL, resolvingAgainstBaseURL: false) else {
      throw RelayClientError.invalidURL
    }
    components.path = path
    if !queryItems.isEmpty {
      components.queryItems = queryItems
    }
    guard let url = components.url else {
      throw RelayClientError.invalidURL
    }
    return try await performSignedRequest(
      url: url,
      method: "GET",
      body: nil,
      contentType: nil,
      timeoutInterval: timeoutInterval,
      allowClockRetry: true,
      logNotFoundAsDebug: true
    )
  }

  /// 弹幕中继 POST JSON 请求（请求体不参与签名，限制 1 MiB，不修改 TMDB 目录离线降级状态）
  func postDanmuJSON<Body: Encodable & Sendable>(
    path: String,
    queryItems: [URLQueryItem] = [],
    body: Body,
    timeoutInterval: TimeInterval = 35
  ) async throws -> Data {
    guard configuration.isConfigured else {
      throw RelayClientError.missingSigningSecret
    }
    guard path.hasPrefix("/v1/danmu/") else {
      throw RelayClientError.pathNotAllowed
    }
    let bodyData = try encoder.encode(body)
    guard bodyData.count <= 1_048_576 else {
      throw RelayClientError.badRequest("Request body exceeds 1 MiB limit")
    }
    guard var components = URLComponents(url: configuration.baseURL, resolvingAgainstBaseURL: false) else {
      throw RelayClientError.invalidURL
    }
    components.path = path
    if !queryItems.isEmpty {
      components.queryItems = queryItems
    }
    guard let url = components.url else {
      throw RelayClientError.invalidURL
    }
    return try await performSignedRequest(
      url: url,
      method: "POST",
      body: bodyData,
      contentType: "application/json",
      timeoutInterval: timeoutInterval,
      allowClockRetry: true,
      logNotFoundAsDebug: true
    )
  }

  /// 检查 Relay 健康状态并返回服务端 Unix 时间戳
  func checkHealth() async throws -> TimeInterval {
    try await checkHealthStatus().ts
  }

  /// 检查 Relay 健康状态（包含可选的 IMDb 数据集就绪信息，兼容旧版 Relay）
  func checkHealthStatus() async throws -> RelayHealthStatus {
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
    let payload = try decode(RelayHealthStatus.self, from: data)
    clockOffsetSeconds = payload.ts - Date.now.timeIntervalSince1970
    updateOfflineState(false)
    return payload
  }

  func updateClockOffset(serverTime: TimeInterval) {
    clockOffsetSeconds = serverTime - Date.now.timeIntervalSince1970
  }

  func currentClockOffset() -> TimeInterval {
    clockOffsetSeconds
  }

  func diskCacheSizeBytes() -> Int64 {
    guard let dir = diskCacheDirectory else { return 0 }
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: [.fileSizeKey],
      options: [.skipsHiddenFiles]
    ) else { return 0 }
    var total: Int64 = 0
    for url in urls {
      if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        total += Int64(size)
      }
    }
    return total
  }

  func clearDiskCache() {
    memoryCache.removeAll()
    imdbMemoryCache.removeAll()
    guard let dir = diskCacheDirectory else { return }
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }

  // MARK: - Private

  private func updateOfflineState(_ offline: Bool) {
    guard isServingOfflineStaleCache != offline else { return }
    isServingOfflineStaleCache = offline
    onOfflineStateChange?(offline)
  }

  private func diskFileURL(for cacheKey: String) -> URL? {
    guard let dir = diskCacheDirectory else { return nil }
    let digest = SHA256.hash(data: Data(cacheKey.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return dir.appendingPathComponent("\(hex).cache")
  }

  private func readDiskEnvelope(for cacheKey: String) -> CatalogDiskCacheEnvelope? {
    guard let url = diskFileURL(for: cacheKey),
          let raw = try? Data(contentsOf: url),
          let envelope = try? decoder.decode(CatalogDiskCacheEnvelope.self, from: raw)
    else { return nil }
    try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path)
    return envelope
  }

  private func writeDiskEnvelope(_ envelope: CatalogDiskCacheEnvelope, for cacheKey: String) {
    guard let url = diskFileURL(for: cacheKey),
          let encoded = try? encoder.encode(envelope)
    else { return }
    try? encoded.write(to: url, options: .atomic)
    diskWritesSincePrune += 1
    if diskWritesSincePrune >= 25 {
      diskWritesSincePrune = 0
      pruneDiskCacheIfNeeded()
    }
  }

  private func pruneDiskCacheIfNeeded() {
    guard let dir = diskCacheDirectory else { return }
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else { return }

    var entries: [(url: URL, size: Int64, modified: Date)] = []
    var totalBytes: Int64 = 0
    for url in urls {
      let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
      let size = Int64(values?.fileSize ?? 0)
      let mod = values?.contentModificationDate ?? .distantPast
      totalBytes += size
      entries.append((url, size, mod))
    }

    guard totalBytes > maxDiskCacheBytes || entries.count > 500 else { return }
    let targetBytes = Int64(Double(maxDiskCacheBytes) * 0.8)
    let sortedOldestFirst = entries.sorted { $0.modified < $1.modified }
    var remainingCount = entries.count
    for entry in sortedOldestFirst {
      if totalBytes <= targetBytes && remainingCount <= 400 {
        break
      }
      try? fm.removeItem(at: entry.url)
      totalBytes -= entry.size
      remainingCount -= 1
    }
  }

  private func performSignedRequest(
    url: URL,
    method: String = "GET",
    body: Data? = nil,
    contentType: String? = nil,
    timeoutInterval: TimeInterval = 15,
    allowClockRetry: Bool,
    logNotFoundAsDebug: Bool = false
  ) async throws -> Data {
    let upperMethod = method.uppercased()
    var request = URLRequest(url: url)
    request.httpMethod = upperMethod
    request.timeoutInterval = timeoutInterval
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body {
      request.httpBody = body
      request.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
    }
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
      let cacheStatus = http.value(forHTTPHeaderField: "X-Kinelum-Cache") ?? "unknown"
      relayClientLogger.debug("\(upperMethod, privacy: .public) \(url.path, privacy: .public) -> \(http.statusCode) [cache=\(cacheStatus, privacy: .public)]")
      return data
    }

    let envelope = try? decoder.decode(RelayErrorEnvelope.self, from: data)
    let code = envelope?.error?.code
    let message = envelope?.error?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
    let reqID = http.value(forHTTPHeaderField: "X-Kinelum-Request-Id") ?? "-"
    if logNotFoundAsDebug && http.statusCode == 404 {
      relayClientLogger.debug(
        "\(upperMethod, privacy: .public) \(url.path, privacy: .public) -> 404 [code=\(code ?? "none", privacy: .public), requestId=\(reqID, privacy: .public)]"
      )
    } else {
      relayClientLogger.error(
        "\(upperMethod, privacy: .public) \(url.path, privacy: .public) failed: status=\(http.statusCode), code=\(code ?? "none", privacy: .public), message=\(message, privacy: .public), requestId=\(reqID, privacy: .public)"
      )
    }

    if http.statusCode == 401, code == "ERR_TIMESTAMP_EXPIRED", allowClockRetry {
      let headerServerTime = http.value(forHTTPHeaderField: "X-Kinelum-Server-Time").flatMap(TimeInterval.init)
      if let serverTime = envelope?.error?.serverTime ?? headerServerTime {
        clockOffsetSeconds = serverTime - Date.now.timeIntervalSince1970
        return try await performSignedRequest(
          url: url,
          method: upperMethod,
          body: body,
          contentType: contentType,
          timeoutInterval: timeoutInterval,
          allowClockRetry: false,
          logNotFoundAsDebug: logNotFoundAsDebug
        )
      }
    }

    switch (http.statusCode, code) {
    case (400, _):
      throw RelayClientError.badRequest(message)
    case (401, "ERR_NONCE_REPLAYED"):
      throw RelayClientError.nonceReplayed
    case (401, _):
      throw RelayClientError.invalidSignature
    case (403, _):
      throw RelayClientError.pathNotAllowed
    case (429, _):
      let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
      throw RelayClientError.rateLimited(retryAfterSeconds: retryAfter)
    case (503, "ERR_IMDB_UNAVAILABLE"):
      let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
      throw RelayClientError.imdbUnavailable(retryAfterSeconds: retryAfter)
    case (503, "ERR_DANMU_UNAVAILABLE"):
      let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
      throw RelayClientError.danmuUnavailable(retryAfterSeconds: retryAfter)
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

  private func pruneMemoryCacheIfNeeded() {
    guard memoryCache.count > 200 else { return }
    let now = Date.now
    memoryCache = memoryCache.filter { $0.value.expiresAt > now }
  }

  private func pruneIMDbCacheIfNeeded() {
    guard imdbMemoryCache.count > 2_000 else { return }
    let now = Date.now
    imdbMemoryCache = imdbMemoryCache.filter { $0.value.expiresAt > now }
  }
}
