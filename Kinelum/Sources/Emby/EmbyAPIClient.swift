import Foundation
import OSLog

private nonisolated let embyLogger = Logger(subsystem: "com.irisbrige.Kinelum", category: "emby-api")

nonisolated enum EmbyAPIError: Error, LocalizedError, Equatable, Sendable, MediaSourceAuthClassifiable {
  case invalidURL
  case missingUserID
  case unauthorized
  case httpFailure(statusCode: Int, message: String)
  case structuredFailure(statusCode: Int, code: String?, message: String, retryAfterSeconds: Int?)
  case networkFailure(String)
  case decodingFailure(String)

  var isAuthenticationExpired: Bool {
    self == .unauthorized
  }

  var errorDescription: String? {
    switch self {
    case .invalidURL:
      "Invalid Emby server URL."
    case .missingUserID:
      "Missing Emby user ID. Please authenticate or re-verify your server connection."
    case .unauthorized:
      "Emby authentication failed or token expired (401)."
    case let .httpFailure(code, message):
      "Emby server returned HTTP \(code): \(message)"
    case let .structuredFailure(statusCode, code, message, _):
      if let code, !code.isEmpty {
        "Server returned HTTP \(statusCode) (\(code)): \(message)"
      } else {
        "Server returned HTTP \(statusCode): \(message)"
      }
    case let .networkFailure(detail):
      "Unable to reach Emby server: \(detail)"
    case let .decodingFailure(detail):
      "Failed to decode Emby response: \(detail)"
    }
  }
}

/// 并发安全的 Emby REST API 客户端
actor EmbyAPIClient {
  private let session: URLSession
  private let deviceID: String
  private let decoder = JSONDecoder()

  init(
    session: URLSession = .shared,
    deviceID: String = LocalClientIDStore(service: "com.irisbrige.Kinelum.emby.deviceid").loadOrCreateClientID()
  ) {
    self.session = session
    self.deviceID = deviceID
  }

  func authorizationHeader(userID: String? = nil) -> String {
    var parts = [
      #"MediaBrowser Client="Kinelum""#,
      #"Device="Apple""#,
      #"DeviceId="\#(deviceID)""#,
      #"Version="1.0""#,
    ]
    if let userID, !userID.isEmpty {
      parts.append(#"UserId="\#(userID)""#)
    }
    return parts.joined(separator: ", ")
  }

  func authHeaders(secret: MediaSourceSecret) -> [String: String] {
    var headers = secret.customHeaders
    headers["X-Emby-Token"] = secret.accessToken
    headers["X-Emby-Authorization"] = authorizationHeader(userID: secret.userID)
    return headers
  }

  /// 使用用户名与密码登录 Emby，返回 AccessToken 与 User
  func authenticateByName(
    baseURL: URL,
    username: String,
    password: String
  ) async throws -> EmbyAuthResponseDTO {
    let url = try buildURL(baseURL: baseURL, path: "/emby/Users/AuthenticateByName")
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 12
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue(authorizationHeader(), forHTTPHeaderField: "X-Emby-Authorization")

    let payload: [String: String] = ["Username": username, "Pw": password]
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)

    let data = try await execute(request)
    return try decode(EmbyAuthResponseDTO.self, from: data)
  }

  func fetchSystemInfo(baseURL: URL, secret: MediaSourceSecret) async throws -> EmbySystemInfoDTO {
    let url = try buildURL(baseURL: baseURL, path: "/emby/System/Info")
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbySystemInfoDTO.self, from: data)
  }

  func fetchUsers(baseURL: URL, secret: MediaSourceSecret) async throws -> [EmbyUserDTO] {
    let url = try buildURL(baseURL: baseURL, path: "/emby/Users")
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode([EmbyUserDTO].self, from: data)
  }

  func fetchUser(
    baseURL: URL,
    userID: String,
    secret: MediaSourceSecret
  ) async throws -> EmbyUserDTO {
    let url = try buildURL(baseURL: baseURL, path: "/emby/Users/\(userID)")
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyUserDTO.self, from: data)
  }

  func fetchServerDomains(
    baseURL: URL,
    secret: MediaSourceSecret
  ) async throws -> [EmbyServerDomainDTO] {
    let url = try buildURL(baseURL: baseURL, path: "/emby/System/Ext/ServerDomains")
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyServerDomainsResponseDTO.self, from: data).data ?? []
  }

  func fetchItemDetail(
    baseURL: URL,
    userID: String,
    itemID: String,
    secret: MediaSourceSecret,
    includeChaptersField: Bool = true
  ) async throws -> EmbyItemDTO {
    let queryItems = includeChaptersField ? [URLQueryItem(name: "Fields", value: "Chapters")] : []
    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Users/\(userID)/Items/\(itemID)",
      queryItems: queryItems
    )
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemDTO.self, from: data)
  }

  func fetchSeasons(
    baseURL: URL,
    seriesID: String,
    secret: MediaSourceSecret
  ) async throws -> [EmbyItemDTO] {
    let url = try buildURL(baseURL: baseURL, path: "/emby/Shows/\(seriesID)/Seasons")
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data).items
  }

  func fetchUserViews(
    baseURL: URL,
    userID: String,
    secret: MediaSourceSecret
  ) async throws -> [EmbyItemDTO] {
    let url = try buildURL(baseURL: baseURL, path: "/emby/Users/\(userID)/Views")
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data).items
  }

  func fetchGenres(
    baseURL: URL,
    userID: String,
    parentID: String?,
    secret: MediaSourceSecret
  ) async throws -> [EmbyItemDTO] {
    var queryItems = [
      URLQueryItem(name: "UserId", value: userID),
      URLQueryItem(name: "Recursive", value: "true"),
      URLQueryItem(name: "SortBy", value: "SortName"),
      URLQueryItem(name: "SortOrder", value: "Ascending"),
    ]
    if let parentID {
      queryItems.append(URLQueryItem(name: "ParentId", value: parentID))
    }
    let url = try buildURL(baseURL: baseURL, path: "/emby/Genres", queryItems: queryItems)
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data).items
  }

  func fetchGenresPage(
    baseURL: URL,
    secret: MediaSourceSecret,
    startIndex: Int = 0,
    limit: Int = 200
  ) async throws -> EmbyItemsResponseDTO {
    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Genres",
      queryItems: [
        URLQueryItem(name: "StartIndex", value: String(max(startIndex, 0))),
        URLQueryItem(name: "Limit", value: String(min(max(limit, 1), 200))),
      ]
    )
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data)
  }

  func fetchItemsPage(
    baseURL: URL,
    userID: String,
    secret: MediaSourceSecret,
    queryItems: [URLQueryItem]
  ) async throws -> EmbyItemsResponseDTO {
    let url = try buildURL(baseURL: baseURL, path: "/emby/Users/\(userID)/Items", queryItems: queryItems)
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data)
  }

  func fetchItems(
    baseURL: URL,
    userID: String,
    secret: MediaSourceSecret,
    queryItems: [URLQueryItem]
  ) async throws -> [EmbyItemDTO] {
    try await fetchItemsPage(
      baseURL: baseURL,
      userID: userID,
      secret: secret,
      queryItems: queryItems
    ).items
  }

  func itemPrimaryImageURL(
    baseURL: URL,
    itemID: String,
    tag: String?,
    maxWidth: Int = 400
  ) -> URL? {
    var query = [URLQueryItem(name: "maxWidth", value: String(maxWidth))]
    if let tag, !tag.isEmpty {
      query.append(URLQueryItem(name: "tag", value: tag))
    }
    return try? buildURL(baseURL: baseURL, path: "/emby/Items/\(itemID)/Images/Primary", queryItems: query)
  }

  func fetchEpisodes(
    baseURL: URL,
    seriesID: String,
    season: Int,
    userID: String,
    secret: MediaSourceSecret,
    startIndex: Int? = nil,
    limit: Int? = nil
  ) async throws -> [EmbyItemDTO] {
    try await fetchEpisodesPage(
      baseURL: baseURL,
      seriesID: seriesID,
      season: season,
      userID: userID,
      secret: secret,
      startIndex: startIndex,
      limit: limit
    ).items
  }

  func fetchEpisodesPage(
    baseURL: URL,
    seriesID: String,
    season: Int,
    userID: String,
    secret: MediaSourceSecret,
    startIndex: Int? = nil,
    limit: Int? = nil
  ) async throws -> EmbyItemsResponseDTO {
    var queryItems = [
      URLQueryItem(name: "Season", value: String(season)),
      URLQueryItem(name: "UserId", value: userID),
      URLQueryItem(name: "Fields", value: "MediaSources,ProviderIds,UserData,Chapters"),
    ]
    if let startIndex {
      queryItems.append(URLQueryItem(name: "StartIndex", value: String(max(startIndex, 0))))
    }
    if let limit {
      queryItems.append(URLQueryItem(name: "Limit", value: String(max(limit, 1))))
    }
    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Shows/\(seriesID)/Episodes",
      queryItems: queryItems
    )
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data)
  }

  func fetchPlaybackInfo(
    baseURL: URL,
    itemID: String,
    userID: String,
    mediaSourceID: String?,
    secret: MediaSourceSecret,
    playbackUserAgent: String? = nil,
    useMinimalBody: Bool = false
  ) async throws -> EmbyPlaybackInfoResponseDTO {
    let trimmedSourceID = mediaSourceID?.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedSourceID = (trimmedSourceID?.isEmpty == false) ? trimmedSourceID : nil

    let queryItems: [URLQueryItem]
    let payload: [String: Any]
    if useMinimalBody {
      // Drivemby POST 从 JSON body 读取参数，避免与 query string 重复校验冲突
      queryItems = []
      var body: [String: Any] = ["UserId": userID]
      if let normalizedSourceID {
        body["MediaSourceId"] = normalizedSourceID
      }
      if let playbackUserAgent, !playbackUserAgent.isEmpty {
        body["PlaybackUserAgent"] = playbackUserAgent
      }
      payload = body
    } else {
      var items = [
        URLQueryItem(name: "UserId", value: userID),
        URLQueryItem(name: "IsPlayback", value: "true"),
        URLQueryItem(name: "AutoOpenLiveStream", value: "true"),
      ]
      if let normalizedSourceID {
        items.append(URLQueryItem(name: "MediaSourceId", value: normalizedSourceID))
      }
      if let playbackUserAgent, !playbackUserAgent.isEmpty {
        items.append(URLQueryItem(name: "PlaybackUserAgent", value: playbackUserAgent))
      }
      queryItems = items

      var body: [String: Any] = [
        "DeviceProfile": [
          "Name": "Kinelum",
          "MaxStreamingBitrate": 140_000_000,
          "DirectPlayProfiles": [
            ["Type": "Video"],
            ["Type": "Audio"],
          ],
        ],
      ]
      if let playbackUserAgent, !playbackUserAgent.isEmpty {
        body["PlaybackUserAgent"] = playbackUserAgent
      }
      payload = body
    }

    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Items/\(itemID)/PlaybackInfo",
      queryItems: queryItems
    )
    var request = makeAuthorizedRequest(url: url, secret: secret, method: "POST")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
    let data = try await execute(request)
    return try decode(EmbyPlaybackInfoResponseDTO.self, from: data)
  }

  func fetchResumeItems(
    baseURL: URL,
    userID: String,
    secret: MediaSourceSecret,
    limit: Int = 20
  ) async throws -> [EmbyItemDTO] {
    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Users/\(userID)/Items/Resume",
      queryItems: [
        URLQueryItem(name: "Limit", value: String(limit)),
        URLQueryItem(name: "Recursive", value: "true"),
        URLQueryItem(name: "Fields", value: "ProviderIds,UserData"),
        URLQueryItem(name: "MediaTypes", value: "Video"),
      ]
    )
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data).items
  }

  func reportPlayback(
    baseURL: URL,
    userID: String,
    secret: MediaSourceSecret,
    report: PlaybackProgressReport
  ) async {
    let ticks = Int64(max(report.positionSeconds, 0) * 10_000_000)
    let endpoint: String
    switch report.event {
    case .started: endpoint = "/emby/Sessions/Playing"
    case .progress, .paused: endpoint = "/emby/Sessions/Playing/Progress"
    case .stopped: endpoint = "/emby/Sessions/Playing/Stopped"
    }

    guard let url = try? buildURL(baseURL: baseURL, path: endpoint) else { return }
    var request = makeAuthorizedRequest(url: url, secret: secret, method: "POST")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")

    var body: [String: Any] = [
      "ItemId": report.remoteItemID,
      "MediaSourceId": report.mediaSourceID,
      "PositionTicks": ticks,
      "IsPaused": report.isPaused,
    ]
    if let playSessionID = report.playSessionID {
      body["PlaySessionId"] = playSessionID
    }
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)
    _ = try? await execute(request)

    if report.durationSeconds > 0, (report.positionSeconds / report.durationSeconds) >= 0.90 {
      if let playedURL = try? buildURL(baseURL: baseURL, path: "/emby/Users/\(userID)/PlayedItems/\(report.remoteItemID)") {
        let playedReq = makeAuthorizedRequest(url: playedURL, secret: secret, method: "POST")
        _ = try? await execute(playedReq)
      }
    }
  }

  func directPlayURL(
    baseURL: URL,
    itemID: String,
    mediaSourceID: String?,
    token: String,
    containerExtension: String? = nil
  ) throws -> URL {
    let suffix = containerExtension.map { ".\($0)" } ?? ""
    var queryItems = [
      URLQueryItem(name: "Static", value: "true"),
      URLQueryItem(name: "DeviceId", value: deviceID),
      URLQueryItem(name: "api_key", value: token),
    ]
    if let mediaSourceID = mediaSourceID?.trimmingCharacters(in: .whitespacesAndNewlines),
       !mediaSourceID.isEmpty
    {
      queryItems.append(URLQueryItem(name: "MediaSourceId", value: mediaSourceID))
    }
    return try buildURL(
      baseURL: baseURL,
      path: "/emby/Videos/\(itemID)/stream\(suffix)",
      queryItems: queryItems
    )
  }

  func externalSubtitleURL(
    baseURL: URL,
    itemID: String,
    mediaSourceID: String,
    streamIndex: Int,
    codec: String,
    deliveryPath: String?
  ) -> URL? {
    if let deliveryPath, !deliveryPath.isEmpty {
      if deliveryPath.hasPrefix("http://") || deliveryPath.hasPrefix("https://") {
        return URL(string: deliveryPath)
      }
      return try? buildURL(baseURL: baseURL, path: deliveryPath)
    }
    let ext = codec.lowercased()
    return try? buildURL(
      baseURL: baseURL,
      path: "/emby/Videos/\(itemID)/\(mediaSourceID)/Subtitles/\(streamIndex)/Stream.\(ext)"
    )
  }

  /// 判断目标 URL 与服务器 baseURL 是否同源（scheme + host + effective port）
  nonisolated static func isSameOrigin(_ url: URL, as baseURL: URL) -> Bool {
    guard let lhsScheme = url.scheme?.lowercased(),
          let rhsScheme = baseURL.scheme?.lowercased(),
          lhsScheme == rhsScheme,
          let lhsHost = url.host?.lowercased(),
          let rhsHost = baseURL.host?.lowercased(),
          lhsHost == rhsHost
    else { return false }
    let lhsPort = url.port ?? (lhsScheme == "https" ? 443 : 80)
    let rhsPort = baseURL.port ?? (rhsScheme == "https" ? 443 : 80)
    return lhsPort == rhsPort
  }

  /// 合并播放请求头：仅在目标 URL 与服务器同源时附加服务器鉴权头，避免向第三方 CDN 泄漏 Token。
  nonisolated static func mergedPlaybackHeaders(
    targetURL: URL,
    baseURL: URL,
    requiredHeaders: [String: String]?,
    authHeaders: [String: String],
    defaultUserAgent: String? = nil
  ) -> [String: String] {
    var headers: [String: String] = isSameOrigin(targetURL, as: baseURL) ? authHeaders : [:]
    if let requiredHeaders {
      for (key, value) in requiredHeaders {
        // 以 requiredHeaders 覆盖同键（大小写不敏感）
        if let existingKey = headers.keys.first(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) {
          headers.removeValue(forKey: existingKey)
        }
        headers[key] = value
      }
    }
    if let defaultUserAgent,
       !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame })
    {
      headers["User-Agent"] = defaultUserAgent
    }
    return headers
  }

  // MARK: - Private

  private func buildURL(
    baseURL: URL,
    path: String,
    queryItems: [URLQueryItem] = []
  ) throws -> URL {
    guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
      throw EmbyAPIError.invalidURL
    }
    let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
    var cleanSubpath = path.hasPrefix("/") ? path : "/\(path)"
    if basePath.lowercased().hasSuffix("/emby"), cleanSubpath.lowercased().hasPrefix("/emby/") {
      cleanSubpath = String(cleanSubpath.dropFirst("/emby".count))
    }
    components.path = basePath + cleanSubpath
    if !queryItems.isEmpty {
      components.queryItems = queryItems
    }
    guard let url = components.url else {
      throw EmbyAPIError.invalidURL
    }
    return url
  }

  private func makeAuthorizedRequest(
    url: URL,
    secret: MediaSourceSecret,
    method: String = "GET"
  ) -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.timeoutInterval = 10
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    for (key, value) in authHeaders(secret: secret) {
      request.setValue(value, forHTTPHeaderField: key)
    }
    return request
  }

  private func execute(_ request: URLRequest) async throws -> Data {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      embyLogger.error("Emby network error: \(error.localizedDescription, privacy: .public)")
      throw EmbyAPIError.networkFailure(error.localizedDescription)
    }

    guard let http = response as? HTTPURLResponse else {
      throw EmbyAPIError.networkFailure("Invalid HTTP response")
    }
    if http.statusCode == 401 {
      throw EmbyAPIError.unauthorized
    }
    guard (200..<300).contains(http.statusCode) else {
      let method = request.httpMethod ?? "GET"
      let path = request.url?.path ?? ""
      let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
      if let envelope = try? decoder.decode(EmbyStructuredErrorEnvelopeDTO.self, from: data),
         let detail = envelope.error,
         let message = detail.message?.trimmingCharacters(in: .whitespacesAndNewlines),
         !message.isEmpty
      {
        embyLogger.error(
          "API error \(method, privacy: .public) \(path, privacy: .public) -> HTTP \(http.statusCode, privacy: .public) code=\(detail.code ?? "-", privacy: .public)"
        )
        throw EmbyAPIError.structuredFailure(
          statusCode: http.statusCode,
          code: detail.code,
          message: message,
          retryAfterSeconds: retryAfter
        )
      }
      embyLogger.error("API error \(method, privacy: .public) \(path, privacy: .public) -> HTTP \(http.statusCode, privacy: .public)")
      let msg = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
      throw EmbyAPIError.httpFailure(statusCode: http.statusCode, message: msg)
    }
    return data
  }

  private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    do {
      return try decoder.decode(type, from: data)
    } catch {
      throw EmbyAPIError.decodingFailure(error.localizedDescription)
    }
  }
}
