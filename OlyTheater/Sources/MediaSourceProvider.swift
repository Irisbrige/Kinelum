import Foundation

/// 所有播放源协议（V1.0 为 Emby，V1.5+ 可扩展 Jellyfin / Plex / WebDAV / SMB）的统一抽象
nonisolated protocol MediaSourceProvider: Sendable {
  var kind: MediaSourceKind { get }

  func testConnection(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceConnectionInfo

  func resolveMovieStreams(
    context: MediaLookupContext,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream]

  func resolveEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    episode: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream]

  func buildPlaybackTicket(
    for stream: ResolvedStream,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> PlaybackTicket

  func reportPlaybackProgress(
    _ report: PlaybackProgressReport,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async

  func fetchContinueWatching(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [RemoteProgressItem]
}

extension MediaSourceProvider {
  nonisolated func reportPlaybackProgress(
    _ report: PlaybackProgressReport,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async {}

  nonisolated func fetchContinueWatching(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [RemoteProgressItem] {
    []
  }
}
