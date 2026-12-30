import Foundation
import KineModel
@testable import Kinelum
import Testing

private final class DrivembyMockURLProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let handler = Self.handler else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
      return
    }
    do {
      let (response, data) = try handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

@Suite(.serialized)
struct DrivembySourceProviderTests {
  private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DrivembyMockURLProtocol.self]
    return URLSession(configuration: config)
  }

  private func makeConfig(
    id: UUID = UUID(),
    baseURLString: String = "https://drivemby.com",
    libraries: [String] = []
  ) throws -> MediaSourceConfig {
    MediaSourceConfig(
      id: id,
      kind: .drivemby,
      displayName: "Drivemby Cloud",
      baseURL: try #require(URL(string: baseURLString)),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: false,
      enablePlayableIndex: true,
      includedLibraryIDs: libraries
    )
  }

  private func makeSecret(userID: String? = "u-drivemby-1") -> MediaSourceSecret {
    MediaSourceSecret(
      accessToken: "dmb-session-token-123",
      userID: userID,
      username: "viewer@example.com"
    )
  }

  @Test func strictlyReadOnlyMethodsMakeZeroHTTPRequests() async throws {
    let lock = NSLock()
    var requestCount = 0
    DrivembyMockURLProtocol.handler = { request in
      lock.withLock { requestCount += 1 }
      return (HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let config = try makeConfig()
    let secret = makeSecret()

    let events: [PlaybackReportEvent] = [.started, .progress, .paused, .stopped]
    for event in events {
      await provider.reportPlaybackProgress(
        PlaybackProgressReport(
          remoteItemID: "item-1",
          mediaSourceID: "ms-1",
          playSessionID: "sess-1",
          positionSeconds: 120,
          durationSeconds: 3600,
          isPaused: false,
          event: event
        ),
        config: config,
        secret: secret
      )
    }
    let resume = try await provider.fetchContinueWatching(config: config, secret: secret)
    #expect(resume.isEmpty)
    #expect(lock.withLock { requestCount } == 0)
  }

  @Test func deduplicatesEmbyPrefixAndTestConnectionUsesUserByID() async throws {
    var seenPaths: [String] = []
    DrivembyMockURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      seenPaths.append(path)
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!

      if path == "/emby/System/Info" {
        return (resp, Data(#"{"ServerName":"Drivemby","Version":"4.8.10.0","ProductName":"Drivemby"}"#.utf8))
      }
      if path == "/emby/Users/u-drivemby-1" {
        return (resp, Data(#"{"Id":"u-drivemby-1","Name":"viewer@example.com"}"#.utf8))
      }
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let config = try makeConfig(baseURLString: "https://drivemby.com/emby")
    let info = try await provider.testConnection(config: config, secret: makeSecret())

    #expect(info.serverName == "Drivemby")
    #expect(info.serverVersion == "4.8.10.0")
    #expect(info.userDisplayName == "viewer@example.com")
    #expect(seenPaths == ["/emby/System/Info", "/emby/Users/u-drivemby-1"])
    #expect(!seenPaths.contains("/emby/Users"))
  }

  @Test func resolvesMovieStreamsWithOriginAndFilenameFallbackSpecs() async throws {
    var capturedQuery: [String: String] = [:]
    DrivembyMockURLProtocol.handler = { request in
      let comps = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
      for item in comps.queryItems ?? [] {
        capturedQuery[item.name] = item.value ?? ""
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      let json = """
      {
        "Items": [
          {
            "Id": "m-1",
            "Name": "Dune: Part Two",
            "Type": "Movie",
            "ProductionYear": 2024,
            "MediaSources": [
              {
                "Id": "ms-115",
                "Name": "Dune.Part.Two.2024.2160p.DV.HDR10+.HEVC.TrueHD.Atmos.mkv",
                "Container": "mkv",
                "Size": 64000000000,
                "MediaStreams": [],
                "Origin": {
                  "Drive": "115 网盘",
                  "Directory": "/电影/沙丘2 (2024)",
                  "FileName": "Dune.Part.Two.2024.2160p.DV.HDR10+.HEVC.TrueHD.Atmos.mkv"
                }
              }
            ]
          }
        ],
        "TotalRecordCount": 1
      }
      """
      return (resp, Data(json.utf8))
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let context = MediaLookupContext(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 693134),
      imdbID: "tt15239678",
      title: "Dune: Part Two",
      releaseYear: 2024
    )
    let streams = try await provider.resolveMovieStreams(context: context, config: try makeConfig(), secret: makeSecret())

    #expect(capturedQuery["AnyProviderIdEquals"] == "Tmdb.693134,Imdb.tt15239678")
    #expect(capturedQuery["GroupItemsIntoCollections"] == "false")
    #expect(streams.count == 1)
    #expect(streams[0].sourceKind == .drivemby)
    #expect(streams[0].originLabel == "115 网盘")
    #expect(streams[0].fileName == "Dune.Part.Two.2024.2160p.DV.HDR10+.HEVC.TrueHD.Atmos.mkv")
    #expect(streams[0].resolutionBadge == "4K")
    #expect(streams[0].videoCodec == "HEVC")
    #expect(streams[0].hdrFormat == "HDR10+")
    #expect(streams[0].audioSummary == "TrueHD Atmos")
  }

  @Test func paginatesSeasonEpisodesBeyondTwoHundred() async throws {
    var episodeStarts: [String] = []
    DrivembyMockURLProtocol.handler = { request in
      let comps = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
      let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!

      if comps.path == "/emby/Users/u-drivemby-1/Items" {
        return (resp, Data(#"{"Items":[{"Id":"series-1","Name":"Long Anime","Type":"Series","ProviderIds":{"Tmdb":"12345"}}],"TotalRecordCount":1}"#.utf8))
      }
      if comps.path == "/emby/Shows/series-1/Episodes" {
        #expect(q["Limit"] == "200")
        let start = Int(q["StartIndex"] ?? "0") ?? 0
        episodeStarts.append(String(start))
        let count = start == 0 ? 200 : 12
        let items = (0..<count).map { offset -> [String: Any] in
          let epNum = start + offset + 1
          return [
            "Id": "ep-\(epNum)",
            "Name": "Episode \(epNum)",
            "Type": "Episode",
            "ParentIndexNumber": 1,
            "IndexNumber": epNum,
            "MediaSources": [
              ["Id": "ms-\(epNum)", "Name": "Show.S01E\(epNum).1080p.H264.mkv", "Container": "mkv"],
            ],
          ]
        }
        let body: [String: Any] = ["Items": items, "TotalRecordCount": 212]
        return (resp, try JSONSerialization.data(withJSONObject: body))
      }
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let context = MediaLookupContext(canonicalID: CanonicalMediaID(kind: .tv, tmdbID: 12345), title: "Long Anime")
    let map = try #require(try await provider.resolveSeasonEpisodeStreams(context: context, season: 1, config: try makeConfig(), secret: makeSecret()))

    #expect(episodeStarts == ["0", "200"])
    #expect(map.count == 212)
    #expect(map[212]?.first?.resolutionBadge == "1080p")
  }

  @Test func buildPlaybackTicketIsolatesExternalCDNHeadersAndRejectsSMB() async throws {
    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let config = try makeConfig()
    let secret = makeSecret()
    let baseStream = ResolvedStream(
      id: "s1",
      sourceID: config.id,
      sourceName: config.displayName,
      sourceKind: .drivemby,
      remoteItemID: "item-1",
      mediaSourceID: "ms-1",
      displayLabel: "Movie.mkv",
      container: "MKV",
      width: 3840,
      height: 2160,
      videoCodec: "HEVC",
      hdrFormat: nil,
      audioSummary: nil,
      bitRate: nil,
      fileSizeBytes: nil,
      latencyMs: 20
    )

    // 1. External CDN must NOT receive X-Emby-Token / X-Emby-Authorization
    var capturedBody: [String: Any]?
    var capturedQuery: String?
    DrivembyMockURLProtocol.handler = { request in
      capturedQuery = request.url?.query
      if let body = request.httpBody {
        capturedBody = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
      } else if let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
          let read = stream.read(&buf, maxLength: buf.count)
          if read > 0 { data.append(buf, count: read) } else { break }
        }
        capturedBody = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      let json = """
      {
        "PlaySessionId": "0123456789abcdef0123456789abcdef",
        "MediaSources": [
          {
            "Id": "ms-1",
            "Protocol": "Http",
            "DirectStreamUrl": "https://cdn.115.example/video.mkv?sig=xyz",
            "RequiredHttpHeaders": {
              "User-Agent": "115Browser/1.0",
              "Referer": "https://115.com/"
            }
          }
        ]
      }
      """
      return (resp, Data(json.utf8))
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let externalTicket = try await provider.buildPlaybackTicket(for: baseStream, config: config, secret: secret)
    #expect(capturedQuery == nil)
    #expect(capturedBody?["UserId"] as? String == secret.userID)
    #expect(capturedBody?["MediaSourceId"] as? String == "ms-1")
    #expect(capturedBody?["PlaybackUserAgent"] as? String == DrivembySourceProvider.playbackUserAgent)
    #expect(externalTicket.playbackSource.url.absoluteString == "https://cdn.115.example/video.mkv?sig=xyz")
    #expect(externalTicket.playbackSource.httpHeaders["User-Agent"] == "115Browser/1.0")
    #expect(externalTicket.playbackSource.httpHeaders["Referer"] == "https://115.com/")
    #expect(externalTicket.playbackSource.httpHeaders["X-Emby-Token"] == nil)
    #expect(externalTicket.playbackSource.httpHeaders["X-Emby-Authorization"] == nil)

    // 2. Same-origin URL keeps auth headers
    DrivembyMockURLProtocol.handler = { request in
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      let json = """
      {
        "PlaySessionId": "abcdef0123456789abcdef0123456789",
        "MediaSources": [
          {
            "Id": "ms-1",
            "Protocol": "Http",
            "DirectStreamUrl": "https://drivemby.com/proxy/video.mkv"
          }
        ]
      }
      """
      return (resp, Data(json.utf8))
    }
    let sameOriginTicket = try await provider.buildPlaybackTicket(for: baseStream, config: config, secret: secret)
    #expect(sameOriginTicket.playbackSource.httpHeaders["X-Emby-Token"] == secret.accessToken)
    #expect(sameOriginTicket.playbackSource.httpHeaders["User-Agent"] == DrivembySourceProvider.playbackUserAgent)

    // 3. SMB source throws unsupportedSMBSource
    DrivembyMockURLProtocol.handler = { request in
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      let json = """
      {
        "PlaySessionId": "fedcba9876543210fedcba9876543210",
        "MediaSources": [
          {
            "Id": "ms-1",
            "Protocol": "File",
            "Path": "smb://nas.local/Movies/Avatar.mkv"
          }
        ]
      }
      """
      return (resp, Data(json.utf8))
    }
    await #expect(throws: DrivembyError.unsupportedSMBSource) {
      _ = try await provider.buildPlaybackTicket(for: baseStream, config: config, secret: secret)
    }
  }

  @Test func mapsStructuredErrorCodesAndBrowseQueriesOmitUnsupportedParams() async throws {
    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let config = try makeConfig()
    let secret = makeSecret()

    let cases: [(Int, String, String, DrivembyError)] = [
      (401, "unauthorized", "bad token", .unauthorized),
      (403, "vip_required", "需要会员", .subscriptionOrTrialLimit("需要会员")),
      (409, "reauth_required", "网盘授权过期", .driveReauthRequired("网盘授权过期")),
      (409, "smb_source", "SMB", .unsupportedSMBSource),
      (429, "rate_limited", "太快了", .rateLimited(retryAfterSeconds: 15, message: "太快了")),
      (502, "drive_error", "网盘故障", .upstreamDriveFailure("网盘故障")),
    ]

    for (status, code, message, expected) in cases {
      DrivembyMockURLProtocol.handler = { request in
        var headers: [String: String] = [:]
        if status == 429 { headers["Retry-After"] = "15" }
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        let body = #"{"error":{"code":"\#(code)","message":"\#(message)"}}"#
        return (resp, Data(body.utf8))
      }
      do {
        _ = try await provider.fetchLibraries(config: config, secret: secret)
        Issue.record("Expected error \(expected) for status \(status)")
      } catch let err as DrivembyError {
        #expect(err == expected)
        #expect(err.isAuthenticationExpired == (status == 401))
      }
    }
    DrivembyMockURLProtocol.handler = nil

    var filter = SourceBrowseFilter.default
    filter.sort = .topRated
    filter.era = .decade2020s
    filter.rating = .eight
    filter.watchState = .unwatched
    filter.genre = "Sci-Fi"

    let queryItems = DrivembySourceProvider.browseQueryItems(
      parentID: "lib-1",
      parentKind: .library,
      startIndex: 0,
      limit: 500,
      filter: filter
    )
    let map = Dictionary(uniqueKeysWithValues: queryItems.map { ($0.name, $0.value ?? "") })
    #expect(map["Limit"] == "200")
    #expect(map["SortBy"] == "SortName")
    #expect(map["Filters"] == "IsUnplayed")
    #expect(map["Genres"] == "Sci-Fi")
    #expect(map["Years"] == nil)
    #expect(map["MaxPremiereDate"] == nil)
    #expect(map["MinCommunityRating"] == nil)
  }

  @Test func fetchPlayableCanonicalKeysPaginatesWithLimit200AndDisablesCollectionGrouping() async throws {
    var seenQueries: [[String: String]] = []
    DrivembyMockURLProtocol.handler = { request in
      let comps = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
      let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
      seenQueries.append(q)
      let start = Int(q["StartIndex"] ?? "0") ?? 0
      let count = start == 0 ? 200 : 1
      let items: [[String: Any]] = (0..<count).map { idx in
        let id = start + idx + 1
        return [
          "Id": "item-\(id)",
          "Name": "Movie \(id)",
          "Type": id == 201 ? "Series" : "Movie",
          "ProviderIds": ["Tmdb": "\(1000 + id)"],
        ]
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, try JSONSerialization.data(withJSONObject: ["Items": items, "TotalRecordCount": 201]))
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let keys = try await provider.fetchPlayableCanonicalKeys(config: try makeConfig(), secret: makeSecret())

    #expect(seenQueries.count == 2)
    #expect(seenQueries.allSatisfy { $0["Limit"] == "200" && $0["GroupItemsIntoCollections"] == "false" })
    #expect(keys.count == 201)
    #expect(keys.contains("tmdb:movie:1001"))
    #expect(keys.contains("tmdb:tv:1201"))
  }

  @Test func filenameSpecParserHandlesCommonNamesWithoutFalsePositives() {
    let remux = MediaFilenameSpecParser.parse("Avatar.2009.2160p.BluRay.DoVi.HDR.HEVC.TrueHD.7.1.Atmos.mkv")
    #expect(remux.width == 3840)
    #expect(remux.height == 2160)
    #expect(remux.videoCodec == "HEVC")
    #expect(remux.hdrFormat == "Dolby Vision")
    #expect(remux.audioSummary == "TrueHD Atmos")

    let web = MediaFilenameSpecParser.parse("Show.S01E02.1080p.WEB-DL.x264.EAC3.mp4")
    #expect(web.width == 1920)
    #expect(web.height == 1080)
    #expect(web.videoCodec == "H264")
    #expect(web.hdrFormat == nil)
    #expect(web.audioSummary == "EAC3")

    let plain = MediaFilenameSpecParser.parse("2001 A Space Odyssey (1968).mp4")
    #expect(plain.width == nil)
    #expect(plain.height == nil)
    #expect(plain.videoCodec == nil)
    #expect(plain.hdrFormat == nil)

    let hours = MediaFilenameSpecParser.parse("48 Hours.mkv")
    #expect(hours.width == nil)
    #expect(hours.height == nil)
  }

  @Test func mixedEmbyAndDrivembyAggregateConcurrentlyAndIsolateAuthFailure() async throws {
    nonisolated final class MockKindProvider: MediaSourceProvider {
      let kind: MediaSourceKind
      let shouldThrowAuth: Bool

      init(kind: MediaSourceKind, shouldThrowAuth: Bool = false) {
        self.kind = kind
        self.shouldThrowAuth = shouldThrowAuth
      }

      func testConnection(config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> SourceConnectionInfo {
        SourceConnectionInfo(serverName: config.displayName, serverVersion: "1.0", userDisplayName: nil, latencyMs: 10)
      }

      func resolveMovieStreams(context: MediaLookupContext, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [ResolvedStream] {
        if shouldThrowAuth { throw DrivembyError.unauthorized }
        return [
          ResolvedStream(
            id: "\(config.id.uuidString):m1:ms1",
            sourceID: config.id,
            sourceName: config.displayName,
            sourceKind: kind,
            remoteItemID: "m1",
            mediaSourceID: "ms1",
            displayLabel: "Movie.2160p.mkv",
            container: "MKV",
            width: 3840,
            height: 2160,
            videoCodec: "HEVC",
            hdrFormat: nil,
            audioSummary: nil,
            bitRate: nil,
            fileSizeBytes: nil,
            latencyMs: 15
          ),
        ]
      }

      func resolveEpisodeStreams(context: MediaLookupContext, season: Int, episode: Int, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [ResolvedStream] { [] }
      func buildPlaybackTicket(for stream: ResolvedStream, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> PlaybackTicket {
        PlaybackTicket(stream: stream, playbackSource: PlaybackSource(url: config.baseURL), externalSubtitles: [], introRange: nil, creditsStart: nil, playSessionID: nil)
      }
    }

    let embyConfig = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Local Emby",
      baseURL: try #require(URL(string: "https://nas.local")),
      isEnabled: true,
      priority: 1,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let drivembyConfig = try makeConfig(id: UUID())
    let registry = MediaSourceRegistry(providers: [
      MockKindProvider(kind: .emby, shouldThrowAuth: false),
      MockKindProvider(kind: .drivemby, shouldThrowAuth: true),
    ])
    let aggregator = SourceAggregator(registry: registry)
    let context = MediaLookupContext(canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 1), title: "Test")
    let seq = await aggregator.resolveStreams(
      context: context,
      sources: [(embyConfig, makeSecret()), (drivembyConfig, makeSecret())]
    )
    var finalSnapshot: SourceResolutionSnapshot?
    for await snap in seq {
      finalSnapshot = snap
    }
    let resolved = try #require(finalSnapshot)
    #expect(resolved.isFinished)
    #expect(resolved.streams.count == 1)
    #expect(resolved.streams[0].sourceKind == .emby)
    #expect(resolved.sourceStates[embyConfig.id] == .found(1))
    #expect(resolved.sourceStates[drivembyConfig.id] == .unauthorized)
  }

  @Test func redirectHeaderStrippingDelegateStripsSensitiveHeadersCrossHostOnly() async throws {
    let delegate = RedirectHeaderStrippingDelegate()
    let config = URLSessionConfiguration.ephemeral
    let session = URLSession(configuration: config)

    var original = URLRequest(url: try #require(URL(string: "https://drivemby.com/emby/Items/1/Images/Primary")))
    original.setValue("secret-token", forHTTPHeaderField: "X-Emby-Token")
    original.setValue("MediaBrowser Client=\"Kinelum\"", forHTTPHeaderField: "X-Emby-Authorization")
    original.setValue("Bearer abc", forHTTPHeaderField: "Authorization")

    final class FakeTask: URLSessionDataTask, @unchecked Sendable {
      let fakeOriginal: URLRequest
      init(original: URLRequest) {
        self.fakeOriginal = original
        super.init()
      }
      override var originalRequest: URLRequest? { fakeOriginal }
    }

    let task = FakeTask(original: original)
    let response302 = HTTPURLResponse(url: original.url!, statusCode: 302, httpVersion: nil, headerFields: nil)!

    var crossHostNext = URLRequest(url: try #require(URL(string: "https://image.tmdb.org/t/p/w500/poster.jpg")))
    crossHostNext.setValue("secret-token", forHTTPHeaderField: "X-Emby-Token")
    crossHostNext.setValue("MediaBrowser Client=\"Kinelum\"", forHTTPHeaderField: "X-Emby-Authorization")
    crossHostNext.setValue("Bearer abc", forHTTPHeaderField: "Authorization")
    crossHostNext.setValue("Kinelum/1.0", forHTTPHeaderField: "User-Agent")

    let crossResult: URLRequest? = await withCheckedContinuation { cont in
      delegate.urlSession(session, task: task, willPerformHTTPRedirection: response302, newRequest: crossHostNext) { req in
        cont.resume(returning: req)
      }
    }
    #expect(crossResult?.value(forHTTPHeaderField: "X-Emby-Token") == nil)
    #expect(crossResult?.value(forHTTPHeaderField: "X-Emby-Authorization") == nil)
    #expect(crossResult?.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(crossResult?.value(forHTTPHeaderField: "User-Agent") == "Kinelum/1.0")

    var sameHostNext = URLRequest(url: try #require(URL(string: "https://drivemby.com/emby/Items/1/Images/Primary/0")))
    sameHostNext.setValue("secret-token", forHTTPHeaderField: "X-Emby-Token")
    let sameResult: URLRequest? = await withCheckedContinuation { cont in
      delegate.urlSession(session, task: task, willPerformHTTPRedirection: response302, newRequest: sameHostNext) { req in
        cont.resume(returning: req)
      }
    }
    #expect(sameResult?.value(forHTTPHeaderField: "X-Emby-Token") == "secret-token")
  }

  @Test func resolvesMovieStreamsHydratesDetailWhenListOmitsMediaSources() async throws {
    var seenPaths: [String] = []
    var detailQuery: String?
    DrivembyMockURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      seenPaths.append(path)
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      if path == "/emby/Users/u-drivemby-1/Items" {
        let json = """
        {
          "Items": [
            {
              "Id": "0123456789abcdef0123456789abcdef",
              "Name": "Interstellar",
              "Type": "Movie",
              "ProductionYear": 2014,
              "ProviderIds": { "Tmdb": "157336" }
            }
          ],
          "TotalRecordCount": 1
        }
        """
        return (resp, Data(json.utf8))
      }
      if path == "/emby/Users/u-drivemby-1/Items/0123456789abcdef0123456789abcdef" {
        detailQuery = request.url?.query
        let json = """
        {
          "Id": "0123456789abcdef0123456789abcdef",
          "Name": "Interstellar",
          "Type": "Movie",
          "ProductionYear": 2014,
          "MediaSources": [
            {
              "Id": "fedcba9876543210fedcba9876543210",
              "Name": "Interstellar.2014.2160p.HEVC.mkv",
              "Container": "mkv",
              "Size": 52000000000,
              "Origin": {
                "Drive": "115 网盘",
                "Directory": "/电影/星际穿越",
                "FileName": "Interstellar.2014.2160p.HEVC.mkv"
              }
            }
          ]
        }
        """
        return (resp, Data(json.utf8))
      }
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let context = MediaLookupContext(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 157336),
      title: "Interstellar",
      releaseYear: 2014
    )
    let streams = try await provider.resolveMovieStreams(context: context, config: try makeConfig(), secret: makeSecret())

    #expect(seenPaths == [
      "/emby/Users/u-drivemby-1/Items",
      "/emby/Users/u-drivemby-1/Items/0123456789abcdef0123456789abcdef",
    ])
    #expect(detailQuery == nil)
    #expect(streams.count == 1)
    #expect(streams[0].mediaSourceID == "fedcba9876543210fedcba9876543210")
    #expect(streams[0].mediaSourceID != streams[0].remoteItemID)
    #expect(streams[0].originLabel == "115 网盘")
    #expect(streams[0].resolutionBadge == "4K")
    #expect(streams[0].fileSizeBytes == 52_000_000_000)
  }

  @Test func buildPlaybackTicketOmitsMediaSourceIDWhenSyntheticAndRetriesOn404() async throws {
    let provider = DrivembySourceProvider(apiClient: EmbyAPIClient(session: makeMockSession(), deviceID: "dev-1"))
    let config = try makeConfig()
    let secret = makeSecret()
    let itemID = "0123456789abcdef0123456789abcdef"

    func readBody(_ request: URLRequest) -> [String: Any]? {
      if let body = request.httpBody {
        return try? JSONSerialization.jsonObject(with: body) as? [String: Any]
      }
      if let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
          let read = stream.read(&buf, maxLength: buf.count)
          if read > 0 { data.append(buf, count: read) } else { break }
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      }
      return nil
    }

    // Case A: browse item with nil mediaSources produces empty mediaSourceID and omits MediaSourceId in PlaybackInfo
    DrivembyMockURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      if path == "/emby/Users/u-drivemby-1/Items" {
        let json = """
        {
          "Items": [
            { "Id": "\(itemID)", "Name": "Interstellar", "Type": "Movie", "ProductionYear": 2014 }
          ],
          "TotalRecordCount": 1
        }
        """
        return (resp, Data(json.utf8))
      }
      if path == "/emby/Items/\(itemID)/PlaybackInfo" {
        #expect(request.url?.query == nil)
        let body = readBody(request)
        #expect(body?["MediaSourceId"] == nil)
        #expect(body?["UserId"] as? String == secret.userID)
        let json = """
        {
          "PlaySessionId": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
          "MediaSources": [
            { "Id": "real-ms-1", "Protocol": "Http", "DirectStreamUrl": "https://cdn.example/interstellar.mkv" }
          ]
        }
        """
        return (resp, Data(json.utf8))
      }
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { DrivembyMockURLProtocol.handler = nil }

    let browsed = try await provider.browseItems(parentID: "lib-1", config: config, secret: secret)
    #expect(browsed.count == 1)
    let browseStream = try #require(browsed[0].streams.first)
    #expect(browseStream.mediaSourceID.isEmpty)
    let browseTicket = try await provider.buildPlaybackTicket(for: browseStream, config: config, secret: secret)
    #expect(browseTicket.playbackSource.url.absoluteString == "https://cdn.example/interstellar.mkv")

    // Case B: legacy stream where mediaSourceID == remoteItemID omits MediaSourceId
    let legacyStream = ResolvedStream(
      id: "\(config.id.uuidString):\(itemID):\(itemID)",
      sourceID: config.id,
      sourceName: config.displayName,
      sourceKind: .drivemby,
      remoteItemID: itemID,
      mediaSourceID: itemID,
      displayLabel: "Legacy",
      container: nil,
      width: nil,
      height: nil,
      videoCodec: nil,
      hdrFormat: nil,
      audioSummary: nil,
      bitRate: nil,
      fileSizeBytes: nil,
      latencyMs: 10
    )
    let legacyTicket = try await provider.buildPlaybackTicket(for: legacyStream, config: config, secret: secret)
    #expect(legacyTicket.playbackSource.url.absoluteString == "https://cdn.example/interstellar.mkv")

    // Case C: stale distinct MediaSourceId gets 404 -> automatically retries once without MediaSourceId
    var attempts: [[String: Any]] = []
    DrivembyMockURLProtocol.handler = { request in
      let body = readBody(request) ?? [:]
      attempts.append(body)
      if body["MediaSourceId"] != nil {
        let resp = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
        return (resp, Data(#"{"error":{"code":"not_found","message":"source not found"}}"#.utf8))
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      let json = """
      {
        "PlaySessionId": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
        "MediaSources": [
          { "Id": "fresh-ms-2", "Protocol": "Http", "DirectStreamUrl": "https://cdn.example/fresh.mkv" }
        ]
      }
      """
      return (resp, Data(json.utf8))
    }
    let staleStream = ResolvedStream(
      id: "\(config.id.uuidString):\(itemID):stale-ms-9",
      sourceID: config.id,
      sourceName: config.displayName,
      sourceKind: .drivemby,
      remoteItemID: itemID,
      mediaSourceID: "stale-ms-9",
      displayLabel: "Stale",
      container: nil,
      width: nil,
      height: nil,
      videoCodec: nil,
      hdrFormat: nil,
      audioSummary: nil,
      bitRate: nil,
      fileSizeBytes: nil,
      latencyMs: 10
    )
    let retriedTicket = try await provider.buildPlaybackTicket(for: staleStream, config: config, secret: secret)
    #expect(attempts.count == 2)
    #expect(attempts[0]["MediaSourceId"] as? String == "stale-ms-9")
    #expect(attempts[1]["MediaSourceId"] == nil)
    #expect(retriedTicket.playbackSource.url.absoluteString == "https://cdn.example/fresh.mkv")

    // Case D: empty MediaSources returns upstreamDriveFailure instead of falling back to /Videos/{id}/stream
    DrivembyMockURLProtocol.handler = { request in
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, Data(#"{"PlaySessionId":"cccccccccccccccccccccccccccccccc","MediaSources":[]}"#.utf8))
    }
    await #expect(throws: DrivembyError.upstreamDriveFailure("")) {
      _ = try await provider.buildPlaybackTicket(for: browseStream, config: config, secret: secret)
    }
  }
}
