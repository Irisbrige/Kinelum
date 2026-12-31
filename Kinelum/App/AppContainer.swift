import Foundation
import Kingfisher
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
  let drivembyProvider: DrivembySourceProvider
  let sleepAssertionManager: SleepAssertionManager
  let nowPlayingBridge: NowPlayingBridge
  let relayConfiguration: RelayConfiguration
  let relayClient: RelayCatalogClient
  let danmakuDiskCache: DanmakuDiskCache
  let danmakuProvider: any DanmakuProvider
  let danmakuCoordinator: DanmakuCoordinator
  let catalogProvider: any CatalogProvider
  let imageLoader: PosterImageLoader
  let relayImageCache: ImageCache
  let sourceImageCache: ImageCache
  let homeSnapshotStore: HomeSnapshotStore

  /// 观看进度、继续观看与片单数据版本号（供 macOS 多窗口与跨页实时刷新监听）
  var watchDataRevision: Int = 0
  /// 菜单命令触发计数器（添加播放源 / 手动刷新目录与多源）
  var addSourceTrigger: Int = 0
  var catalogRefreshRevision: Int = 0
  /// macOS 活跃播放会话标识与菜单刷新版本号（供 Commands 动态读取，避免 FocusedValue 强持有已关闭会话）
  var activePlaybackRequestID: UUID?
  var playbackCommandsRevision: Int = 0
  /// O(1) 内存可播索引集合（来自已启用且开启 enablePlayableIndex 的播放源）
  var playableCanonicalKeys: Set<String> = []
  var playableIndexCounts: [UUID: Int] = [:]
  var indexingSourceIDs: Set<UUID> = []
  /// Relay 服务暂时不可达、当前正展示本地过期磁盘缓存时为 true
  var isCatalogOffline: Bool = false

  /// macOS 独立播放窗口启动请求注册表（不参与 SwiftUI 响应式追踪，避免关闭或新开窗口时触发已有窗口重算）
  @ObservationIgnored private var playbackLaunchRequests: [UUID: PlaybackLaunchRequest] = [:]
  /// 活跃播放会话注册表（以 launchRequest.id 为键，避免父视图重算时重复构造播放引擎）
  @ObservationIgnored private var playbackSessions: [UUID: TheaterPlaybackSession] = [:]
  /// 跨页面共享的「继续观看」内存缓存（用于首页、片单与分类列表零延迟首屏展示，避免切页重复闪烁）
  private static let continueWatchingRefreshCooldown: TimeInterval = 60
  @ObservationIgnored private var cachedRemoteProgressBySource: [UUID: [RemoteProgressItem]] = [:]
  @ObservationIgnored private var cachedUpNextItems: [WatchProgress] = []
  @ObservationIgnored private var cachedContinueMetadata: [String: (title: String?, backdrop: String?, poster: String?)] = [:]
  @ObservationIgnored private var lastContinueWatchingSyncAt: Date?
  @ObservationIgnored private var hasCompletedRemoteContinueSync = false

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
    drivembyProvider: DrivembySourceProvider = DrivembySourceProvider(),
    sourceRegistry: MediaSourceRegistry? = nil,
    relayConfiguration: RelayConfiguration = .fromBundle(),
    catalogProvider: (any CatalogProvider)? = nil,
    homeSnapshotStore: HomeSnapshotStore? = nil
  ) {
    self.modelContainer = modelContainer
    self.vault = vault
    self.store = TheaterStore(modelContext: modelContainer.mainContext, vault: vault)
    self.embyProvider = embyProvider
    self.drivembyProvider = drivembyProvider
    let resolvedRegistry = sourceRegistry ?? MediaSourceRegistry(providers: [embyProvider, drivembyProvider])
    self.sourceRegistry = resolvedRegistry
    self.sourceAggregator = SourceAggregator(registry: resolvedRegistry)
    self.sleepAssertionManager = SleepAssertionManager()
    self.nowPlayingBridge = NowPlayingBridge()
    self.relayConfiguration = relayConfiguration
    let client = RelayCatalogClient(configuration: relayConfiguration)
    self.relayClient = client
    let dmCache = DanmakuDiskCache()
    self.danmakuDiskCache = dmCache
    let dmProvider = RelayDanmakuProvider(client: client, diskCache: dmCache)
    self.danmakuProvider = dmProvider
    self.danmakuCoordinator = DanmakuCoordinator(provider: dmProvider)
    self.catalogProvider = catalogProvider ?? RelayCatalogProvider(client: client)
    self.imageLoader = PosterImageLoader(client: client)
    let relayCache = ImageCache(name: "Kinelum.Relay")
    relayCache.memoryStorage.config.countLimit = 300
    relayCache.diskStorage.config.sizeLimit = 2 * 1024 * 1024 * 1024
    relayCache.diskStorage.config.expiration = .days(30)
    self.relayImageCache = relayCache

    let sourceCache = ImageCache(name: "Kinelum.Source")
    sourceCache.memoryStorage.config.countLimit = 200
    self.sourceImageCache = sourceCache

    self.homeSnapshotStore = homeSnapshotStore ?? HomeSnapshotStore()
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
    async let dmBytes = danmakuDiskCache.diskSizeBytes()
    let kfBytes = Int64((try? await relayImageCache.diskStorageSize) ?? 0)
    let homeBytes = homeSnapshotStore.diskCacheSizeBytes()
    return await (imgBytes + jsonBytes + dmBytes) + kfBytes + homeBytes
  }

  func clearAllDiskCaches() async {
    await imageLoader.clearDiskCache()
    await relayImageCache.clearCache()
    sourceImageCache.clearMemoryCache()
    await relayClient.clearDiskCache()
    await danmakuDiskCache.clear()
    homeSnapshotStore.clear()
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
    if let sourceID {
      cachedRemoteProgressBySource.removeValue(forKey: sourceID)
    } else {
      cachedRemoteProgressBySource.removeAll()
      cachedUpNextItems.removeAll()
      cachedContinueMetadata.removeAll()
      hasCompletedRemoteContinueSync = false
    }
    lastContinueWatchingSyncAt = nil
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
      throw MediaSourceLookupError.missingCredentials
    }

    let keys = try await provider.fetchPlayableCanonicalKeys(config: config, secret: secret)
    try store.replacePlayableIndex(for: sourceID, canonicalKeys: keys)
    try? store.updateSourceLastConnected(id: sourceID, date: .now)
    reloadPlayableIndexCache()
    return keys.count
  }

  var activePlaybackSession: TheaterPlaybackSession? {
    guard let id = activePlaybackRequestID else { return nil }
    return playbackSessions[id]
  }

  var activePlaybackSessionCount: Int {
    playbackSessions.count
  }

  func playbackSession(for request: PlaybackLaunchRequest) -> TheaterPlaybackSession {
    if let existing = playbackSessions[request.id] {
      return existing
    }
    let session = TheaterPlaybackSession(launchRequest: request, container: self)
    playbackSessions[request.id] = session
    #if os(macOS)
    activePlaybackRequestID = request.id
    playbackCommandsRevision &+= 1
    #endif
    return session
  }

  func setActivePlaybackRequest(id: UUID) {
    guard playbackSessions[id] != nil else { return }
    if activePlaybackRequestID != id {
      activePlaybackRequestID = id
      playbackCommandsRevision &+= 1
    }
  }

  func releasePlaybackSession(for requestID: UUID) {
    guard let session = playbackSessions.removeValue(forKey: requestID) else { return }
    session.close()
    if activePlaybackRequestID == requestID {
      activePlaybackRequestID = playbackSessions.keys.first
    }
    playbackCommandsRevision &+= 1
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
    releasePlaybackSession(for: id)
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

  /// 同步构建「继续观看」即时快照（本地进度 + 已缓存远端进度与下一集），供视图首屏零延迟渲染
  func cachedContinueWatching(limit: Int = 20) -> [WatchProgress] {
    let localRecords = (try? store.recentProgressRecords(limit: 120)) ?? []
    let dismissedKeys = (try? store.dismissedProgressKeys()) ?? []
    let enabledSyncSourceIDs = Set(
      ((try? store.fetchEnabledSources()) ?? [])
        .filter(\.syncWatchProgress)
        .map(\.id)
    )
    let cachedRemote = cachedRemoteProgressBySource
      .filter { enabledSyncSourceIDs.contains($0.key) }
      .values
      .flatMap { $0 }

    let activeMerged = ContinueWatchingMerger.merge(
      local: localRecords,
      remote: cachedRemote,
      dismissedKeys: dismissedKeys,
      limit: max(limit * 2, 20)
    )
    let activeSeriesKeys = Set(
      activeMerged
        .filter { $0.canonicalID.kind == .tv }
        .map(\.canonicalID.storageKey)
    )
    let watchedEpisodeKeys = Set(
      localRecords
        .filter { $0.canonicalID.kind == .tv && $0.isWatched }
        .map(\.progressKey)
    )
    let validUpNext = cachedUpNextItems.filter { item in
      !dismissedKeys.contains(item.progressKey)
        && !watchedEpisodeKeys.contains(item.progressKey)
        && !activeSeriesKeys.contains(item.canonicalID.storageKey)
    }

    var combined = activeMerged + validUpNext
    combined.sort { $0.lastPlayedAt > $1.lastPlayedAt }
    let trimmed = Array(combined.prefix(limit))
    return applyCachedMetadata(to: trimmed)
  }

  /// 并发拉取所有启用 Emby 源的 Continue Watching，与本地跨源进度、剧集 Up Next 及目录封面合并；
  /// - 冷却期内非强制刷新直接返回内存快照，避免切页/收藏时反复请求多个 Emby 源
  /// - 所有源并发拉取后统一合并并按真实 `lastPlayedAt` 排序，最多回调一次且仅在内容变化时触发，避免多次跳动刷新
  func loadMergedContinueWatching(
    limit: Int = 20,
    force: Bool = false,
    sourceTimeoutSeconds: TimeInterval = 4.0,
    onUpdate: (@MainActor ([WatchProgress]) -> Void)? = nil
  ) async -> [WatchProgress] {
    let initialSnapshot = cachedContinueWatching(limit: limit)
    if !force,
       hasCompletedRemoteContinueSync,
       let lastSync = lastContinueWatchingSyncAt,
       Date.now.timeIntervalSince(lastSync) < Self.continueWatchingRefreshCooldown
    {
      return initialSnapshot
    }

    let localRecords = (try? store.recentProgressRecords(limit: 120)) ?? []
    let dismissedKeys = (try? store.dismissedProgressKeys()) ?? []
    let pairs = await loadEnabledSourceCredentials()
    let syncPairs = pairs.filter { $0.config.syncWatchProgress }
    let enabledSyncSourceIDs = Set(syncPairs.map(\.config.id))
    let cacheLimit = max(limit, 20)

    // 清理已禁用、已删除或关闭同步的源缓存
    let previousSourceKeys = Set(cachedRemoteProgressBySource.keys)
    cachedRemoteProgressBySource = cachedRemoteProgressBySource.filter {
      enabledSyncSourceIDs.contains($0.key)
    }
    var didChangeRemote = previousSourceKeys != Set(cachedRemoteProgressBySource.keys)

    // 所有启用 Emby 源并发拉取（单源独立超时），全部收齐后统一合并一次
    let registry = self.sourceRegistry
    let timeoutNs = UInt64(max(sourceTimeoutSeconds, 0.2) * 1_000_000_000)

    let fetchedResults: [(UUID, [RemoteProgressItem]?)]
    if syncPairs.isEmpty {
      fetchedResults = []
    } else {
      fetchedResults = await withTaskGroup(of: (UUID, [RemoteProgressItem]?).self) { group in
        for (config, secret) in syncPairs {
          group.addTask {
            guard let provider = registry.provider(for: config.kind) else {
              return (config.id, nil)
            }
            let items = await Self.fetchRemoteContinueWatchingWithTimeout(
              provider: provider,
              config: config,
              secret: secret,
              timeoutNanoseconds: timeoutNs
            )
            return (config.id, items)
          }
        }
        var collected: [(UUID, [RemoteProgressItem]?)] = []
        for await entry in group {
          if Task.isCancelled {
            group.cancelAll()
            break
          }
          collected.append(entry)
        }
        return collected
      }
    }

    if Task.isCancelled {
      return initialSnapshot
    }

    for (sourceID, batch) in fetchedResults {
      guard let batch else { continue }
      if cachedRemoteProgressBySource[sourceID] != batch {
        cachedRemoteProgressBySource[sourceID] = batch
        didChangeRemote = true
      }
    }

    // 仅在首次同步、强制刷新或远端数据确实变化时重建 Up Next 并补齐封面
    if !hasCompletedRemoteContinueSync || force || didChangeRemote {
      let currentRemote = cachedRemoteProgressBySource.values.flatMap { $0 }
      let rebuilt = await ContinueWatchingCoordinator.buildItems(
        localRecords: localRecords,
        remoteItems: currentRemote,
        dismissedKeys: dismissedKeys,
        catalogProvider: catalogProvider,
        limit: cacheLimit
      )
      guard !Task.isCancelled else { return initialSnapshot }
      updateContinueWatchingCache(from: rebuilt)
      hasCompletedRemoteContinueSync = true
      lastContinueWatchingSyncAt = .now

      let final = Array(rebuilt.prefix(limit))
      if final != initialSnapshot {
        onUpdate?(final)
      }
      return final
    }

    lastContinueWatchingSyncAt = .now
    return initialSnapshot
  }

  private nonisolated static func fetchRemoteContinueWatchingWithTimeout(
    provider: any MediaSourceProvider,
    config: MediaSourceConfig,
    secret: MediaSourceSecret,
    timeoutNanoseconds: UInt64
  ) async -> [RemoteProgressItem]? {
    await withTaskGroup(of: [RemoteProgressItem]?.self) { group in
      group.addTask {
        do {
          return try await provider.fetchContinueWatching(config: config, secret: secret)
        } catch {
          return nil
        }
      }
      group.addTask {
        try? await Task.sleep(nanoseconds: timeoutNanoseconds)
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }

  private func updateContinueWatchingCache(from items: [WatchProgress]) {
    cachedUpNextItems = items.filter(\.isUpNextPlaceholder)
    for item in items {
      let key = item.canonicalID.storageKey
      let prev = cachedContinueMetadata[key]
      let title = (item.titleSnapshot?.isEmpty == false) ? item.titleSnapshot : prev?.title
      let backdrop = item.backdropPathSnapshot ?? prev?.backdrop
      let poster = item.posterPathSnapshot ?? prev?.poster
      if title != nil || backdrop != nil || poster != nil {
        cachedContinueMetadata[key] = (title: title, backdrop: backdrop, poster: poster)
      }
    }
  }

  private func applyCachedMetadata(to items: [WatchProgress]) -> [WatchProgress] {
    items.map { item in
      guard let meta = cachedContinueMetadata[item.canonicalID.storageKey] else { return item }
      let needsTitle = item.titleSnapshot?.isEmpty ?? true
      let needsBackdrop = item.backdropPathSnapshot == nil
      let needsPoster = item.posterPathSnapshot == nil
      guard (needsTitle && meta.title != nil)
        || (needsBackdrop && meta.backdrop != nil)
        || (needsPoster && meta.poster != nil)
      else { return item }
      return WatchProgress(
        progressKey: item.progressKey,
        canonicalID: item.canonicalID,
        seasonNumber: item.seasonNumber,
        episodeNumber: item.episodeNumber,
        positionSeconds: item.positionSeconds,
        durationSeconds: item.durationSeconds,
        isWatched: item.isWatched,
        isDismissedFromContinueWatching: item.isDismissedFromContinueWatching,
        isUpNextPlaceholder: item.isUpNextPlaceholder,
        lastSourceID: item.lastSourceID,
        titleSnapshot: needsTitle ? meta.title : item.titleSnapshot,
        episodeTitleSnapshot: item.episodeTitleSnapshot,
        backdropPathSnapshot: item.backdropPathSnapshot ?? meta.backdrop,
        posterPathSnapshot: item.posterPathSnapshot ?? meta.poster,
        lastPlayedAt: item.lastPlayedAt,
        updatedAt: item.updatedAt
      )
    }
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
