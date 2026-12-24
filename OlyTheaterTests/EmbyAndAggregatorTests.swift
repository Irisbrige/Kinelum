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
}
