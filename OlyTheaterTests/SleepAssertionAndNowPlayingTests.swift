import CoreGraphics
import Foundation
import MediaPlayer
import OlyPlaybackCore
import OlyPlaybackModel
@testable import OlyTheater
import SwiftData
import Testing

@Suite(.serialized)
@MainActor
struct SleepAssertionAndNowPlayingTests {
  @Test func sleepAssertionReferenceCountsAcrossMultipleSessions() {
    var observedStates: [Bool] = []
    let manager = SleepAssertionManager { prevented in
      observedStates.append(prevented)
    }

    let sessionA = UUID()
    let sessionB = UUID()

    manager.setSession(sessionA, isPlaying: true)
    #expect(manager.isAssertionActive)
    #expect(observedStates.last == true)

    manager.setSession(sessionB, isPlaying: true)
    #expect(manager.isAssertionActive)

    // 暂停一个会话时，另一个仍在播放则保持防休眠
    manager.setSession(sessionA, isPlaying: false)
    #expect(manager.isAssertionActive)
    #expect(observedStates.last == true)

    // 移除最后一个会话后恢复休眠
    manager.removeSession(sessionB)
    #expect(!manager.isAssertionActive)
    #expect(observedStates.last == false)
  }

  @Test func nowPlayingBridgePublishesSnapshotAndOnlyClearsMatchingSession() throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterNowPlayingTests-\(UUID().uuidString)"
    )
    let container = AppContainer(
      modelContainer: modelContainer,
      vault: CredentialVault(keyProvider: InMemoryMasterKeyStore())
    )

    let showID = CanonicalMediaID(kind: .tv, tmdbID: 1399)
    let detail = MediaDetail(
      canonicalID: showID,
      imdbID: nil,
      title: "Demo Show",
      originalTitle: nil,
      tagline: nil,
      overview: nil,
      posterPath: nil,
      backdropPath: nil,
      logoPath: nil,
      releaseDate: "2024-01-01",
      runtimeMinutes: 50,
      voteAverage: 8.5,
      status: nil,
      genres: [],
      cast: [],
      seasons: [],
      recommendations: []
    )
    let ep1 = EpisodeDetail(seasonNumber: 1, episodeNumber: 1, name: "Ep 1", overview: nil, stillPath: nil, airDate: nil, runtimeMinutes: 50, voteAverage: nil)
    let ep2 = EpisodeDetail(seasonNumber: 1, episodeNumber: 2, name: "Ep 2", overview: nil, stillPath: nil, airDate: nil, runtimeMinutes: 50, voteAverage: nil)
    let ep3 = EpisodeDetail(seasonNumber: 1, episodeNumber: 3, name: "Ep 3", overview: nil, stillPath: nil, airDate: nil, runtimeMinutes: 50, voteAverage: nil)
    let stream = ResolvedStream(
      id: "s1",
      sourceID: UUID(),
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

    let req = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: 1,
      episodeNumber: 2,
      episodeTitle: "Ep 2",
      seasonEpisodes: [ep1, ep2, ep3],
      initialStream: stream,
      availableStreams: [stream]
    )
    let session = TheaterPlaybackSession(launchRequest: req, container: container)
    session.currentTime = 120
    session.duration = 3000
    session.state = .playing

    let bridge = NowPlayingBridge(configureRemoteCommands: false)
    bridge.update(for: session, force: true)

    #expect(bridge.lastSnapshot?.title == "Demo Show — S1·E2 · Ep 2")
    #expect(bridge.lastSnapshot?.subtitle == "Demo Show")
    #expect(bridge.lastSnapshot?.isPlaying == true)
    #expect(bridge.lastSnapshot?.hasPreviousTrack == true)
    #expect(bridge.lastSnapshot?.hasNextTrack == true)

    // 用其他 sessionID 清空不应影响当前活跃会话
    bridge.clear(for: UUID())
    #expect(bridge.lastSnapshot != nil)

    // 用匹配 sessionID 清空应重置快照
    bridge.clear(for: session.id)
    #expect(bridge.lastSnapshot == nil)

    session.close()
  }

  @Test func nowPlayingArtworkRequestHandlerCanRunOffMainActor() async throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = try #require(
      CGContext(
        data: nil,
        width: 8,
        height: 8,
        bitsPerComponent: 8,
        bytesPerRow: 32,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    )
    let cgImage = try #require(context.makeImage())
    nonisolated(unsafe) let artwork = NowPlayingBridge.makeArtwork(from: cgImage)
    let ok = await Task.detached {
      artwork.image(at: CGSize(width: 8, height: 8)) != nil
    }.value
    #expect(ok)
  }
}
