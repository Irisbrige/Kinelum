import Foundation
import OlyPlaybackModel
@testable import OlyTheater
import Testing

private final class EmbyMockURLProtocol: URLProtocol, @unchecked Sendable {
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

private nonisolated final class StubSourceProvider: MediaSourceProvider {
  let kind: MediaSourceKind = .emby
  let resolver: @Sendable (MediaSourceConfig) async throws -> [ResolvedStream]

  init(resolver: @escaping @Sendable (MediaSourceConfig) async throws -> [ResolvedStream]) {
    self.resolver = resolver
  }

  func testConnection(config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> SourceConnectionInfo {
    SourceConnectionInfo(serverName: config.displayName, serverVersion: "4.8", userDisplayName: "tester", latencyMs: 12)
  }

  func resolveMovieStreams(
    context: MediaLookupContext,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] {
    try await resolver(config)
  }

  func resolveEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    episode: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] {
    try await resolver(config)
  }

  func buildPlaybackTicket(
    for stream: ResolvedStream,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> PlaybackTicket {
    PlaybackTicket(
      stream: stream,
      playbackSource: PlaybackSource(url: config.baseURL),
      externalSubtitles: [],
      introRange: nil,
      creditsStart: nil,
      playSessionID: nil
    )
  }
}

@Suite(.serialized)
struct EmbyAndAggregatorTests {
  private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [EmbyMockURLProtocol.self]
    return URLSession(configuration: config)
  }

  @Test func embyProviderResolvesMovieMultiVersionsAndBuildsDirectPlayTicket() async throws {
    let apiClient = EmbyAPIClient(session: makeMockSession(), deviceID: "test-device")
    let provider = EmbySourceProvider(apiClient: apiClient)
    let config = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Home NAS Emby",
      baseURL: try #require(URL(string: "https://nas.example.com:8920")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let secret = MediaSourceSecret(accessToken: "emby-token-999", userID: "user-1")

    EmbyMockURLProtocol.handler = { request in
      #expect(request.value(forHTTPHeaderField: "X-Emby-Token") == "emby-token-999")
      let path = request.url?.path ?? ""
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!

      if path == "/emby/Users/user-1/Items" {
        let json = """
        {
          "Items": [
            {
              "Id": "item-77",
              "Name": "Dune: Part Two",
              "Type": "Movie",
              "ProductionYear": 2024,
              "MediaSources": [
                {
                  "Id": "ms-4k",
                  "Name": "Dune.Part.Two.2160p.DV.Remux",
                  "Container": "mkv",
                  "Size": 64000000000,
                  "Bitrate": 65000000,
                  "MediaStreams": [
                    {"Index": 0, "Type": "Video", "Codec": "hevc", "Width": 3840, "Height": 2160, "VideoRangeType": "DOVI"},
                    {"Index": 1, "Type": "Audio", "Codec": "truehd", "DisplayTitle": "TrueHD Atmos 7.1"}
                  ]
                },
                {
                  "Id": "ms-1080p",
                  "Name": "Dune.Part.Two.1080p.WEB-DL",
                  "Container": "mp4",
                  "Size": 8000000000,
                  "Bitrate": 10000000,
                  "MediaStreams": [
                    {"Index": 0, "Type": "Video", "Codec": "h264", "Width": 1920, "Height": 1080}
                  ]
                }
              ]
            }
          ]
        }
        """
        return (resp, Data(json.utf8))
      }

      if path == "/emby/Items/item-77/PlaybackInfo" {
        let json = """
        {
          "PlaySessionId": "session-abc",
          "MediaSources": [
            {
              "Id": "ms-4k",
              "Container": "mkv",
              "MediaStreams": [
                {"Index": 2, "Type": "Subtitle", "Codec": "srt", "Language": "chi", "DisplayTitle": "Simplified Chinese", "IsExternal": true}
              ]
            }
          ]
        }
        """
        return (resp, Data(json.utf8))
      }

      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { EmbyMockURLProtocol.handler = nil }

    let context = MediaLookupContext(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 693134),
      imdbID: "tt15239678",
      title: "Dune: Part Two",
      releaseYear: 2024
    )
    let streams = try await provider.resolveMovieStreams(context: context, config: config, secret: secret)
    #expect(streams.count == 2)
    #expect(streams[0].resolutionBadge == "4K")
    #expect(streams[0].hdrFormat == "Dolby Vision")
    #expect(streams[0].audioSummary == "TrueHD Atmos 7.1")
    #expect(streams[1].resolutionBadge == "1080p")

    let ticket = try await provider.buildPlaybackTicket(for: streams[0], config: config, secret: secret)
    #expect(ticket.playSessionID == "session-abc")
    #expect(ticket.playbackSource.httpHeaders["X-Emby-Token"] == "emby-token-999")
    #expect(ticket.playbackSource.url.absoluteString.contains("/emby/Videos/item-77/stream.mkv"))
    #expect(ticket.playbackSource.url.absoluteString.contains("Static=true"))
    #expect(ticket.externalSubtitles.count == 1)
    #expect(ticket.externalSubtitles.first?.languageCode == "chi")
  }

  @Test func normalizesEmbyContainersAndResolvesSubpathDirectStreamURL() throws {
    #expect(EmbySourceProvider.normalizedContainerExtension("matroska,webm") == "mkv")
    #expect(EmbySourceProvider.normalizedContainerExtension("mov,mp4,m4a,3gp,3g2,mj2") == "mp4")
    #expect(EmbySourceProvider.normalizedContainerExtension("mpegts") == "ts")
    #expect(EmbySourceProvider.normalizedContainerExtension("MKV") == "mkv")

    let baseWithSubpath = try #require(URL(string: "https://nas.example.com/emby"))
    let resolved = EmbySourceProvider.resolveDirectStreamURL(
      "/videos/42/original.mkv?MediaSourceId=ms1",
      baseURL: baseWithSubpath,
      token: "tok-123"
    )
    #expect(resolved?.absoluteString == "https://nas.example.com/emby/videos/42/original.mkv?MediaSourceId=ms1&api_key=tok-123")

    let externalCDN = EmbySourceProvider.resolveDirectStreamURL(
      "https://cdn.cloud.example/file.mkv?sig=abc",
      baseURL: baseWithSubpath,
      token: "tok-123"
    )
    #expect(externalCDN?.absoluteString == "https://cdn.cloud.example/file.mkv?sig=abc")
  }

  @Test func aggregatorResolvesMultipleSourcesConcurrentlyIsolatesTimeoutsAndRanksProperly() async throws {
    let sourceFastID = UUID()
    let sourcePreferredID = UUID()
    let sourceSlowID = UUID()

    let fastConfig = MediaSourceConfig(
      id: sourceFastID,
      kind: .emby,
      displayName: "Fast Emby",
      baseURL: try #require(URL(string: "https://fast.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let preferredConfig = MediaSourceConfig(
      id: sourcePreferredID,
      kind: .emby,
      displayName: "Preferred Emby",
      baseURL: try #require(URL(string: "https://preferred.example.com")),
      isEnabled: true,
      priority: 5,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let slowConfig = MediaSourceConfig(
      id: sourceSlowID,
      kind: .emby,
      displayName: "Offline Slow Emby",
      baseURL: try #require(URL(string: "https://slow.example.com")),
      isEnabled: true,
      priority: 1,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )

    let stub = StubSourceProvider { config in
      if config.id == sourceSlowID {
        try await Task.sleep(for: .seconds(5))
        return []
      }
      if config.id == sourceFastID {
        return [
          ResolvedStream(
            id: "fast-1080p",
            sourceID: sourceFastID,
            sourceName: config.displayName,
            sourceKind: .emby,
            remoteItemID: "1",
            mediaSourceID: "ms1",
            displayLabel: "1080p WEB-DL",
            container: "MP4",
            width: 1920,
            height: 1080,
            videoCodec: "H264",
            hdrFormat: nil,
            audioSummary: "AAC",
            bitRate: 8_000_000,
            fileSizeBytes: 4_000_000_000,
            latencyMs: 25
          ),
        ]
      }
      return [
        ResolvedStream(
          id: "pref-4k",
          sourceID: sourcePreferredID,
          sourceName: config.displayName,
          sourceKind: .emby,
          remoteItemID: "2",
          mediaSourceID: "ms2",
          displayLabel: "4K DV Remux",
          container: "MKV",
          width: 3840,
          height: 2160,
          videoCodec: "HEVC",
          hdrFormat: "Dolby Vision",
          audioSummary: "Atmos",
          bitRate: 60_000_000,
          fileSizeBytes: 60_000_000_000,
          latencyMs: 45
        ),
      ]
    }

    let registry = MediaSourceRegistry(providers: [stub])
    let aggregator = SourceAggregator(registry: registry, perSourceTimeoutSeconds: 0.25)

    let context = MediaLookupContext(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 693134),
      title: "Dune: Part Two"
    )
    let stream = await aggregator.resolveStreams(
      context: context,
      sources: [
        (fastConfig, MediaSourceSecret(accessToken: "t1")),
        (preferredConfig, MediaSourceSecret(accessToken: "t2")),
        (slowConfig, MediaSourceSecret(accessToken: "t3")),
      ],
      preferredSourceID: sourcePreferredID
    )

    var snapshots: [SourceResolutionSnapshot] = []
    for await snap in stream {
      snapshots.append(snap)
    }

    let final = try #require(snapshots.last)
    #expect(final.isFinished)
    #expect(final.streams.count == 2)
    // 手动锁定的 preferredSource 排在第一位，尽管它的全局 priority (5) 低于 fastConfig (0)
    #expect(final.streams.first?.sourceID == sourcePreferredID)
    #expect(final.streams.last?.sourceID == sourceFastID)
    // 超时的慢源被隔离标记为 failed，不影响在线源返回
    if case .failed = final.sourceStates[sourceSlowID] {
      // expected
    } else {
      Issue.record("Expected slow source to fail with timeout")
    }
  }

  @Test func extractsIntroAndCreditsFromEmbyChaptersAndMarkerTypes() {
    let markerChapters = [
      EmbyChapterDTO(startPositionTicks: 150_000_000, name: "Intro", markerType: "IntroStart"),
      EmbyChapterDTO(startPositionTicks: 1_050_000_000, name: "Main", markerType: "IntroEnd"),
      EmbyChapterDTO(startPositionTicks: 24_000_000_000, name: "Credits", markerType: "CreditsStart"),
    ]
    let markers = EmbySourceProvider.extractIntroAndCredits(from: markerChapters, totalDurationTicks: 26_000_000_000)
    #expect(markers.introRange == 15.0...105.0)
    #expect(markers.creditsStart == 2400.0)

    let namedChapters = [
      EmbyChapterDTO(startPositionTicks: 0, name: "Prologue", markerType: nil),
      EmbyChapterDTO(startPositionTicks: 600_000_000, name: "Opening", markerType: nil),
      EmbyChapterDTO(startPositionTicks: 1_500_000_000, name: "Part 1", markerType: nil),
      EmbyChapterDTO(startPositionTicks: 22_000_000_000, name: "End Credits", markerType: nil),
    ]
    let heuristic = EmbySourceProvider.extractIntroAndCredits(from: namedChapters, totalDurationTicks: 24_000_000_000)
    #expect(heuristic.introRange == 60.0...150.0)
    #expect(heuristic.creditsStart == 2200.0)
  }

  @Test func embyProviderSupportsLibrariesWhitelistSeasonBatchBrowseDirectSearchAndPlayableIndex() async throws {
    let apiClient = EmbyAPIClient(session: makeMockSession(), deviceID: "test-device")
    let provider = EmbySourceProvider(apiClient: apiClient)
    let config = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Private NAS",
      baseURL: try #require(URL(string: "https://nas.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: true,
      includedLibraryIDs: ["lib-movies", "lib-tv"]
    )
    let secret = MediaSourceSecret(accessToken: "tok-phase2", userID: "u1")

    var seenParentIDs: [String] = []
    EmbyMockURLProtocol.handler = { request in
      let url = request.url!
      let path = url.path
      let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
      let queryMap = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
      let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!

      if path == "/emby/Users/u1/Views" {
        let json = """
        {
          "Items": [
            {"Id": "lib-movies", "Name": "Movies", "CollectionType": "movies", "ChildCount": 120},
            {"Id": "lib-tv", "Name": "TV Shows", "CollectionType": "tvshows", "ChildCount": 40},
            {"Id": "lib-music", "Name": "Music", "CollectionType": "music", "ChildCount": 500}
          ]
        }
        """
        return (resp, Data(json.utf8))
      }

      if path == "/emby/Users/u1/Items" {
        if let parent = queryMap["ParentId"] {
          seenParentIDs.append(parent)
        }
        // 可播索引分页扫描
        if queryMap["IncludeItemTypes"] == "Movie,Series" {
          let parent = queryMap["ParentId"]
          if parent == "lib-movies" {
            let json = """
            {"TotalRecordCount": 1, "Items": [{"Id": "m1", "Name": "Dune", "Type": "Movie", "ProviderIds": {"Tmdb": "693134"}}]}
            """
            return (resp, Data(json.utf8))
          } else {
            let json = """
            {"TotalRecordCount": 1, "Items": [{"Id": "tv1", "Name": "Severance", "Type": "Series", "ProviderIds": {"Tmdb": "95396"}}]}
            """
            return (resp, Data(json.utf8))
          }
        }
        // 直搜（包含 1 个已刮削电影 + 1 个未刮削私人演唱会）
        if queryMap["SearchTerm"] == "Concert" {
          if queryMap["ParentId"] == "lib-movies" {
            let json = """
            {
              "Items": [
                {
                  "Id": "raw-1",
                  "Name": "Live Concert 2024",
                  "Type": "Video",
                  "ProductionYear": 2024,
                  "MediaSources": [{"Id": "ms-raw", "Name": "Concert.4K.mkv", "Container": "mkv", "MediaStreams": [{"Index": 0, "Type": "Video", "Codec": "hevc", "Width": 3840, "Height": 2160}]}]
                }
              ]
            }
            """
            return (resp, Data(json.utf8))
          }
          return (resp, Data(#"{"Items": []}"#.utf8))
        }
        // 剧集 Series 查询（遵守 lib-tv）
        if queryMap["IncludeItemTypes"] == "Series" {
          if queryMap["ParentId"] == "lib-tv" {
            let json = """
            {"Items": [{"Id": "series-99", "Name": "Severance", "Type": "Series", "ProviderIds": {"Tmdb": "95396"}}]}
            """
            return (resp, Data(json.utf8))
          }
          return (resp, Data(#"{"Items": []}"#.utf8))
        }
        // 文件夹直览子项
        if queryMap["ParentId"] == "lib-movies" {
          let json = """
          {
            "Items": [
              {"Id": "m1", "Name": "Dune", "Type": "Movie", "ProductionYear": 2024, "ProviderIds": {"Tmdb": "693134"}, "ImageTags": {"Primary": "tag1"}}
            ]
          }
          """
          return (resp, Data(json.utf8))
        }
      }

      if path == "/emby/Shows/series-99/Episodes" {
        let json = """
        {
          "Items": [
            {"Id": "ep-1", "Name": "Good News", "Type": "Episode", "IndexNumber": 1, "ParentIndexNumber": 1, "MediaSources": [{"Id": "ms-e1", "Name": "S01E01.4K", "Container": "mkv", "MediaStreams": [{"Index": 0, "Type": "Video", "Codec": "hevc", "Width": 3840, "Height": 2160}]}]},
            {"Id": "ep-2", "Name": "Half Loop", "Type": "Episode", "IndexNumber": 2, "ParentIndexNumber": 1, "MediaSources": [{"Id": "ms-e2", "Name": "S01E02.1080p", "Container": "mp4", "MediaStreams": [{"Index": 0, "Type": "Video", "Codec": "h264", "Width": 1920, "Height": 1080}]}]}
          ]
        }
        """
        return (resp, Data(json.utf8))
      }

      return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { EmbyMockURLProtocol.handler = nil }

    // 1. 媒体库列表
    let libs = try await provider.fetchLibraries(config: config, secret: secret)
    #expect(libs.count == 3)
    #expect(libs.first(where: { $0.id == "lib-music" })?.isVideoRecommended == false)
    #expect(libs.first(where: { $0.id == "lib-movies" })?.isVideoRecommended == true)

    // 2. 整季批量解析（遵守白名单并一次性映射全部集）
    let tvContext = MediaLookupContext(canonicalID: CanonicalMediaID(kind: .tv, tmdbID: 95396), title: "Severance")
    let seasonMap = try #require(try await provider.resolveSeasonEpisodeStreams(context: tvContext, season: 1, config: config, secret: secret))
    #expect(seasonMap[1]?.first?.resolutionBadge == "4K")
    #expect(seasonMap[2]?.first?.resolutionBadge == "1080p")
    #expect(seenParentIDs.contains("lib-movies") && seenParentIDs.contains("lib-tv"))

    // 3. 直览顶层媒体库与子项
    let topBrowse = try await provider.browseItems(parentID: nil, config: config, secret: secret)
    #expect(topBrowse.count == 3)
    #expect(topBrowse[0].isContainer)

    let subBrowse = try await provider.browseItems(parentID: "lib-movies", config: config, secret: secret)
    #expect(subBrowse.count == 1)
    #expect(subBrowse[0].canonicalID == CanonicalMediaID(kind: .movie, tmdbID: 693134))
    #expect(subBrowse[0].imageURL?.absoluteString.contains("/emby/Items/m1/Images/Primary") == true)

    // 4. 源直搜（返回未刮削视频且可直接播放）
    let directHits = try await provider.searchDirectItems(query: "Concert", config: config, secret: secret)
    #expect(directHits.count == 1)
    #expect(directHits[0].canonicalID == nil)
    #expect(directHits[0].isPlayable)

    // 5. 可播索引扫描
    let keys = try await provider.fetchPlayableCanonicalKeys(config: config, secret: secret)
    #expect(keys == ["tmdb:movie:693134", "tmdb:tv:95396"])
  }

  @Test func aggregatorCachesSeasonStreamsPropagatesUnauthorizedAndSearchesDirectConcurrently() async throws {
    final class CountingSeasonProvider: MediaSourceProvider, @unchecked Sendable {
      let kind: MediaSourceKind = .emby
      private let lock = NSLock()
      private var _seasonCalls = 0
      var seasonCalls: Int { lock.withLock { _seasonCalls } }
      let authFailSourceID: UUID

      init(authFailSourceID: UUID) {
        self.authFailSourceID = authFailSourceID
      }

      func testConnection(config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> SourceConnectionInfo {
        SourceConnectionInfo(serverName: config.displayName, serverVersion: "4.8", userDisplayName: nil, latencyMs: 5)
      }
      func resolveMovieStreams(context: MediaLookupContext, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [ResolvedStream] {
        if config.id == authFailSourceID { throw EmbyAPIError.unauthorized }
        return []
      }
      func resolveEpisodeStreams(context: MediaLookupContext, season: Int, episode: Int, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [ResolvedStream] { [] }
      func resolveSeasonEpisodeStreams(context: MediaLookupContext, season: Int, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [Int: [ResolvedStream]]? {
        if config.id == authFailSourceID { throw EmbyAPIError.unauthorized }
        lock.withLock { _seasonCalls += 1 }
        return [
          1: [
            ResolvedStream(
              id: "\(config.id.uuidString):e1",
              sourceID: config.id,
              sourceName: config.displayName,
              sourceKind: .emby,
              remoteItemID: "ep1",
              mediaSourceID: "ms1",
              displayLabel: "4K",
              container: "MKV",
              width: 3840,
              height: 2160,
              videoCodec: "HEVC",
              hdrFormat: nil,
              audioSummary: nil,
              bitRate: nil,
              fileSizeBytes: nil,
              latencyMs: 12
            ),
          ],
        ]
      }
      func buildPlaybackTicket(for stream: ResolvedStream, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> PlaybackTicket {
        PlaybackTicket(stream: stream, playbackSource: PlaybackSource(url: config.baseURL), externalSubtitles: [], introRange: nil, creditsStart: nil, playSessionID: nil)
      }
      func searchDirectItems(query: String, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [SourceBrowseItem] {
        if config.id == authFailSourceID { throw EmbyAPIError.unauthorized }
        return [
          SourceBrowseItem(
            id: "\(config.id.uuidString):vid1",
            sourceID: config.id,
            sourceName: config.displayName,
            sourceKind: .emby,
            remoteItemID: "vid1",
            kind: .video,
            title: "Unscraped \(query)",
            subtitle: nil,
            overview: nil,
            year: 2025,
            seasonNumber: nil,
            episodeNumber: nil,
            canonicalID: nil,
            imageURL: nil,
            imageHeaders: [:],
            streams: []
          ),
        ]
      }
    }

    let okID = UUID()
    let expiredID = UUID()
    let okConfig = MediaSourceConfig(
      id: okID,
      kind: .emby,
      displayName: "OK Emby",
      baseURL: try #require(URL(string: "https://ok.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let expiredConfig = MediaSourceConfig(
      id: expiredID,
      kind: .emby,
      displayName: "Expired Emby",
      baseURL: try #require(URL(string: "https://expired.example.com")),
      isEnabled: true,
      priority: 1,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )

    let provider = CountingSeasonProvider(authFailSourceID: expiredID)
    let aggregator = SourceAggregator(
      registry: MediaSourceRegistry(providers: [provider]),
      perSourceTimeoutSeconds: 1.0,
      seasonCacheTTLSeconds: 600
    )
    let pairs = [
      (okConfig, MediaSourceSecret(accessToken: "ok")),
      (expiredConfig, MediaSourceSecret(accessToken: "bad")),
    ]
    let tvContext = MediaLookupContext(canonicalID: CanonicalMediaID(kind: .tv, tmdbID: 95396), title: "Severance")

    // 首次整季解析：OK 源被调用 1 次，过期源透传 .unauthorized
    var seasonSnap: SeasonSourceResolutionSnapshot?
    for await snap in await aggregator.resolveSeasonStreams(context: tvContext, season: 1, sources: pairs) {
      seasonSnap = snap
    }
    #expect(seasonSnap?.streamsByEpisode[1]?.count == 1)
    #expect(seasonSnap?.sourceStates[expiredID] == .unauthorized)
    #expect(provider.seasonCalls == 1)

    // 再次单集解析 S1E1（只传 OK 源）：直接命中 10 分钟季缓存，网络调用数仍为 1
    var epSnap: SourceResolutionSnapshot?
    for await snap in await aggregator.resolveStreams(context: tvContext, season: 1, episode: 1, sources: [(okConfig, MediaSourceSecret(accessToken: "ok"))]) {
      epSnap = snap
    }
    #expect(epSnap?.streams.count == 1)
    #expect(provider.seasonCalls == 1)

    // 手动刷新（forceRefresh: true）应绕过缓存重新查询
    for await _ in await aggregator.resolveSeasonStreams(context: tvContext, season: 1, sources: [(okConfig, MediaSourceSecret(accessToken: "ok"))], forceRefresh: true) {}
    #expect(provider.seasonCalls == 2)

    // 并发直搜：返回 OK 源结果且隔离过期源 .unauthorized
    var searchSnap: DirectSourceSearchSnapshot?
    for await snap in await aggregator.searchDirectAcrossSources(query: "Live", sources: pairs) {
      searchSnap = snap
    }
    #expect(searchSnap?.isFinished == true)
    #expect(searchSnap?.items.count == 1)
    #expect(searchSnap?.sourceStates[expiredID] == .unauthorized)
  }

  @Test func streamResolutionGroupSplitsSameSourceAcrossResolutions() {
    let sourceA = UUID()
    let sourceB = UUID()

    func makeStream(
      id: String,
      sourceID: UUID,
      sourceName: String,
      width: Int?,
      height: Int?
    ) -> ResolvedStream {
      ResolvedStream(
        id: id,
        sourceID: sourceID,
        sourceName: sourceName,
        sourceKind: .emby,
        remoteItemID: id,
        mediaSourceID: id,
        displayLabel: id,
        container: "mkv",
        width: width,
        height: height,
        videoCodec: "hevc",
        hdrFormat: nil,
        audioSummary: nil,
        bitRate: nil,
        fileSizeBytes: nil,
        latencyMs: 20
      )
    }

    let streams: [ResolvedStream] = [
      makeStream(id: "a-4k", sourceID: sourceA, sourceName: "NAS", width: 3840, height: 1600),
      makeStream(id: "a-1080", sourceID: sourceA, sourceName: "NAS", width: 1920, height: 800),
      makeStream(id: "b-1080", sourceID: sourceB, sourceName: "Backup", width: 1920, height: 1080),
      makeStream(id: "a-720", sourceID: sourceA, sourceName: "NAS", width: 1280, height: 720),
      makeStream(id: "b-sd", sourceID: sourceB, sourceName: "Backup", width: 720, height: 480),
      makeStream(id: "b-unknown", sourceID: sourceB, sourceName: "Backup", width: nil, height: nil),
    ]

    let groups = StreamResolutionGroup.group(streams)
    #expect(groups.map(\.category) == [.uhd4K, .fhd1080p, .hd720p, .sd, .other])
    #expect(groups[0].streams.map(\.id) == ["a-4k"])
    #expect(groups[1].streams.map(\.id) == ["a-1080", "b-1080"])
    #expect(groups[2].streams.map(\.id) == ["a-720"])
    #expect(groups[3].streams.map(\.id) == ["b-sd"])
    #expect(groups[4].streams.map(\.id) == ["b-unknown"])
  }

  @Test func embyBrowseItemsPagePaginatesWithStartIndexAndLimit() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [EmbyMockURLProtocol.self]
    let session = URLSession(configuration: config)
    let client = EmbyAPIClient(session: session, deviceID: "test-device")
    let provider = EmbySourceProvider(apiClient: client)

    let sourceConfig = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Paged Emby",
      baseURL: try #require(URL(string: "https://emby.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let secret = MediaSourceSecret(accessToken: "tok", userID: "user-1")

    let allItems = (0..<5).map { idx in
      #"{"Id": "m\#(idx)", "Name": "Movie \#(idx)", "Type": "Movie"}"#
    }
    var capturedQueries: [[String: String]] = []

    EmbyMockURLProtocol.handler = { request in
      let url = request.url!
      let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
      let queryMap = Dictionary(
        uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }
      )
      capturedQueries.append(queryMap)
      let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!

      if comps.path == "/emby/Users/user-1/Views" {
        let json = #"{"Items": [{"Id": "lib-1", "Name": "Movies", "CollectionType": "movies"}]}"#
        return (resp, Data(json.utf8))
      }

      if comps.path == "/emby/Users/user-1/Items" {
        let start = Int(queryMap["StartIndex"] ?? "0") ?? 0
        let limit = Int(queryMap["Limit"] ?? "100") ?? 100
        let slice = Array(allItems.dropFirst(start).prefix(limit))
        let includeTotal = queryMap["ParentId"] == "lib-with-total"
        let totalField = includeTotal ? #", "TotalRecordCount": \#(allItems.count)"# : ""
        let json = #"{"Items": [\#(slice.joined(separator: ","))]\#(totalField)}"#
        return (resp, Data(json.utf8))
      }

      return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { EmbyMockURLProtocol.handler = nil }

    // 1. 顶层媒体库不分页，startIndex > 0 返回空
    let topPage = try await provider.browseItemsPage(
      parentID: nil,
      startIndex: 0,
      limit: 2,
      config: sourceConfig,
      secret: secret
    )
    #expect(topPage.items.count == 1)
    #expect(topPage.totalCount == 1)
    #expect(topPage.hasMore == false)

    let topSecondPage = try await provider.browseItemsPage(
      parentID: nil,
      startIndex: 2,
      limit: 2,
      config: sourceConfig,
      secret: secret
    )
    #expect(topSecondPage.items.isEmpty)
    #expect(topSecondPage.hasMore == false)

    // 2. 带 TotalRecordCount 的分类分页（5 条，每页 2 条）
    let page1 = try await provider.browseItemsPage(
      parentID: "lib-with-total",
      startIndex: 0,
      limit: 2,
      config: sourceConfig,
      secret: secret
    )
    #expect(page1.items.map(\.remoteItemID) == ["m0", "m1"])
    #expect(page1.startIndex == 0)
    #expect(page1.totalCount == 5)
    #expect(page1.hasMore == true)

    let page2 = try await provider.browseItemsPage(
      parentID: "lib-with-total",
      startIndex: 2,
      limit: 2,
      config: sourceConfig,
      secret: secret
    )
    #expect(page2.items.map(\.remoteItemID) == ["m2", "m3"])
    #expect(page2.startIndex == 2)
    #expect(page2.totalCount == 5)
    #expect(page2.hasMore == true)

    let page3 = try await provider.browseItemsPage(
      parentID: "lib-with-total",
      startIndex: 4,
      limit: 2,
      config: sourceConfig,
      secret: secret
    )
    #expect(page3.items.map(\.remoteItemID) == ["m4"])
    #expect(page3.startIndex == 4)
    #expect(page3.totalCount == 5)
    #expect(page3.hasMore == false)

    let itemQueries = capturedQueries.filter { $0["ParentId"] == "lib-with-total" }
    #expect(itemQueries.map { $0["StartIndex"] } == ["0", "2", "4"])
    #expect(itemQueries.map { $0["Limit"] } == ["2", "2", "2"])

    // 3. 服务端未返回 TotalRecordCount 时回退为 fetchedCount >= limit
    let noTotalPage1 = try await provider.browseItemsPage(
      parentID: "lib-no-total",
      startIndex: 0,
      limit: 2,
      config: sourceConfig,
      secret: secret
    )
    #expect(noTotalPage1.items.count == 2)
    #expect(noTotalPage1.totalCount == nil)
    #expect(noTotalPage1.hasMore == true)

    let noTotalPage3 = try await provider.browseItemsPage(
      parentID: "lib-no-total",
      startIndex: 4,
      limit: 2,
      config: sourceConfig,
      secret: secret
    )
    #expect(noTotalPage3.items.count == 1)
    #expect(noTotalPage3.totalCount == nil)
    #expect(noTotalPage3.hasMore == false)
  }

  @Test func embyBrowseFilterQueryItemsAndGenres() async throws {
    // 默认无筛选：不开启 Recursive 与 IncludeItemTypes，保持原生目录结构
    let defaultQuery = Dictionary(
      uniqueKeysWithValues: EmbySourceProvider.browseQueryItems(
        parentID: "lib-movies",
        parentKind: .library,
        startIndex: 0,
        limit: 100,
        filter: .default,
        referenceYear: 2026
      ).map { ($0.name, $0.value ?? "") }
    )
    #expect(defaultQuery["SortBy"] == "IsFolder,SortName")
    #expect(defaultQuery["SortOrder"] == "Ascending")
    #expect(defaultQuery["Recursive"] == nil)
    #expect(defaultQuery["IncludeItemTypes"] == nil)
    #expect(defaultQuery["Filters"] == nil)

    // 媒体库启用组合筛选：开启 Recursive + IncludeItemTypes，映射排序/状态/类型/年代/评分
    let filtered = SourceBrowseFilter(
      sort: .topRated,
      watchState: .unwatched,
      genre: "Sci-Fi",
      era: .decade2020s,
      rating: .eight
    )
    let filteredQuery = Dictionary(
      uniqueKeysWithValues: EmbySourceProvider.browseQueryItems(
        parentID: "lib-movies",
        parentKind: .library,
        startIndex: 100,
        limit: 100,
        filter: filtered,
        referenceYear: 2026
      ).map { ($0.name, $0.value ?? "") }
    )
    #expect(filteredQuery["SortBy"] == "CommunityRating,SortName")
    #expect(filteredQuery["SortOrder"] == "Descending")
    #expect(filteredQuery["Recursive"] == "true")
    #expect(filteredQuery["IncludeItemTypes"] == "Movie,Series,Video,MusicVideo")
    #expect(filteredQuery["Filters"] == "IsUnplayed")
    #expect(filteredQuery["Genres"] == "Sci-Fi")
    #expect(filteredQuery["Years"] == "2020,2021,2022,2023,2024,2025,2026,2027,2028,2029")
    #expect(filteredQuery["MinCommunityRating"] == "8.0")
    #expect(filteredQuery["StartIndex"] == "100")

    // 经典年代使用 MaxPremiereDate
    let classicQuery = Dictionary(
      uniqueKeysWithValues: EmbySourceProvider.browseQueryItems(
        parentID: "lib-movies",
        parentKind: .library,
        startIndex: 0,
        limit: 100,
        filter: SourceBrowseFilter(era: .classic),
        referenceYear: 2026
      ).map { ($0.name, $0.value ?? "") }
    )
    #expect(classicQuery["MaxPremiereDate"] == "1989-12-31")

    // 剧集/季容器内筛选：不强制追加 IncludeItemTypes，避免过滤掉分集
    let seasonQuery = Dictionary(
      uniqueKeysWithValues: EmbySourceProvider.browseQueryItems(
        parentID: "season-1",
        parentKind: .season,
        startIndex: 0,
        limit: 100,
        filter: SourceBrowseFilter(sort: .recentlyAdded, watchState: .watched),
        referenceYear: 2026
      ).map { ($0.name, $0.value ?? "") }
    )
    #expect(seasonQuery["Recursive"] == nil)
    #expect(seasonQuery["IncludeItemTypes"] == nil)
    #expect(seasonQuery["SortBy"] == "DateCreated,SortName")
    #expect(seasonQuery["Filters"] == "IsPlayed")

    // fetchBrowseGenres 请求 /emby/Genres 并去重去空
    let sessionConfig = URLSessionConfiguration.ephemeral
    sessionConfig.protocolClasses = [EmbyMockURLProtocol.self]
    let session = URLSession(configuration: sessionConfig)
    let client = EmbyAPIClient(session: session, deviceID: "test-device")
    let provider = EmbySourceProvider(apiClient: client)
    let sourceConfig = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Genre Emby",
      baseURL: try #require(URL(string: "https://emby.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let secret = MediaSourceSecret(accessToken: "tok", userID: "user-1")
    var capturedGenresQuery: [String: String]?

    EmbyMockURLProtocol.handler = { request in
      let url = request.url!
      let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
      let queryMap = Dictionary(
        uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }
      )
      if comps.path == "/emby/Genres" {
        capturedGenresQuery = queryMap
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let json = #"{"Items": [{"Id": "g1", "Name": "Action"}, {"Id": "g2", "Name": "Action"}, {"Id": "g3", "Name": " "}, {"Id": "g4", "Name": "Drama"}]}"#
        return (resp, Data(json.utf8))
      }
      return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { EmbyMockURLProtocol.handler = nil }

    let genres = try await provider.fetchBrowseGenres(parentID: "lib-movies", config: sourceConfig, secret: secret)
    #expect(genres == ["Action", "Drama"])
    #expect(capturedGenresQuery?["UserId"] == "user-1")
    #expect(capturedGenresQuery?["ParentId"] == "lib-movies")
    #expect(capturedGenresQuery?["Recursive"] == "true")
  }
}
