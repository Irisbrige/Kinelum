import Foundation

/// 所有播放源协议（V1.0 为 Emby，V1.5+ 可扩展 Jellyfin / Plex / WebDAV / SMB）的统一抽象
nonisolated protocol MediaSourceProvider: Sendable {
  var kind: MediaSourceKind { get }

  func testConnection(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceConnectionInfo

  func fetchLibraries(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceLibrary]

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

  /// 整季批量解析所有分集流（key = 集号）；返回 nil 表示该协议未实现批量解析，由聚合层回退单集查询
  func resolveSeasonEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [Int: [ResolvedStream]]?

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

  /// 直览播放源原始媒体库与目录结构（parentID 为 nil 时返回顶层媒体库）
  func browseItems(
    parentID: String?,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceBrowseItem]

  /// 分页直览播放源原始媒体库与目录结构（parentID 为 nil 时返回顶层媒体库）
  func browseItemsPage(
    parentID: String?,
    parentKind: SourceBrowseItemKind?,
    startIndex: Int,
    limit: Int,
    filter: SourceBrowseFilter,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceBrowsePage

  /// 获取直览目录内可用的题材/类型列表（供筛选菜单使用）
  func fetchBrowseGenres(
    parentID: String?,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [String]

  /// 在单个播放源中直接检索（覆盖未刮削或小众片源）
  func searchDirectItems(
    query: String,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceBrowseItem]

  /// 分页扫描该源内带 TMDB ID 的电影/剧集标识，用于可选轻量本地可播索引
  func fetchPlayableCanonicalKeys(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> Set<String>
}

extension MediaSourceProvider {
  nonisolated func fetchLibraries(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceLibrary] {
    []
  }

  nonisolated func resolveSeasonEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [Int: [ResolvedStream]]? {
    nil
  }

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

  nonisolated func browseItems(
    parentID: String?,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceBrowseItem] {
    []
  }

  nonisolated func browseItemsPage(
    parentID: String?,
    parentKind: SourceBrowseItemKind?,
    startIndex: Int,
    limit: Int,
    filter: SourceBrowseFilter,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceBrowsePage {
    guard startIndex == 0 else {
      return SourceBrowsePage(items: [], startIndex: startIndex, totalCount: nil, hasMore: false)
    }
    let items = try await browseItems(parentID: parentID, config: config, secret: secret)
    return SourceBrowsePage(items: items, startIndex: 0, totalCount: items.count, hasMore: false)
  }

  nonisolated func browseItemsPage(
    parentID: String?,
    startIndex: Int,
    limit: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceBrowsePage {
    try await browseItemsPage(
      parentID: parentID,
      parentKind: nil,
      startIndex: startIndex,
      limit: limit,
      filter: .default,
      config: config,
      secret: secret
    )
  }

  nonisolated func fetchBrowseGenres(
    parentID: String?,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [String] {
    []
  }

  nonisolated func searchDirectItems(
    query: String,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceBrowseItem] {
    []
  }

  nonisolated func fetchPlayableCanonicalKeys(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> Set<String> {
    []
  }
}
