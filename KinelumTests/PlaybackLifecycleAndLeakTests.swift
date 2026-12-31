#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import CoreGraphics
import CoreVideo
import Foundation
import KineCore
import KineModel
@testable import Kinelum
import SwiftData
import Testing

@MainActor
private final class LeakTestInteractiveView: PlaybackPlatformView, PlaybackInteractiveView {
  var isTrackpadGesturesEnabled: Bool = false
  var onSingleClick: (() -> Void)?
  var onDoubleClick: (() -> Void)?
  var onMouseActivity: (() -> Void)?
  var onMouseExited: (() -> Void)?
  var onScrollVolume: ((Float) -> Void)?
  var onScrollSeek: ((TimeInterval, Bool) -> Void)?
  var onPinchFullScreen: ((Bool) -> Void)?
}

@MainActor
private final class LeakTestPlaybackEngine: PlaybackEngine {
  var state: PlaybackState = .idle
  var currentTime: TimeInterval = 0
  var duration: TimeInterval = 3600
  var bufferedTime: TimeInterval = 0
  var playbackRate: Float = 1.0
  var volume: Float = 1.0
  var isMuted: Bool = false
  var rotation: VideoRotation = .degrees0
  var fillsContainer: Bool = false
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
  var onTracksUpdate: (() -> Void)?
  var onEnded: (() -> Void)?
  var onPiPStateChange: ((Bool) -> Void)?
  var onVideoRectChange: ((CGRect) -> Void)?
  var onVideoDisplaySizeUpdate: ((CGSize) -> Void)?
  var onEmbeddedSubtitleCuesUpdate: (([SubtitleCue]) -> Void)?
  var onSecondaryEmbeddedSubtitleCuesUpdate: (([SubtitleCue]) -> Void)?

  let hostView = LeakTestInteractiveView(frame: .zero)
  var stopCount = 0

  func makeVideoHostView() -> PlaybackPlatformView { hostView }

  func load(
    source: PlaybackSource,
    initialRotation: VideoRotation,
    startTime: TimeInterval?
  ) async throws -> MediaMetadata {
    state = .ready
    onStateChange?(.ready)
    return MediaMetadata(
      url: source.url,
      title: "Leak Test",
      duration: duration,
      baseDisplaySize: CGSize(width: 1920, height: 1080),
      containerFormat: "MP4",
      videoCodec: "H264",
      audioCodec: "AAC",
      frameRate: 24,
      bitRate: 5_000_000,
      isHDR: false,
      colorSpaceName: nil,
      fileSizeBytes: nil
    )
  }

  func play() {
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
    onStateChange?(.idle)
  }
}

@MainActor
private func makeTestLaunchRequest(tmdbID: Int = 42) -> PlaybackLaunchRequest {
  let sourceID = UUID()
  let stream = ResolvedStream(
    id: "leak-stream-\(tmdbID)",
    sourceID: sourceID,
    sourceName: "Test Emby",
    sourceKind: .emby,
    remoteItemID: "item-\(tmdbID)",
    mediaSourceID: "ms-\(tmdbID)",
    displayLabel: "1080p",
    container: "MP4",
    width: 1920,
    height: 1080,
    videoCodec: "H264",
    hdrFormat: nil,
    audioSummary: "AAC",
    bitRate: 5_000_000,
    fileSizeBytes: nil,
    latencyMs: 10
  )
  let detail = MediaDetail(
    canonicalID: CanonicalMediaID(kind: .movie, tmdbID: tmdbID),
    imdbID: nil,
    title: "Leak Test Movie \(tmdbID)",
    originalTitle: nil,
    tagline: nil,
    overview: nil,
    posterPath: nil,
    backdropPath: nil,
    logoPath: nil,
    releaseDate: "2025-01-01",
    runtimeMinutes: 60,
    voteAverage: 7.5,
    status: "Released",
    genres: [],
    cast: [],
    seasons: [],
    recommendations: []
  )
  return PlaybackLaunchRequest(
    media: detail,
    seasonNumber: nil,
    episodeNumber: nil,
    episodeTitle: nil,
    initialStream: stream,
    availableStreams: [stream]
  )
}

@MainActor
private func makeTestContainer() throws -> AppContainer {
  let modelContainer = try PersistenceStore.makeContainer(
    inMemory: true,
    name: "KinelumLeakTests-\(UUID().uuidString)"
  )
  let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
  return AppContainer(modelContainer: modelContainer, vault: vault)
}

@Suite(.serialized)
@MainActor
struct PlaybackLifecycleAndLeakTests {
  @Test func sessionDeallocatesAfterCloseAndClearsAllCallbacks() throws {
    let container = try makeTestContainer()
    let engine = LeakTestPlaybackEngine()
    weak var weakSession: TheaterPlaybackSession?

    do {
      let request = makeTestLaunchRequest(tmdbID: 101)
      let session = TheaterPlaybackSession(launchRequest: request, container: container, engine: engine)
      weakSession = session

      #if canImport(AppKit)
      TheaterVideoSurface.applyCallbacks(
        on: engine.hostView,
        session: session,
        clickToTogglePlayPause: true,
        onToggleFullScreen: {}
      )
      session.onBecomeKeyWindow = {}
      session.onRequestToggleFullScreen = {}
      #endif

      #expect(weakSession != nil)
      session.close()

      #expect(engine.stopCount == 1)
      #expect(engine.onStateChange == nil)
      #expect(engine.onTimeUpdate == nil)
      #expect(engine.onDurationUpdate == nil)
      #expect(engine.onBufferedTimeUpdate == nil)
      #expect(engine.onNetworkSpeedUpdate == nil)
      #expect(engine.onEnded == nil)
      #expect(engine.onPiPStateChange == nil)
      #expect(engine.onVideoDisplaySizeUpdate == nil)
      #expect(engine.onEmbeddedSubtitleCuesUpdate == nil)
      #expect(engine.onSecondaryEmbeddedSubtitleCuesUpdate == nil)
      #expect(session.onBecomeKeyWindow == nil)
      #expect(session.onRequestToggleFullScreen == nil)

      #if canImport(AppKit)
      #expect(engine.hostView.onSingleClick == nil)
      #expect(engine.hostView.onDoubleClick == nil)
      #expect(engine.hostView.onMouseActivity == nil)
      #expect(engine.hostView.onMouseExited == nil)
      #expect(engine.hostView.onScrollVolume == nil)
      #expect(engine.hostView.onScrollSeek == nil)
      #expect(engine.hostView.onPinchFullScreen == nil)
      #endif
    }

    #expect(weakSession == nil)
  }

  @Test func closePreventsStaleEngineCallbacksFromReactivatingNowPlaying() throws {
    let container = try makeTestContainer()
    let engine = LeakTestPlaybackEngine()
    let request = makeTestLaunchRequest(tmdbID: 102)
    let session = TheaterPlaybackSession(launchRequest: request, container: container, engine: engine)

    let capturedStateCallback = engine.onStateChange
    engine.play()
    #expect(container.nowPlayingBridge.activeSession === session)
    #expect(container.sleepAssertionManager.isAssertionActive)

    session.close()
    #expect(container.nowPlayingBridge.activeSession == nil)
    #expect(!container.sleepAssertionManager.isAssertionActive)

    // 即使旧回调被延迟触发，关闭后也不得重新激活 Now Playing 或防休眠断言
    capturedStateCallback?(.playing)
    #expect(container.nowPlayingBridge.activeSession == nil)
    #expect(!container.sleepAssertionManager.isAssertionActive)
  }

  @Test func appContainerReusesSessionAndReleasesOnRequestCleanup() throws {
    let container = try makeTestContainer()
    weak var weakSession: TheaterPlaybackSession?
    let request = makeTestLaunchRequest(tmdbID: 103)
    _ = container.registerPlaybackRequest(request)
    let initialRevision = container.playbackCommandsRevision

    do {
      let first = container.playbackSession(for: request)
      weakSession = first
      let second = container.playbackSession(for: request)

      #expect(first === second)
      #expect(container.activePlaybackSessionCount == 1)
      #if os(macOS)
      #expect(container.activePlaybackRequestID == request.id)
      #expect(container.activePlaybackSession === first)
      #expect(container.playbackCommandsRevision > initialRevision)
      #endif
    }

    let revBeforeRelease = container.playbackCommandsRevision
    container.releasePlaybackRequest(id: request.id)

    #expect(container.playbackRequest(for: request.id) == nil)
    #expect(container.activePlaybackSessionCount == 0)
    #expect(container.activePlaybackSession == nil)
    #expect(container.activePlaybackRequestID == nil)
    #expect(container.playbackCommandsRevision > revBeforeRelease)
    #expect(weakSession == nil)
  }

  #if os(macOS)
  @Test func appContainerTracksActiveSessionSwitching() throws {
    let container = try makeTestContainer()
    let reqA = makeTestLaunchRequest(tmdbID: 201)
    let reqB = makeTestLaunchRequest(tmdbID: 202)
    _ = container.registerPlaybackRequest(reqA)
    _ = container.registerPlaybackRequest(reqB)

    let sessionA = container.playbackSession(for: reqA)
    let sessionB = container.playbackSession(for: reqB)
    #expect(container.activePlaybackSession === sessionB)

    container.setActivePlaybackRequest(id: reqA.id)
    #expect(container.activePlaybackSession === sessionA)

    container.releasePlaybackRequest(id: reqA.id)
    #expect(container.activePlaybackSession === sessionB)

    container.releasePlaybackRequest(id: reqB.id)
    #expect(container.activePlaybackSession == nil)
  }

  @Test func videoSurfaceDismantleClearsInteractiveCallbacks() {
    let view = LeakTestInteractiveView(frame: .zero)
    TheaterVideoSurface.applyCallbacks(
      on: view,
      session: nil,
      clickToTogglePlayPause: true,
      onToggleFullScreen: {}
    )
    #expect(view.onSingleClick != nil)
    #expect(view.onDoubleClick != nil)

    TheaterVideoSurface.dismantleNSView(view, coordinator: ())
    #expect(view.onSingleClick == nil)
    #expect(view.onDoubleClick == nil)
    #expect(view.onMouseActivity == nil)
    #expect(view.onMouseExited == nil)
    #expect(view.onScrollVolume == nil)
    #expect(view.onScrollSeek == nil)
    #expect(view.onPinchFullScreen == nil)
  }

  @Test func windowObserverTeardownRemovesObserversAndCallbacks() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let observerView = MacPlayerWindowObserver.ObserverView()
    var terminateCount = 0
    var keyWindowCount = 0
    observerView.onApplicationWillTerminate = { terminateCount += 1 }
    observerView.onBecomeKeyWindow = { keyWindowCount += 1 }
    window.contentView = observerView

    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
    #expect(keyWindowCount == 1)
    #expect(terminateCount == 1)

    observerView.teardown()
    #expect(observerView.onApplicationWillTerminate == nil)
    #expect(observerView.onBecomeKeyWindow == nil)
    #expect(observerView.onWindowAttached == nil)
    #expect(observerView.onFullScreenChange == nil)

    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
    #expect(keyWindowCount == 1)
    #expect(terminateCount == 1)
  }
  #endif
}
