import Foundation
import Observation
import SwiftData

@Observable
@MainActor
final class AppContainer {
  let modelContainer: ModelContainer
  let vault: CredentialVault
  let store: TheaterStore
  let sourceRegistry: MediaSourceRegistry
  let sourceAggregator: SourceAggregator
  let embyProvider: EmbySourceProvider
  let sleepAssertionManager: SleepAssertionManager
  let nowPlayingBridge: NowPlayingBridge
  let relayConfiguration: RelayConfiguration
  let relayClient: RelayCatalogClient
  let catalogProvider: any CatalogProvider
  let imageLoader: PosterImageLoader
  let sourceImageLoader: SourceImageLoader

  /// 观看进度、继续观看与片单数据版本号（供 macOS 多窗口与跨页实时刷新监听）
  var watchDataRevision: Int = 0
  /// 菜单命令触发计数器（添加播放源 / 手动刷新目录与多源）
  var addSourceTrigger: Int = 0
  var catalogRefreshRevision: Int = 0
  /// O(1) 内存可播索引集合（来自已启用且开启 enablePlayableIndex 的播放源）
  var playableCanonicalKeys: Set<String> = []
  var playableIndexCounts: [UUID: Int] = [:]
  var indexingSourceIDs: Set<UUID> = []
  /// Relay 服务暂时不可达、当前正展示本地过期磁盘缓存时为 true
  var isCatalogOffline: Bool = false

  /// macOS 独立播放窗口启动请求注册表（不参与 SwiftUI 响应式追踪，避免关闭或新开窗口时触发已有窗口重算）
  @ObservationIgnored private var playbackLaunchRequests: [UUID: PlaybackLaunchRequest] = [:]

  func notifyWatchDataChanged() {
    watchDataRevision &+= 1
  }

  func triggerAddSource() {
    addSourceTrigger &+= 1
  }

  func triggerCatalogRefresh() {
    catalogRefreshRevision &+= 1
  }

  init(
    modelContainer: ModelContainer,
    vault: CredentialVault = CredentialVault(),
    embyProvider: EmbySourceProvider = EmbySourceProvider(),
    sourceRegistry: MediaSourceRegistry? = nil,
    relayConfiguration: RelayConfiguration = .fromBundle(),
    catalogProvider: (any CatalogProvider)? = nil
  ) {
    self.modelContainer = modelContainer
    self.vault = vault
    self.store = TheaterStore(modelContext: modelContainer.mainContext, vault: vault)
    self.embyProvider = embyProvider
    let resolvedRegistry = sourceRegistry ?? MediaSourceRegistry(providers: [embyProvider])
    self.sourceRegistry = resolvedRegistry
    self.sourceAggregator = SourceAggregator(registry: resolvedRegistry)
    self.sleepAssertionManager = SleepAssertionManager()
    self.nowPlayingBridge = NowPlayingBridge()
    self.relayConfiguration = relayConfiguration
    let client = RelayCatalogClient(configuration: relayConfiguration)
    self.relayClient = client
    self.catalogProvider = catalogProvider ?? RelayCatalogProvider(client: client)
    self.imageLoader = PosterImageLoader(client: client)
    self.sourceImageLoader = SourceImageLoader()
    reloadPlayableIndexCache()
    Task { [weak self] in
      await client.setOfflineStateHandler { [weak self] offline in
        Task { @MainActor [weak self] in
          self?.isCatalogOffline = offline
        }
      }
    }
  }

  func totalDiskCacheBytes() async -> Int64 {
    async let imgBytes = imageLoader.diskCacheSizeBytes()
    async let jsonBytes = relayClient.diskCacheSizeBytes()
    return await (imgBytes + jsonBytes)
  }

  func clearAllDiskCaches() async {
    await imageLoader.clearDiskCache()
    await relayClient.clearDiskCache()
  }

  /// 为首页 Hero 或任意标准影视 ID 快速解析最优播放源（电影直接解析，剧集自动定位首集/续播集）
  func resolveQuickPlayRequest(for canonicalID: CanonicalMediaID) async throws -> PlaybackLaunchRequest? {
    let pairs = await loadEnabledSourceCredentials()
    guard !pairs.isEmpty else { return nil }

    let detail = try await catalogProvider.fetchDetail(for: canonicalID)
    let entry = try? store.watchlistEntry(for: canonicalID)
    let preferredSourceID = entry?.preferredSourceID

    if canonicalID.kind == .movie {
      let seq = await sourceAggregator.resolveStreams(
        context: detail.lookupContext,
        sources: pairs,
        preferredSourceID: preferredSourceID
      )
      var latest: [ResolvedStream] = []
      for await snap in seq {
        latest = snap.streams
        if snap.isFinished { break }
      }
      guard let best = latest.first else { return nil }
      return PlaybackLaunchRequest(
        media: detail,
        seasonNumber: nil,
        episodeNumber: nil,
        episodeTitle: nil,
        initialStream: best,
        availableStreams: latest
      )
    }

    let progressList = (try? store.allProgress(for: canonicalID)) ?? []
    let latestSeason = progressList.first?.seasonNumber
      ?? detail.seasons.first(where: { $0.seasonNumber > 0 })?.seasonNumber
      ?? detail.seasons.first?.seasonNumber
    guard let seasonNum = latestSeason,
          let seasonDetail = try? await catalogProvider.fetchSeasonDetail(tvID: canonicalID.tmdbID, seasonNumber: seasonNum)
    else { return nil }

    let progressByKey = Dictionary(uniqueKeysWithValues: progressList.map { ($0.progressKey, $0) })
    let targetEp = seasonDetail.episodes.first(where: { ep in
      let k = canonicalID.progressKey(season: ep.seasonNumber, episode: ep.episodeNumber)
      if let p = progressByKey[k] { return !p.isWatched && p.positionSeconds > 5 }
      return false
    }) ?? seasonDetail.episodes.first(where: { ep in
      let k = canonicalID.progressKey(season: ep.seasonNumber, episode: ep.episodeNumber)
      return progressByKey[k]?.isWatched != true
    }) ?? seasonDetail.episodes.first

    guard let targetEp else { return nil }
    let seq = await sourceAggregator.resolveStreams(
      context: detail.lookupContext,
      season: targetEp.seasonNumber,
      episode: targetEp.episodeNumber,
      sources: pairs,
      preferredSourceID: preferredSourceID
    )
    var latest: [ResolvedStream] = []
    for await snap in seq {
      latest = snap.streams
      if snap.isFinished { break }
    }
    guard let best = latest.first else { return nil }
    return PlaybackLaunchRequest(
      media: detail,
      seasonNumber: targetEp.seasonNumber,
      episodeNumber: targetEp.episodeNumber,
      episodeTitle: targetEp.name,
      seasonEpisodes: seasonDetail.episodes,
      initialStream: best,
      availableStreams: latest
    )
  }

  func isMediaPlayable(_ id: CanonicalMediaID) -> Bool {
    playableCanonicalKeys.contains(id.storageKey)
  }

  func reloadPlayableIndexCache() {
    guard let enabled = try? store.fetchEnabledSources() else {
      playableCanonicalKeys = []
      playableIndexCounts = [:]
      return
    }
    let indexedSourceIDs = Set(enabled.filter(\.enablePlayableIndex).map(\.id))
    if let summary = try? store.fetchPlayableIndexSummary(for: indexedSourceIDs) {
      playableCanonicalKeys = summary.keys
      playableIndexCounts = summary.countsBySource
    } else {
      playableCanonicalKeys = []
      playableIndexCounts = [:]
    }
  }

  func invalidateSourceCaches(for sourceID: UUID? = nil) async {
    await sourceAggregator.invalidateCache(for: sourceID)
    reloadPlayableIndexCache()
  }

  @discardableResult
  func syncPlayableIndex(for sourceID: UUID) async throws -> Int {
    guard !indexingSourceIDs.contains(sourceID) else {
      return playableIndexCounts[sourceID] ?? 0
    }
    indexingSourceIDs.insert(sourceID)
    defer { indexingSourceIDs.remove(sourceID) }

    guard let config = try store.fetchSources().first(where: { $0.id == sourceID }),
          let secret = try await store.loadSecret(for: sourceID),
          let provider = sourceRegistry.provider(for: config.kind)
    else {
      throw EmbyAPIError.unauthorized
    }

    let keys = try await provider.fetchPlayableCanonicalKeys(config: config, secret: secret)
    try store.replacePlayableIndex(for: sourceID, canonicalKeys: keys)
    try? store.updateSourceLastConnected(id: sourceID, date: .now)
    reloadPlayableIndexCache()
    return keys.count
  }

  func registerPlaybackRequest(_ request: PlaybackLaunchRequest) -> UUID {
    playbackLaunchRequests[request.id] = request
    return request.id
  }

  func playbackRequest(for id: UUID) -> PlaybackLaunchRequest? {
    playbackLaunchRequests[id]
  }

  func releasePlaybackRequest(id: UUID) {
    playbackLaunchRequests.removeValue(forKey: id)
  }

  /// 加载所有已启用的播放源及其解密凭据，供 SourceAggregator 并发解析使用
  func loadEnabledSourceCredentials() async -> [(config: MediaSourceConfig, secret: MediaSourceSecret)] {
    guard let configs = try? store.fetchEnabledSources() else { return [] }
    var pairs: [(MediaSourceConfig, MediaSourceSecret)] = []
    for config in configs {
      if let secret = try? await store.loadSecret(for: config.id) {
        pairs.append((config, secret))
      }
    }
    return pairs
  }

  /// 并发拉取所有启用 Emby 源的 Continue Watching，与本地跨源进度、剧集 Up Next 及目录封面合并
  func loadMergedContinueWatching(limit: Int = 20) async -> [WatchProgress] {
    let localRecords = (try? store.recentProgressRecords(limit: 120)) ?? []
    let dismissedKeys = (try? store.dismissedProgressKeys()) ?? []
    let pairs = await loadEnabledSourceCredentials()

    let remoteItems: [RemoteProgressItem]
    if pairs.isEmpty {
      remoteItems = []
    } else {
      let registry = self.sourceRegistry
      remoteItems = await withTaskGroup(of: [RemoteProgressItem].self) { group in
        for (config, secret) in pairs where config.syncWatchProgress {
          group.addTask {
            guard let provider = registry.provider(for: config.kind) else { return [] }
            return (try? await provider.fetchContinueWatching(config: config, secret: secret)) ?? []
          }
        }
        var all: [RemoteProgressItem] = []
        for await batch in group {
          all.append(contentsOf: batch)
        }
        return all
      }
    }

    return await ContinueWatchingCoordinator.buildItems(
      localRecords: localRecords,
      remoteItems: remoteItems,
      dismissedKeys: dismissedKeys,
      catalogProvider: catalogProvider,
      limit: limit
    )
  }

  /// 为「继续观看」快捷操作解析最优源并构造播放请求
  func resolveQuickPlayRequest(for item: WatchProgress) async throws -> PlaybackLaunchRequest? {
    let detail = try await catalogProvider.fetchDetail(for: item.canonicalID)
    let pairs = await loadEnabledSourceCredentials()
    guard !pairs.isEmpty else { return nil }

    let entry = try? store.watchlistEntry(for: item.canonicalID)
    let preferredSourceID = entry?.preferredSourceID ?? item.lastSourceID

    var seasonEpisodes: [EpisodeDetail] = []
    var episodeTitle = item.episodeTitleSnapshot
    if item.canonicalID.kind == .tv, let season = item.seasonNumber {
      if let seasonDetail = try? await catalogProvider.fetchSeasonDetail(
        tvID: item.canonicalID.tmdbID,
        seasonNumber: season
      ) {
        seasonEpisodes = seasonDetail.episodes
        if let epNum = item.episodeNumber,
           let matched = seasonEpisodes.first(where: { $0.episodeNumber == epNum })
        {
          episodeTitle = matched.name
        }
      }
    }

    let seq = await sourceAggregator.resolveStreams(
      context: detail.lookupContext,
      season: item.seasonNumber,
      episode: item.episodeNumber,
      sources: pairs,
      preferredSourceID: preferredSourceID
    )
    var latestStreams: [ResolvedStream] = []
    for await snapshot in seq {
      latestStreams = snapshot.streams
      if snapshot.isFinished { break }
    }
    guard let best = latestStreams.first else { return nil }

    return PlaybackLaunchRequest(
      media: detail,
      seasonNumber: item.seasonNumber,
      episodeNumber: item.episodeNumber,
      episodeTitle: episodeTitle,
      seasonEpisodes: seasonEpisodes,
      initialStream: best,
      availableStreams: latestStreams
    )
  }

  func markContinueWatchingItemWatched(_ item: WatchProgress) {
    _ = try? store.markWatched(
      canonicalID: item.canonicalID,
      season: item.seasonNumber,
      episode: item.episodeNumber,
      sourceID: item.lastSourceID,
      titleSnapshot: item.titleSnapshot,
      episodeTitleSnapshot: item.episodeTitleSnapshot,
      backdropPathSnapshot: item.backdropPathSnapshot,
      posterPathSnapshot: item.posterPathSnapshot
    )
    notifyWatchDataChanged()
  }

  func removeFromContinueWatching(_ item: WatchProgress) {
    try? store.dismissFromContinueWatching(
      canonicalID: item.canonicalID,
      season: item.seasonNumber,
      episode: item.episodeNumber
    )
    notifyWatchDataChanged()
  }
}
