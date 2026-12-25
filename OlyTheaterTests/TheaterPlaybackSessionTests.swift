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
  var chapters: [ChapterMark] = []

  var onStateChange: ((PlaybackState) -> Void)?
  var onTimeUpdate: ((TimeInterval) -> Void)?
  var onDurationUpdate: ((TimeInterval) -> Void)?
  var onBufferedTimeUpdate: ((TimeInterval) -> Void)?
  var onNetworkSpeedUpdate: ((Double?) -> Void)?
  var onEnded: (() -> Void)?
  var onPiPStateChange: ((Bool) -> Void)?
  var onVideoRectChange: ((CGRect) -> Void)?

  var loadedSources: [(PlaybackSource, TimeInterval?)] = []
  var playCount = 0
  var stopCount = 0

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
    state = .paused
    onStateChange?(.paused)
  }

  func seek(to time: TimeInterval, precise: Bool) async {
    currentTime = time
    onTimeUpdate?(time)
  }

  func setRate(_ rate: Float) { playbackRate = rate }
  func stepFrame(forward: Bool) {}
  func setVolume(_ volume: Float) { self.volume = volume }
  func setMuted(_ muted: Bool) { isMuted = muted }
  func setRotation(_ rotation: VideoRotation) { self.rotation = rotation }
  func setHorizontalMirror(_ mirrored: Bool) { isHorizontallyMirrored = mirrored }
  func setVideoFillMode(_ fill: Bool) { fillsContainer = fill }
  func selectAudioTrack(id: String?) { selectedAudioTrackID = id }
  func selectEmbeddedSubtitleTrack(id: String?) { selectedEmbeddedSubtitleTrackID = id }
  func togglePictureInPicture() {}
  func captureCurrentFramePixelBuffer() -> CVReadOnlyPixelBuffer? { nil }
  func captureCurrentFrameCGImage(rotation: VideoRotation) async -> CGImage? { nil }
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
}
