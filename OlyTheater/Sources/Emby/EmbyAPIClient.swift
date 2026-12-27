import Foundation
import OSLog

private nonisolated let embyLogger = Logger(subsystem: "com.irisbrige.OlyTheater", category: "emby-api")

nonisolated enum EmbyAPIError: Error, LocalizedError, Equatable, Sendable, MediaSourceAuthClassifiable {
  case invalidURL
  case missingUserID
  case unauthorized
  case httpFailure(statusCode: Int, message: String)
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
    deviceID: String = LocalClientIDStore(service: "com.irisbrige.OlyTheater.emby.deviceid").loadOrCreateClientID()
  ) {
    self.session = session
    self.deviceID = deviceID
  }

  func authorizationHeader(userID: String? = nil) -> String {
    var parts = [
      #"MediaBrowser Client="OlyTheater""#,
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

  func fetchItemDetail(
    baseURL: URL,
    userID: String,
    itemID: String,
    secret: MediaSourceSecret
  ) async throws -> EmbyItemDTO {
    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Users/\(userID)/Items/\(itemID)",
      queryItems: [URLQueryItem(name: "Fields", value: "Chapters")]
    )
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemDTO.self, from: data)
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
    secret: MediaSourceSecret
  ) async throws -> [EmbyItemDTO] {
    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Shows/\(seriesID)/Episodes",
      queryItems: [
        URLQueryItem(name: "Season", value: String(season)),
        URLQueryItem(name: "UserId", value: userID),
        URLQueryItem(name: "Fields", value: "MediaSources,ProviderIds,UserData,Chapters"),
      ]
    )
    let request = makeAuthorizedRequest(url: url, secret: secret)
    let data = try await execute(request)
    return try decode(EmbyItemsResponseDTO.self, from: data).items
  }

  func fetchPlaybackInfo(
    baseURL: URL,
    itemID: String,
    userID: String,
    mediaSourceID: String,
    secret: MediaSourceSecret
  ) async throws -> EmbyPlaybackInfoResponseDTO {
    let url = try buildURL(
      baseURL: baseURL,
      path: "/emby/Items/\(itemID)/PlaybackInfo",
      queryItems: [
        URLQueryItem(name: "UserId", value: userID),
        URLQueryItem(name: "MediaSourceId", value: mediaSourceID),
        URLQueryItem(name: "IsPlayback", value: "true"),
        URLQueryItem(name: "AutoOpenLiveStream", value: "true"),
      ]
    )
    var request = makeAuthorizedRequest(url: url, secret: secret, method: "POST")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let profilePayload: [String: Any] = [
      "DeviceProfile": [
        "Name": "OlyTheater",
        "MaxStreamingBitrate": 140_000_000,
        "DirectPlayProfiles": [
          ["Type": "Video"],
          ["Type": "Audio"],
        ],
      ],
    ]
    request.httpBody = try JSONSerialization.data(withJSONObject: profilePayload)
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
    mediaSourceID: String,
    token: String,
    containerExtension: String? = nil
  ) throws -> URL {
    let suffix = containerExtension.map { ".\($0)" } ?? ""
    return try buildURL(
      baseURL: baseURL,
      path: "/emby/Videos/\(itemID)/stream\(suffix)",
      queryItems: [
        URLQueryItem(name: "Static", value: "true"),
        URLQueryItem(name: "MediaSourceId", value: mediaSourceID),
        URLQueryItem(name: "DeviceId", value: deviceID),
        URLQueryItem(name: "api_key", value: token),
      ]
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
    let cleanSubpath = path.hasPrefix("/") ? path : "/\(path)"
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
