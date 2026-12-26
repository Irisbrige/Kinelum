#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import CoreGraphics
import Foundation
import MediaPlayer
import OlyPlaybackModel

/// 跨平台 Now Playing 与系统媒体键桥接（支持 macOS 控制中心/耳机键与 iOS 锁屏/控制中心播控）
@MainActor
final class NowPlayingBridge {
  struct PublishedSnapshot: Equatable {
    let title: String
    let subtitle: String?
    let elapsedTime: TimeInterval
    let duration: TimeInterval
    let playbackRate: Double
    let isPlaying: Bool
    let hasPreviousTrack: Bool
    let hasNextTrack: Bool
  }

  private(set) weak var activeSession: TheaterPlaybackSession?
  private(set) var lastSnapshot: PublishedSnapshot?

  private var isConfigured = false
  private var cachedArtworkKey: String?
  private var cachedArtwork: MPMediaItemArtwork?
  private var artworkTask: Task<Void, Never>?
  private var lastInfoPublishDate: Date = .distantPast

  init(configureRemoteCommands: Bool = true) {
    if configureRemoteCommands {
      configureCommands()
    }
  }

  func update(for session: TheaterPlaybackSession?, force: Bool = false) {
    guard let session else {
      clear()
      return
    }

    let now = Date.now
    let isSessionSwitch = activeSession?.id != session.id
    if !force, !isSessionSwitch, now.timeIntervalSince(lastInfoPublishDate) < 0.8 {
      return
    }
    lastInfoPublishDate = now
    activeSession = session

    let title = session.displayTitle
    let albumTitle = session.currentSeasonNumber != nil ? session.launchRequest.media.title : nil
    let isPlaying = session.state.isActivePlayback
    let rate = isPlaying ? Double(session.playbackRate) : 0.0
    let hasPrev = session.previousEpisode != nil
    let hasNext = session.nextEpisode != nil

    let snapshot = PublishedSnapshot(
      title: title,
      subtitle: albumTitle,
      elapsedTime: session.currentTime,
      duration: session.duration,
      playbackRate: rate,
      isPlaying: isPlaying,
      hasPreviousTrack: hasPrev,
      hasNextTrack: hasNext
    )
    lastSnapshot = snapshot

    let commandCenter = MPRemoteCommandCenter.shared()
    commandCenter.nextTrackCommand.isEnabled = hasNext
    commandCenter.previousTrackCommand.isEnabled = hasPrev

    let skipSeconds = UserDefaults.standard.object(forKey: TheaterSettingsKey.skipIntervalSeconds) as? Double
      ?? TheaterSettingsDefaults.skipIntervalSeconds
    let skipValue = NSNumber(value: skipSeconds)
    commandCenter.skipForwardCommand.preferredIntervals = [skipValue]
    commandCenter.skipBackwardCommand.preferredIntervals = [skipValue]

    let center = MPNowPlayingInfoCenter.default()
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: title,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: session.currentTime,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(session.playbackRate),
      MPNowPlayingInfoPropertyPlaybackRate: rate,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    if let albumTitle {
      info[MPMediaItemPropertyAlbumTitle] = albumTitle
    }
    if session.duration > 0 {
      info[MPMediaItemPropertyPlaybackDuration] = session.duration
    }

    let artworkPath = session.launchRequest.media.posterPath ?? session.launchRequest.media.backdropPath
    if let artworkPath, cachedArtworkKey == artworkPath, let cachedArtwork {
      info[MPMediaItemPropertyArtwork] = cachedArtwork
    } else if let artworkPath, cachedArtworkKey != artworkPath {
      loadArtworkIfNeeded(path: artworkPath, for: session)
    }

    center.nowPlayingInfo = info

    switch session.state {
    case .playing:
      center.playbackState = .playing
    case .paused, .ready, .loading:
      center.playbackState = .paused
    case .idle, .ended, .failed:
      center.playbackState = .stopped
    }
  }

  func clear(for sessionID: UUID? = nil) {
    if let sessionID, let current = activeSession, current.id != sessionID {
      return
    }
    artworkTask?.cancel()
    artworkTask = nil
    activeSession = nil
    lastSnapshot = nil
    lastInfoPublishDate = .distantPast
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    center.playbackState = .stopped

    let commandCenter = MPRemoteCommandCenter.shared()
    commandCenter.nextTrackCommand.isEnabled = false
    commandCenter.previousTrackCommand.isEnabled = false
  }

  private func loadArtworkIfNeeded(path: String, for session: TheaterPlaybackSession) {
    artworkTask?.cancel()
    cachedArtworkKey = path
    cachedArtwork = nil

    let imageLoader = session.imageLoader
    let sessionID = session.id
    artworkTask = Task { @MainActor [weak self] in
      guard let cgImage = await imageLoader.loadCGImage(path: path, size: .w500) else { return }
      guard !Task.isCancelled, let self, self.cachedArtworkKey == path else { return }
      let artwork = Self.makeArtwork(from: cgImage)
      self.cachedArtwork = artwork
      if let active = self.activeSession, active.id == sessionID {
        self.update(for: active, force: true)
      }
    }
  }

  /// MediaPlayer 会在后台队列调用 artwork 的 requestHandler，必须标记为 nonisolated，避免继承 MainActor 隔离导致断言崩溃。
  nonisolated static func makeArtwork(from cgImage: CGImage) -> MPMediaItemArtwork {
    let size = CGSize(width: cgImage.width, height: cgImage.height)
    #if canImport(AppKit)
    let image = NSImage(cgImage: cgImage, size: size)
    return MPMediaItemArtwork(boundsSize: size) { _ in image }
    #elseif canImport(UIKit)
    let image = UIImage(cgImage: cgImage)
    return MPMediaItemArtwork(boundsSize: size) { _ in image }
    #endif
  }

  private func configureCommands() {
    guard !isConfigured else { return }
    isConfigured = true
    let commandCenter = MPRemoteCommandCenter.shared()

    commandCenter.playCommand.isEnabled = true
    commandCenter.playCommand.addTarget { @Sendable [weak self] _ in
      Task { @MainActor [weak self] in
        self?.activeSession?.play()
      }
      return .success
    }

    commandCenter.pauseCommand.isEnabled = true
    commandCenter.pauseCommand.addTarget { @Sendable [weak self] _ in
      Task { @MainActor [weak self] in
        self?.activeSession?.pause()
      }
      return .success
    }

    commandCenter.togglePlayPauseCommand.isEnabled = true
    commandCenter.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
      Task { @MainActor [weak self] in
        self?.activeSession?.togglePlayPause()
      }
      return .success
    }

    commandCenter.changePlaybackPositionCommand.isEnabled = true
    commandCenter.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
      guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      let targetTime = positionEvent.positionTime
      Task { @MainActor [weak self] in
        await self?.activeSession?.seek(to: targetTime, precise: true)
      }
      return .success
    }

    commandCenter.skipForwardCommand.isEnabled = true
    commandCenter.skipForwardCommand.preferredIntervals = [NSNumber(value: TheaterSettingsDefaults.skipIntervalSeconds)]
    commandCenter.skipForwardCommand.addTarget { @Sendable [weak self] event in
      let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? TheaterSettingsDefaults.skipIntervalSeconds
      Task { @MainActor [weak self] in
        await self?.activeSession?.skip(by: interval)
      }
      return .success
    }

    commandCenter.skipBackwardCommand.isEnabled = true
    commandCenter.skipBackwardCommand.preferredIntervals = [NSNumber(value: TheaterSettingsDefaults.skipIntervalSeconds)]
    commandCenter.skipBackwardCommand.addTarget { @Sendable [weak self] event in
      let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? TheaterSettingsDefaults.skipIntervalSeconds
      Task { @MainActor [weak self] in
        await self?.activeSession?.skip(by: -interval)
      }
      return .success
    }

    commandCenter.nextTrackCommand.isEnabled = false
    commandCenter.nextTrackCommand.addTarget { @Sendable [weak self] _ in
      Task { @MainActor [weak self] in
        await self?.activeSession?.playNextEpisode()
      }
      return .success
    }

    commandCenter.previousTrackCommand.isEnabled = false
    commandCenter.previousTrackCommand.addTarget { @Sendable [weak self] _ in
      Task { @MainActor [weak self] in
        await self?.activeSession?.playPreviousEpisode()
      }
      return .success
    }
  }
}
