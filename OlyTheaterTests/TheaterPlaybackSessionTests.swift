#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import CoreGraphics
import CoreVideo
import Foundation
import OlyPlaybackCore
import OlyPlaybackModel
@testable import OlyTheater
import SwiftData
import Testing

@MainActor
private final class MockTheaterEngine: PlaybackEngine {
  var state: PlaybackState = .idle
  var currentTime: TimeInterval = 0
  var duration: TimeInterval = 7200
  var bufferedTime: TimeInterval = 0
  var playbackRate: Float = 1.0
  var volume: Float = 1.0
  var isMuted: Bool = false
  var rotation: VideoRotation = .degrees0
  var isHorizontallyMirrored: Bool = false
  var fillsContainer: Bool = false
  var networkDownloadBytesPerSecond: Double?
  var decodingInfo: PlaybackDecodingInfo = PlaybackDecodingInfo(
    backend: .directSampleBuffer,
    isHardwareAccelerated: true,
    decoderName: "VideoToolbox",
    isDolbyVisionPassthrough: true
  )
  var isPictureInPictureActive: Bool = false
  var isPictureInPictureSupported: Bool = false
  var audioTracks: [MediaTrack] = []
  var selectedAudioTrackID: String?
  var embeddedSubtitleTracks: [MediaTrack] = []
  var selectedEmbeddedSubtitleTrackID: String?
  var secondaryEmbeddedSubtitleTrackID: String?
  var supportsSecondaryEmbeddedSubtitleTrack: Bool = false
  var forceOverlaySubtitleBridge: Bool = false
  var chapters: [ChapterMark] = []

  var onStateChange: ((PlaybackState) -> Void)?
  var onTimeUpdate: ((TimeInterval) -> Void)?
  var onDurationUpdate: ((TimeInterval) -> Void)?
  var onBufferedTimeUpdate: ((TimeInterval) -> Void)?
  var onNetworkSpeedUpdate: ((Double?) -> Void)?
  var onEnded: (() -> Void)?
  var onPiPStateChange: ((Bool) -> Void)?
  var onVideoRectChange: ((CGRect) -> Void)?
  var onSecondaryEmbeddedSubtitleCuesUpdate: (([SubtitleCue]) -> Void)?

  var loadedSources: [(PlaybackSource, TimeInterval?)] = []
  var playCount = 0
  var pauseCount = 0
  var stopCount = 0
  var stepForwardCount = 0
  var stepBackwardCount = 0
  var pipToggleCount = 0
  var sampleScreenshotImage: CGImage?

  func makeVideoHostView() -> PlaybackPlatformView { PlaybackPlatformView(frame: .zero) }

  func load(
    source: PlaybackSource,
    initialRotation: VideoRotation,
    startTime: TimeInterval?
  ) async throws -> MediaMetadata {
    loadedSources.append((source, startTime))
    currentTime = startTime ?? 0
    state = .ready
    onStateChange?(.ready)
    return MediaMetadata(
      url: source.url,
      title: "Test Movie",
      duration: 7200,
      baseDisplaySize: CGSize(width: 3840, height: 2160),
      containerFormat: "MKV",
      videoCodec: "HEVC",
      audioCodec: "ATMOS",
      frameRate: 24,
      bitRate: 40_000_000,
      isHDR: true,
      colorSpaceName: nil,
      fileSizeBytes: nil
    )
  }

  func play() {
    playCount += 1
    state = .playing
    onStateChange?(.playing)
  }

  func pause() {
    pauseCount += 1
    state = .paused
    onStateChange?(.paused)
  }

  func seek(to time: TimeInterval, precise: Bool) async {
    currentTime = time
    onTimeUpdate?(time)
  }

  func setRate(_ rate: Float) { playbackRate = rate }
  func stepFrame(forward: Bool) {
    if forward { stepForwardCount += 1 } else { stepBackwardCount += 1 }
  }
  func setVolume(_ volume: Float) { self.volume = volume }
  func setMuted(_ muted: Bool) { isMuted = muted }
  func setRotation(_ rotation: VideoRotation) { self.rotation = rotation }
  func setHorizontalMirror(_ mirrored: Bool) { isHorizontallyMirrored = mirrored }
  func setVideoFillMode(_ fill: Bool) { fillsContainer = fill }
  func selectAudioTrack(id: String?) { selectedAudioTrackID = id }
  func selectEmbeddedSubtitleTrack(id: String?) { selectedEmbeddedSubtitleTrackID = id }
  func selectSecondaryEmbeddedSubtitleTrack(id: String?) { secondaryEmbeddedSubtitleTrackID = id }
  func setForceOverlaySubtitleBridge(_ enabled: Bool) { forceOverlaySubtitleBridge = enabled }
  func togglePictureInPicture() {
    pipToggleCount += 1
    isPictureInPictureActive.toggle()
    onPiPStateChange?(isPictureInPictureActive)
  }
  func captureCurrentFramePixelBuffer() -> CVReadOnlyPixelBuffer? { nil }
  func captureCurrentFrameCGImage(rotation: VideoRotation) async -> CGImage? { sampleScreenshotImage }
  func makeThumbnailGenerator() -> ThumbnailGenerator? { nil }
  func stopAndUnload() {
    stopCount += 1
    state = .idle
  }
}

private nonisolated final class PlaybackStubProvider: MediaSourceProvider {
  let kind: MediaSourceKind = .emby

  func testConnection(config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> SourceConnectionInfo {
    SourceConnectionInfo(serverName: config.displayName, serverVersion: "4.8", userDisplayName: "u", latencyMs: 10)
  }

  func resolveMovieStreams(
    context: MediaLookupContext,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] { [] }

  func resolveEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    episode: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] { [] }

  func buildPlaybackTicket(
    for stream: ResolvedStream,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> PlaybackTicket {
    let url = URL(string: "\(config.baseURL.absoluteString)/emby/Videos/\(stream.remoteItemID)/stream?Static=true")!
    return PlaybackTicket(
      stream: stream,
      playbackSource: PlaybackSource(url: url, httpHeaders: ["X-Emby-Token": secret.accessToken]),
      externalSubtitles: [],
      introRange: nil,
      creditsStart: nil,
      playSessionID: "sess-\(stream.sourceID.uuidString)"
    )
  }
}

@Suite(.serialized)
@MainActor
struct TheaterPlaybackSessionTests {
  @Test func startsFromCrossSourceProgressAndSwitchesSourcePreservingTimestamp() async throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterPlaybackTests-\(UUID().uuidString)"
    )
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let registry = MediaSourceRegistry(providers: [PlaybackStubProvider()])
    let container = AppContainer(
      modelContainer: modelContainer,
      vault: vault,
      sourceRegistry: registry
    )

    let sourceA = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Emby A",
      baseURL: try #require(URL(string: "https://emby-a.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let sourceB = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Emby B",
      baseURL: try #require(URL(string: "https://emby-b.example.com")),
      isEnabled: true,
      priority: 1,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    try await container.store.saveSource(config: sourceA, secret: MediaSourceSecret(accessToken: "token-a"))
    try await container.store.saveSource(config: sourceB, secret: MediaSourceSecret(accessToken: "token-b"))

    let movieID = CanonicalMediaID(kind: .movie, tmdbID: 693134)
    // 预置跨源断点（上次在 Emby A 看到 1800s）
    _ = try container.store.upsertProgress(
      canonicalID: movieID,
      positionSeconds: 1800,
      durationSeconds: 7200,
      sourceID: sourceA.id
    )

    let streamA = ResolvedStream(
      id: "stream-a",
      sourceID: sourceA.id,
      sourceName: "Emby A",
      sourceKind: .emby,
      remoteItemID: "100",
      mediaSourceID: "ms-a",
      displayLabel: "4K Remux",
      container: "MKV",
      width: 3840,
      height: 2160,
      videoCodec: "HEVC",
      hdrFormat: "Dolby Vision",
      audioSummary: "Atmos",
      bitRate: 50_000_000,
      fileSizeBytes: nil,
      latencyMs: 20
    )
    let streamB = ResolvedStream(
      id: "stream-b",
      sourceID: sourceB.id,
      sourceName: "Emby B",
      sourceKind: .emby,
      remoteItemID: "200",
      mediaSourceID: "ms-b",
      displayLabel: "1080p",
      container: "MP4",
      width: 1920,
      height: 1080,
      videoCodec: "H264",
      hdrFormat: nil,
      audioSummary: "AAC",
      bitRate: 10_000_000,
      fileSizeBytes: nil,
      latencyMs: 30
    )

    let detail = MediaDetail(
      canonicalID: movieID,
      imdbID: "tt15239678",
      title: "Dune: Part Two",
      originalTitle: nil,
      tagline: nil,
      overview: nil,
      posterPath: nil,
      backdropPath: nil,
      logoPath: nil,
      releaseDate: "2024-02-27",
      runtimeMinutes: 166,
      voteAverage: 8.3,
      status: "Released",
      genres: [],
      cast: [],
      seasons: [],
      recommendations: []
    )

    let request = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: nil,
      episodeNumber: nil,
      episodeTitle: nil,
      initialStream: streamA,
      availableStreams: [streamA, streamB]
    )
    let mockEngine = MockTheaterEngine()
    let session = TheaterPlaybackSession(launchRequest: request, container: container, engine: mockEngine)

    await session.start()
    #expect(mockEngine.loadedSources.count == 1)
    #expect(mockEngine.loadedSources[0].1 == 1800)
    #expect(mockEngine.loadedSources[0].0.httpHeaders["X-Emby-Token"] == "token-a")

    // 播放推进到 2500s 后在播放内无缝切到 Emby B
    await session.seek(to: 2500, precise: true)
    await session.switchStream(to: streamB)

    #expect(mockEngine.loadedSources.count == 2)
    #expect(mockEngine.loadedSources[1].1 == 2500)
    #expect(mockEngine.loadedSources[1].0.httpHeaders["X-Emby-Token"] == "token-b")
    #expect(session.activeStream.id == streamB.id)

    session.close()
    #expect(mockEngine.stopCount == 1)
    let persisted = try container.store.progress(for: movieID)
    #expect(persisted?.positionSeconds == 2500)
    #expect(persisted?.lastSourceID == sourceB.id)
  }

  @Test func volumeAdjustmentAndQuickPointerExitAutoHideWork() async throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterChromeTests-\(UUID().uuidString)"
    )
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let registry = MediaSourceRegistry(providers: [PlaybackStubProvider()])
    let container = AppContainer(
      modelContainer: modelContainer,
      vault: vault,
      sourceRegistry: registry
    )

    let source = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Emby",
      baseURL: try #require(URL(string: "https://emby.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: false,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    try await container.store.saveSource(config: source, secret: MediaSourceSecret(accessToken: "tok"))

    let movieID = CanonicalMediaID(kind: .movie, tmdbID: 123)
    let stream = ResolvedStream(
      id: "s1",
      sourceID: source.id,
      sourceName: "Emby",
      sourceKind: .emby,
      remoteItemID: "1",
      mediaSourceID: "ms1",
      displayLabel: "1080p",
      container: "MKV",
      width: 1920,
      height: 1080,
      videoCodec: "H264",
      hdrFormat: nil,
      audioSummary: "AAC",
      bitRate: 8_000_000,
      fileSizeBytes: nil,
      latencyMs: 10
    )
    let detail = MediaDetail(
      canonicalID: movieID,
      imdbID: nil,
      title: "Test",
      originalTitle: nil,
      tagline: nil,
      overview: nil,
      posterPath: nil,
      backdropPath: nil,
      logoPath: nil,
      releaseDate: nil,
      runtimeMinutes: 100,
      voteAverage: nil,
      status: nil,
      genres: [],
      cast: [],
      seasons: [],
      recommendations: []
    )
    let request = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: nil,
      episodeNumber: nil,
      episodeTitle: nil,
      initialStream: stream,
      availableStreams: [stream]
    )
    let mockEngine = MockTheaterEngine()
    let session = TheaterPlaybackSession(launchRequest: request, container: container, engine: mockEngine)
    await session.start()

    // 音量拖动至 0 自动静音，拖回正值自动取消静音，静音状态下点击恢复默认音量
    session.setVolume(0)
    #expect(session.isMuted)
    #expect(mockEngine.isMuted)

    session.toggleMute()
    #expect(!session.isMuted)
    #expect(session.volume == 0.5)

    session.setVolume(0.75)
    #expect(session.volume == 0.75)
    #expect(!session.isMuted)

    // 指针移出窗口后在极短间隔内自动隐藏控制栏
    #expect(session.isChromeVisible)
    session.handlePointerHoverChanged(false)
    try await Task.sleep(for: .milliseconds(350))
    #expect(!session.isChromeVisible)

    // 指针移回窗口立即恢复显示
    session.handlePointerHoverChanged(true)
    #expect(session.isChromeVisible)

    // 水平镜像开关同步至底层播放引擎
    #expect(!session.isHorizontallyMirrored)
    session.toggleHorizontalMirror()
    #expect(session.isHorizontallyMirrored)
    #expect(mockEngine.isHorizontallyMirrored)

    // 实时下载速率与解码模式透传至会话状态
    mockEngine.onNetworkSpeedUpdate?(4_500_000)
    #expect(session.networkDownloadBytesPerSecond == 4_500_000)
    #expect(session.decodingInfo?.backend == .directSampleBuffer)
    #expect(session.decodingInfo?.isDolbyVisionPassthrough == true)
    #expect(!PlaybackDecodingInfo(backend: .directSampleBuffer, isHardwareAccelerated: true, isDolbyVisionPassthrough: true).localizedModeLabel.isEmpty)
    #expect(!PlaybackDecodingInfo(backend: .mpv, isHardwareAccelerated: false).localizedModeLabel.isEmpty)

    session.close()
  }

  @Test func phase1ControlsRotationFrameSteppingPiPMirroredScreenshotSubtitlesAndTrackMemory() async throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterPhase1Tests-\(UUID().uuidString)"
    )
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let registry = MediaSourceRegistry(providers: [PlaybackStubProvider()])

    final class SeasonStubCatalog: CatalogProvider {
      func fetchTrending(kind: MediaKind?, timeWindow: String, page: Int) async throws -> PagedMediaResult {
        PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
      }
      func fetchMovieList(category: String, page: Int) async throws -> PagedMediaResult {
        PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
      }
      func fetchTVList(category: String, page: Int) async throws -> PagedMediaResult {
        PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
      }
      func discover(_ filter: DiscoverFilter) async throws -> PagedMediaResult {
        PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
      }
      func fetchDetail(for id: CanonicalMediaID) async throws -> MediaDetail { throw URLError(.fileDoesNotExist) }
      func fetchSeasonDetail(tvID: Int, seasonNumber: Int) async throws -> SeasonDetail {
        SeasonDetail(
          seasonNumber: seasonNumber,
          name: "Season \(seasonNumber)",
          overview: nil,
          posterPath: nil,
          episodes: [
            EpisodeDetail(
              seasonNumber: seasonNumber,
              episodeNumber: 1,
              name: "S\(seasonNumber) Premiere",
              overview: nil,
              stillPath: nil,
              airDate: "2024-01-01",
              runtimeMinutes: 45,
              voteAverage: nil
            ),
          ]
        )
      }
      func fetchPersonDetail(personID: Int) async throws -> PersonDetail { throw URLError(.fileDoesNotExist) }
      func fetchGenres(kind: MediaKind) async throws -> [MediaGenre] { [] }
      func search(query: String, page: Int) async throws -> PagedSearchResult {
        PagedSearchResult(page: 1, totalPages: 1, totalResults: 0, media: [], people: [])
      }
    }

    let container = AppContainer(
      modelContainer: modelContainer,
      vault: vault,
      sourceRegistry: registry,
      catalogProvider: SeasonStubCatalog()
    )

    let source = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Emby",
      baseURL: try #require(URL(string: "https://emby.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: false,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    try await container.store.saveSource(config: source, secret: MediaSourceSecret(accessToken: "tok"))

    let tvID = CanonicalMediaID(kind: .tv, tmdbID: 999)
    // 预置本剧跨集轨道偏好：日语配音 + 简体中文字幕
    _ = try container.store.setTrackPreferences(
      audioLanguage: .some("ja"),
      subtitleLanguage: .some("zh-hans"),
      subtitlesDisabled: false,
      for: tvID,
      titleSnapshot: "Demo Anime"
    )

    let stream = ResolvedStream(
      id: "s1",
      sourceID: source.id,
      sourceName: "Emby",
      sourceKind: .emby,
      remoteItemID: "1",
      mediaSourceID: "ms1",
      displayLabel: "1080p",
      container: "MKV",
      width: 1920,
      height: 1080,
      videoCodec: "HEVC",
      hdrFormat: nil,
      audioSummary: nil,
      bitRate: nil,
      fileSizeBytes: nil,
      latencyMs: 10
    )
    let s1Finale = EpisodeDetail(
      seasonNumber: 1,
      episodeNumber: 12,
      name: "Finale",
      overview: nil,
      stillPath: nil,
      airDate: "2023-12-20",
      runtimeMinutes: 24,
      voteAverage: nil
    )
    let detail = MediaDetail(
      canonicalID: tvID,
      imdbID: nil,
      title: "Demo Anime",
      originalTitle: nil,
      tagline: nil,
      overview: nil,
      posterPath: nil,
      backdropPath: nil,
      logoPath: nil,
      releaseDate: "2023-10-01",
      runtimeMinutes: 24,
      voteAverage: 8.6,
      status: nil,
      genres: [],
      cast: [],
      seasons: [
        SeasonSummary(seasonNumber: 0, name: "Specials", overview: nil, posterPath: nil, airDate: nil, episodeCount: 2),
        SeasonSummary(seasonNumber: 1, name: "Season 1", overview: nil, posterPath: nil, airDate: nil, episodeCount: 12),
        SeasonSummary(seasonNumber: 2, name: "Season 2", overview: nil, posterPath: nil, airDate: nil, episodeCount: 12),
      ],
      recommendations: []
    )

    let mockEngine = MockTheaterEngine()
    mockEngine.isPictureInPictureSupported = true
    mockEngine.audioTracks = [
      MediaTrack(id: "a-en", kind: .audio, title: "English", languageCode: "eng", isExternal: false, externalURL: nil),
      MediaTrack(id: "a-ja", kind: .audio, title: "Japanese", languageCode: "jpn", isExternal: false, externalURL: nil),
    ]
    mockEngine.selectedAudioTrackID = "a-en"
    mockEngine.embeddedSubtitleTracks = [
      MediaTrack(id: "s-en", kind: .subtitle, title: "English", languageCode: "eng", isExternal: false, externalURL: nil),
      MediaTrack(id: "s-zh", kind: .subtitle, title: "Chinese (Simplified)", languageCode: "zho", isExternal: false, externalURL: nil),
    ]
    mockEngine.selectedEmbeddedSubtitleTrackID = "s-en"

    // 构造 2x1 像素测试图（左红右蓝），验证开启水平镜像后截图输出变为左蓝右红
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var rawPixels: [UInt8] = [
      255, 0, 0, 255,   // left = red
      0, 0, 255, 255,   // right = blue
    ]
    let sampleImage = rawPixels.withUnsafeMutableBytes { ptr -> CGImage? in
      guard let ctx = CGContext(
        data: ptr.baseAddress,
        width: 2,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 8,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { return nil }
      return ctx.makeImage()
    }
    mockEngine.sampleScreenshotImage = try #require(sampleImage)

    let request = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: 1,
      episodeNumber: 12,
      episodeTitle: "Finale",
      seasonEpisodes: [s1Finale],
      initialStream: stream,
      availableStreams: [stream]
    )
    let session = TheaterPlaybackSession(launchRequest: request, container: container, engine: mockEngine)
    await session.start()

    // 1. 跨集音轨与字幕偏好自动恢复
    #expect(session.selectedAudioTrackID == "a-ja")
    #expect(session.selectedEmbeddedSubtitleTrackID == "s-zh")

    // 2. 跨季下一集探测（跳过 Season 0，自动解析 S2E1）
    await session.probeCrossSeasonNextEpisodeIfNeeded()
    #expect(session.nextEpisode?.seasonNumber == 2)
    #expect(session.nextEpisode?.episodeNumber == 1)

    // 3. 画面旋转、逐帧（自动暂停）、PiP
    session.rotateClockwise()
    #expect(session.rotation == .degrees90)
    #expect(mockEngine.rotation == .degrees90)
    session.rotateCounterClockwise()
    #expect(session.rotation == .degrees0)

    session.stepFrame(forward: true)
    #expect(mockEngine.pauseCount >= 1)
    #expect(mockEngine.stepForwardCount == 1)

    session.togglePictureInPicture()
    #expect(mockEngine.pipToggleCount == 1)
    #expect(session.isPictureInPictureActive == true)

    // 4. 水平镜像截图像素翻转验证
    session.toggleHorizontalMirror()
    let captured = try #require(await session.captureProcessedScreenshotImage())
    var outPixels = [UInt8](repeating: 0, count: 8)
    let outCtx = outPixels.withUnsafeMutableBytes { ptr in
      CGContext(
        data: ptr.baseAddress,
        width: 2,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 8,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    }
    outCtx?.draw(captured, in: CGRect(x: 0, y: 0, width: 2, height: 1))
    // 镜像后左侧像素应为蓝色 (R<20, B>230)，右侧应为红色 (R>230, B<20)
    #expect(outPixels[2] > 230 && outPixels[0] < 20)
    #expect(outPixels[4] > 230 && outPixels[6] < 20)

    // 5. 本地 ASS 字幕导入、时间偏移与开关恢复
    let tempSub = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).ass")
    let assText = """
    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:10.00,0:00:15.00,Default,,0,0,0,,{\\b1}Test ASS Cue
    """
    try assText.write(to: tempSub, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: tempSub) }

    await session.importLocalSubtitle(from: tempSub)
    #expect(session.localSubtitles.count == 1)
    #expect(session.isExternalSubtitleSelected)

    await session.seek(to: 11.0, precise: true)
    #expect(session.activeSubtitleCues.first?.text == "Test ASS Cue")

    // 延后 2.0s 后 11.0s 不再命中该条字幕
    session.adjustSubtitleOffset(by: 2.0)
    #expect(session.activeSubtitleCues.isEmpty)

    session.resetSubtitleOffset()
    #expect(session.activeSubtitleCues.first?.text == "Test ASS Cue")

    // 关闭再开启字幕应自动恢复刚才的外挂字幕
    session.toggleSubtitles()
    #expect(!session.hasAnyActiveSubtitle)
    #expect(session.activeSubtitleCues.isEmpty)

    session.toggleSubtitles()
    try await Task.sleep(for: .milliseconds(50))
    #expect(session.hasAnyActiveSubtitle)

    session.close()
  }

  @Test func directUnscrapedPlaybackSkipsLocalProgressWithoutCorruptingCatalogStore() async throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterUnscrapedTests-\(UUID().uuidString)"
    )
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let registry = MediaSourceRegistry(providers: [PlaybackStubProvider()])
    let container = AppContainer(
      modelContainer: modelContainer,
      vault: vault,
      sourceRegistry: registry
    )

    let source = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Home NAS",
      baseURL: try #require(URL(string: "https://nas.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    try await container.store.saveSource(config: source, secret: MediaSourceSecret(accessToken: "tok"))

    let rawStream = ResolvedStream(
      id: "raw-1",
      sourceID: source.id,
      sourceName: source.displayName,
      sourceKind: .emby,
      remoteItemID: "concert-99",
      mediaSourceID: "ms-concert",
      displayLabel: "Concert.4K.mkv",
      container: "MKV",
      width: 3840,
      height: 2160,
      videoCodec: "HEVC",
      hdrFormat: nil,
      audioSummary: nil,
      bitRate: nil,
      fileSizeBytes: nil,
      latencyMs: 10
    )
    let unscrapedItem = SourceBrowseItem(
      id: "browse-raw-1",
      sourceID: source.id,
      sourceName: source.displayName,
      sourceKind: .emby,
      remoteItemID: "concert-99",
      kind: .video,
      title: "Private Concert 2024",
      subtitle: nil,
      overview: nil,
      year: 2024,
      seasonNumber: nil,
      episodeNumber: nil,
      canonicalID: nil,
      imageURL: nil,
      imageHeaders: [:],
      streams: [rawStream]
    )

    let request = try #require(PlaybackLaunchRequest.direct(from: unscrapedItem))
    #expect(request.isCatalogBacked == false)

    let mockEngine = MockTheaterEngine()
    let session = TheaterPlaybackSession(launchRequest: request, container: container, engine: mockEngine)
    await session.start()
    await session.seek(to: 600, precise: true)
    session.close()

    // 未刮削视频不得在本地写入假 tmdb:movie:0 记录污染 Continue Watching
    let allLocal = try container.store.recentProgressRecords()
    #expect(allLocal.isEmpty)
  }

  @Test func dualSubtitlesSupportPrimaryAndSecondarySelectionCollisionAndToggle() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OlyDualSub-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let zhURL = dir.appendingPathComponent("zh.srt")
    let enURL = dir.appendingPathComponent("en.srt")
    try "1\n00:00:00,000 --> 00:00:10,000\n今晚的星空真美\n".write(to: zhURL, atomically: true, encoding: .utf8)
    try "1\n00:00:00,000 --> 00:00:10,000\nThe stars are bright tonight.\n".write(to: enURL, atomically: true, encoding: .utf8)

    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterDualSubTests-\(UUID().uuidString)"
    )
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let registry = MediaSourceRegistry(providers: [PlaybackStubProvider()])
    let container = AppContainer(
      modelContainer: modelContainer,
      vault: vault,
      sourceRegistry: registry
    )

    let source = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Emby",
      baseURL: try #require(URL(string: "https://emby.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    try await container.store.saveSource(config: source, secret: MediaSourceSecret(accessToken: "tok"))

    let stream = ResolvedStream(
      id: "dual-stream-1",
      sourceID: source.id,
      sourceName: "Emby",
      sourceKind: .emby,
      remoteItemID: "movie-dual",
      mediaSourceID: "ms-dual",
      displayLabel: "Dual.4K.mkv",
      container: "MKV",
      width: 3840,
      height: 2160,
      videoCodec: "HEVC",
      hdrFormat: nil,
      audioSummary: nil,
      bitRate: nil,
      fileSizeBytes: nil,
      latencyMs: 10
    )
    let media = MediaDetail(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 777),
      imdbID: nil,
      title: "Dual Sub Movie",
      originalTitle: nil,
      tagline: nil,
      overview: nil,
      posterPath: nil,
      backdropPath: nil,
      logoPath: nil,
      releaseDate: "2025-01-01",
      runtimeMinutes: 120,
      voteAverage: 8.5,
      status: "Released",
      genres: [],
      cast: [],
      seasons: [],
      recommendations: []
    )
    let request = PlaybackLaunchRequest(
      media: media,
      seasonNumber: nil,
      episodeNumber: nil,
      episodeTitle: nil,
      initialStream: stream,
      availableStreams: [stream]
    )

    let mockEngine = MockTheaterEngine()
    mockEngine.supportsSecondaryEmbeddedSubtitleTrack = true
    mockEngine.embeddedSubtitleTracks = [
      MediaTrack(id: "1", kind: .subtitle, title: "简体中文 (内嵌)", languageCode: "zh", isExternal: false, externalURL: nil),
      MediaTrack(id: "2", kind: .subtitle, title: "English (Embedded)", languageCode: "en", isExternal: false, externalURL: nil),
    ]
    let session = TheaterPlaybackSession(launchRequest: request, container: container, engine: mockEngine)
    await session.start()
    await session.seek(to: 2.0, precise: true)

    // 1. 导入主字幕（简体中文）并作为主字幕，再导入英文作为副字幕
    await session.importLocalSubtitle(from: zhURL)
    let zhOption = try #require(session.localSubtitles.first)
    await session.importLocalSubtitle(from: enURL)
    let enOption = try #require(session.localSubtitles.last)

    await session.selectExternalSubtitle(zhOption, persistPreference: false)
    await session.selectSecondaryExternalSubtitle(enOption)

    #expect(session.selectedExternalSubtitleID == zhOption.id)
    #expect(session.selectedSecondaryExternalSubtitleID == enOption.id)
    #expect(session.secondarySubtitleDisplayName == enOption.title)
    #expect(session.activeSubtitleCues.first?.text == "今晚的星空真美")
    #expect(session.activeSecondarySubtitleCues.first?.text == "The stars are bright tonight.")
    #expect(!session.availableSecondaryLocalSubtitles.contains(where: { $0.id == zhOption.id }))
    #expect(session.availableSecondaryLocalSubtitles.contains(where: { $0.id == enOption.id }))

    // 2. 选择与副字幕相同的主字幕应自动清除副字幕，避免重复叠加
    await session.selectExternalSubtitle(enOption, persistPreference: false)
    #expect(session.selectedSecondaryExternalSubtitleID == nil)
    #expect(session.activeSecondarySubtitleCues.isEmpty)

    // 2b. 内嵌主字幕 + 外挂副字幕混合时同样应启用统一桥接防重叠
    session.selectEmbeddedSubtitle(id: "1", persistPreference: false)
    #expect(mockEngine.forceOverlaySubtitleBridge == false)
    await session.selectSecondaryExternalSubtitle(enOption)
    #expect(mockEngine.forceOverlaySubtitleBridge == true)
    session.disableSecondarySubtitles()
    #expect(mockEngine.forceOverlaySubtitleBridge == false)

    // 3. MPV 双内嵌字幕支持 + 回调推送（并要求统一桥接到上层整体排版防重叠）
    session.selectEmbeddedSubtitle(id: "1", persistPreference: false)
    #expect(mockEngine.forceOverlaySubtitleBridge == false)
    session.selectSecondaryEmbeddedSubtitle(id: "2")
    #expect(mockEngine.selectedEmbeddedSubtitleTrackID == "1")
    #expect(mockEngine.secondaryEmbeddedSubtitleTrackID == "2")
    #expect(mockEngine.forceOverlaySubtitleBridge == true)
    mockEngine.onSecondaryEmbeddedSubtitleCuesUpdate?([SubtitleCue(id: 99, startTime: 0, endTime: 5, text: "Embedded English")])
    #expect(session.activeSecondarySubtitleCues.first?.text == "Embedded English")
    #expect(!session.availableSecondaryEmbeddedTracks.contains(where: { $0.id == "1" }))

    // 4. 快捷关闭与恢复应同时保留主副字幕
    session.disableSubtitles(persistPreference: false)
    #expect(!session.hasAnyActiveSubtitle)
    #expect(session.activeSubtitleCues.isEmpty)
    #expect(session.activeSecondarySubtitleCues.isEmpty)
    #expect(mockEngine.secondaryEmbeddedSubtitleTrackID == nil)
    #expect(mockEngine.forceOverlaySubtitleBridge == false)

    session.toggleSubtitles()
    #expect(session.selectedEmbeddedSubtitleTrackID == "1")
    #expect(session.selectedSecondaryEmbeddedSubtitleTrackID == "2")
    #expect(mockEngine.forceOverlaySubtitleBridge == true)

    // 5. 单独关闭副字幕不影响主字幕，且单轨恢复非强制桥接
    session.disableSecondarySubtitles()
    #expect(session.selectedEmbeddedSubtitleTrackID == "1")
    #expect(session.selectedSecondaryEmbeddedSubtitleTrackID == nil)
    #expect(mockEngine.secondaryEmbeddedSubtitleTrackID == nil)
    #expect(mockEngine.forceOverlaySubtitleBridge == false)

    session.close()
  }

  @Test func hybridEngineFallsBackToMPVWhenSelectingSecondaryEmbeddedSubtitle() async throws {
    let directMock = MockTheaterEngine()
    directMock.embeddedSubtitleTracks = [
      MediaTrack(id: "direct-sub-2", kind: .subtitle, title: "简体中文", languageCode: "chi", isExternal: false, externalURL: nil),
      MediaTrack(id: "direct-sub-3", kind: .subtitle, title: "English", languageCode: "eng", isExternal: false, externalURL: nil),
    ]
    let mpvMock = MockTheaterEngine()
    mpvMock.supportsSecondaryEmbeddedSubtitleTrack = true
    mpvMock.embeddedSubtitleTracks = [
      MediaTrack(id: "1", kind: .subtitle, title: "简体中文", languageCode: "chi", isExternal: false, externalURL: nil),
      MediaTrack(id: "2", kind: .subtitle, title: "English", languageCode: "eng", isExternal: false, externalURL: nil),
    ]

    let hybrid = HybridPlaybackEngine(
      avEngineFactory: { MockTheaterEngine() },
      directEngineFactory: { directMock },
      mpvEngineFactory: { mpvMock }
    )
    #expect(hybrid.supportsSecondaryEmbeddedSubtitleTrack == true)

    let mkvURL = URL(fileURLWithPath: "/tmp/sample_dual_fallback.mkv")
    _ = try await hybrid.load(source: PlaybackSource(url: mkvURL, preferredBackend: .directSampleBuffer), initialRotation: .degrees0, startTime: nil)
    hybrid.play()
    await hybrid.seek(to: 42, precise: false)
    hybrid.selectEmbeddedSubtitleTrack(id: "direct-sub-2")

    // 选择第二个内嵌字幕时，应自动无缝切换至 MPV 并按顺序映射主/副轨 ID
    hybrid.selectSecondaryEmbeddedSubtitleTrack(id: "direct-sub-3")
    try await Task.sleep(for: .milliseconds(80))

    #expect(hybrid.activeBackend == .mpv)
    #expect(mpvMock.loadedSources.first?.1 == 42)
    #expect(mpvMock.selectedEmbeddedSubtitleTrackID == "1")
    #expect(mpvMock.secondaryEmbeddedSubtitleTrackID == "2")
    #expect(mpvMock.state == .playing)
  }

  @Test func dualSubtitlePreferencesPersistAndRestoreOnNextPlayback() async throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterDualSubPersistTests-\(UUID().uuidString)"
    )
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let registry = MediaSourceRegistry(providers: [PlaybackStubProvider()])
    let container = AppContainer(
      modelContainer: modelContainer,
      vault: vault,
      sourceRegistry: registry
    )

    let source = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Emby",
      baseURL: try #require(URL(string: "https://emby.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    try await container.store.saveSource(config: source, secret: MediaSourceSecret(accessToken: "tok"))

    let stream = ResolvedStream(
      id: "persist-dual-1",
      sourceID: source.id,
      sourceName: "Emby",
      sourceKind: .emby,
      remoteItemID: "movie-persist-dual",
      mediaSourceID: "ms-persist-dual",
      displayLabel: "Persist.4K.mkv",
      container: "MKV",
      width: 3840,
      height: 2160,
      videoCodec: "HEVC",
      hdrFormat: nil,
      audioSummary: nil,
      bitRate: nil,
      fileSizeBytes: nil,
      latencyMs: 10
    )
    let media = MediaDetail(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 888),
      imdbID: nil,
      title: "Persist Dual Sub Movie",
      originalTitle: nil,
      tagline: nil,
      overview: nil,
      posterPath: nil,
      backdropPath: nil,
      logoPath: nil,
      releaseDate: "2025-01-01",
      runtimeMinutes: 120,
      voteAverage: 8.5,
      status: "Released",
      genres: [],
      cast: [],
      seasons: [],
      recommendations: []
    )
    let request = PlaybackLaunchRequest(
      media: media,
      seasonNumber: nil,
      episodeNumber: nil,
      episodeTitle: nil,
      initialStream: stream,
      availableStreams: [stream]
    )

    let tracks = [
      MediaTrack(id: "1", kind: .subtitle, title: "简体中文", languageCode: "zh-Hans", isExternal: false, externalURL: nil),
      MediaTrack(id: "2", kind: .subtitle, title: "English", languageCode: "en", isExternal: false, externalURL: nil),
    ]

    // 第一次播放：选择简体中文主字幕 + 英文副字幕
    let engine1 = MockTheaterEngine()
    engine1.supportsSecondaryEmbeddedSubtitleTrack = true
    engine1.embeddedSubtitleTracks = tracks
    let session1 = TheaterPlaybackSession(launchRequest: request, container: container, engine: engine1)
    await session1.start()
    session1.selectEmbeddedSubtitle(id: "1")
    session1.selectSecondaryEmbeddedSubtitle(id: "2")
    session1.close()

    let saved = try #require(try container.store.watchlistEntry(for: media.canonicalID))
    #expect(saved.preferredSubtitleLanguage != nil)
    #expect(saved.preferredSecondarySubtitleLanguage != nil)
    #expect(saved.prefersSubtitlesDisabled == false)

    // 第二次重新打开播放会话：应自动恢复主/副双字幕并启用统一桥接
    let engine2 = MockTheaterEngine()
    engine2.supportsSecondaryEmbeddedSubtitleTrack = true
    engine2.embeddedSubtitleTracks = tracks
    let session2 = TheaterPlaybackSession(launchRequest: request, container: container, engine: engine2)
    await session2.start()

    #expect(session2.selectedEmbeddedSubtitleTrackID == "1")
    #expect(session2.selectedSecondaryEmbeddedSubtitleTrackID == "2")
    #expect(engine2.forceOverlaySubtitleBridge == true)

    // 主动关闭副字幕后，持久化偏好应被清空，下次不再恢复副字幕
    session2.disableSecondarySubtitles()
    session2.close()

    let cleared = try #require(try container.store.watchlistEntry(for: media.canonicalID))
    #expect(cleared.preferredSubtitleLanguage != nil)
    #expect(cleared.preferredSecondarySubtitleLanguage == nil)

    let engine3 = MockTheaterEngine()
    engine3.supportsSecondaryEmbeddedSubtitleTrack = true
    engine3.embeddedSubtitleTracks = tracks
    let session3 = TheaterPlaybackSession(launchRequest: request, container: container, engine: engine3)
    await session3.start()
    #expect(session3.selectedEmbeddedSubtitleTrackID == "1")
    #expect(session3.selectedSecondaryEmbeddedSubtitleTrackID == nil)
    session3.close()
  }
}
