import Foundation

/// 多播放源并发聚合引擎：
/// - 同时向所有已启用播放源发起查询，单源超时（默认 5s）独立隔离，绝不阻塞其他在线源
/// - 通过 AsyncStream 增量流式推送解析结果，最快返回的服务器毫秒级点亮播放按钮
/// - 维护 10 分钟 TTL 剧集整季缓存，切集/选集/播放内切源实现 0ms 热命中
/// - 支持并发直搜所有已启用播放源与 401 认证过期状态透传
actor SourceAggregator {
  private struct SeasonCacheKey: Hashable {
    let sourceID: UUID
    let tvID: Int
    let season: Int
  }

  private struct CachedSeasonEntry {
    let streamsByEpisode: [Int: [ResolvedStream]]
    let expiresAt: Date
  }

  private let registry: MediaSourceRegistry
  private let perSourceTimeoutSeconds: TimeInterval
  private let seasonCacheTTLSeconds: TimeInterval
  private var seasonCache: [SeasonCacheKey: CachedSeasonEntry] = [:]

  init(
    registry: MediaSourceRegistry,
    perSourceTimeoutSeconds: TimeInterval = 5.0,
    seasonCacheTTLSeconds: TimeInterval = 600.0
  ) {
    self.registry = registry
    self.perSourceTimeoutSeconds = perSourceTimeoutSeconds
    self.seasonCacheTTLSeconds = seasonCacheTTLSeconds
  }

  /// 失效剧集季缓存（编辑/删除/停用某源或用户手动刷新时调用）
  func invalidateCache(for sourceID: UUID? = nil) {
    if let sourceID {
      seasonCache = seasonCache.filter { $0.key.sourceID != sourceID }
    } else {
      seasonCache.removeAll()
    }
  }

  /// 并发解析电影或剧集单集的全部可用播放源（增量返回快照；剧集优先命中 10 分钟季缓存）
  func resolveStreams(
    context: MediaLookupContext,
    season: Int? = nil,
    episode: Int? = nil,
    sources: [(config: MediaSourceConfig, secret: MediaSourceSecret)],
    preferredSourceID: UUID? = nil,
    forceRefresh: Bool = false
  ) -> AsyncStream<SourceResolutionSnapshot> {
    let enabledSources = sources.filter { $0.config.isEnabled }
    let registry = self.registry
    let timeoutSeconds = self.perSourceTimeoutSeconds

    return AsyncStream { continuation in
      let task = Task {
        guard !enabledSources.isEmpty else {
          continuation.yield(SourceResolutionSnapshot(streams: [], sourceStates: [:], isFinished: true))
          continuation.finish()
          return
        }

        let priorityMap = Dictionary(uniqueKeysWithValues: enabledSources.map { ($0.config.id, $0.config.priority) })
        var states: [UUID: SourceQueryState] = [:]
        var collectedStreams: [ResolvedStream] = []
        var pendingSources: [(config: MediaSourceConfig, secret: MediaSourceSecret)] = []

        if context.canonicalID.kind == .tv, let season, let episode {
          for entry in enabledSources {
            if !forceRefresh,
               let cached = await self.cachedSeasonStreams(
                 sourceID: entry.config.id,
                 tvID: context.canonicalID.tmdbID,
                 season: season
               )
            {
              let epStreams = cached[episode] ?? []
              if epStreams.isEmpty {
                states[entry.config.id] = .notFound
              } else {
                states[entry.config.id] = .found(epStreams.count)
                collectedStreams.append(contentsOf: epStreams)
              }
            } else {
              states[entry.config.id] = .loading
              pendingSources.append(entry)
            }
          }
        } else {
          for entry in enabledSources {
            states[entry.config.id] = .loading
          }
          pendingSources = enabledSources
        }

        let initialSorted = Self.sortStreams(
          collectedStreams,
          preferredSourceID: preferredSourceID,
          priorityMap: priorityMap
        )
        if pendingSources.isEmpty {
          continuation.yield(
            SourceResolutionSnapshot(streams: initialSorted, sourceStates: states, isFinished: true)
          )
          continuation.finish()
          return
        }

        continuation.yield(
          SourceResolutionSnapshot(streams: initialSorted, sourceStates: states, isFinished: false)
        )

        await withTaskGroup(of: (UUID, Result<[ResolvedStream], any Error>, [Int: [ResolvedStream]]?).self) { group in
          for entry in pendingSources {
            let config = entry.config
            let secret = entry.secret
            group.addTask {
              guard let provider = registry.provider(for: config.kind) else {
                return (config.id, .failure(SourceAggregatorError.unsupportedProtocol(config.kind.rawValue)), nil)
              }
              if context.canonicalID.kind == .tv, let season, let episode {
                let outcome = await Self.runWithTimeout(seconds: timeoutSeconds) { () async throws -> ([ResolvedStream], [Int: [ResolvedStream]]?) in
                  if let seasonMap = try await provider.resolveSeasonEpisodeStreams(
                    context: context,
                    season: season,
                    config: config,
                    secret: secret
                  ) {
                    return (seasonMap[episode] ?? [], seasonMap)
                  }
                  let single = try await provider.resolveEpisodeStreams(
                    context: context,
                    season: season,
                    episode: episode,
                    config: config,
                    secret: secret
                  )
                  return (single, nil)
                }
                switch outcome {
                case let .success((streams, seasonMap)):
                  return (config.id, .success(streams), seasonMap)
                case let .failure(error):
                  return (config.id, .failure(error), nil)
                }
              } else {
                let result = await Self.runWithTimeout(seconds: timeoutSeconds) {
                  try await provider.resolveMovieStreams(
                    context: context,
                    config: config,
                    secret: secret
                  )
                }
                return (config.id, result, nil)
              }
            }
          }

          for await (sourceID, result, seasonMap) in group {
            if let season, let seasonMap, context.canonicalID.kind == .tv {
              await self.storeSeasonStreams(
                seasonMap,
                sourceID: sourceID,
                tvID: context.canonicalID.tmdbID,
                season: season
              )
            }
            switch result {
            case let .success(streams):
              if streams.isEmpty {
                states[sourceID] = .notFound
              } else {
                states[sourceID] = .found(streams.count)
                collectedStreams.append(contentsOf: streams)
              }
            case let .failure(error):
              states[sourceID] = Self.failureState(for: error)
            }

            let sorted = Self.sortStreams(
              collectedStreams,
              preferredSourceID: preferredSourceID,
              priorityMap: priorityMap
            )
            continuation.yield(
              SourceResolutionSnapshot(streams: sorted, sourceStates: states, isFinished: false)
            )
          }
        }

        let finalSorted = Self.sortStreams(
          collectedStreams,
          preferredSourceID: preferredSourceID,
          priorityMap: priorityMap
        )
        continuation.yield(
          SourceResolutionSnapshot(streams: finalSorted, sourceStates: states, isFinished: true)
        )
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  /// 整季批量并发解析（带 10 分钟 TTL 季缓存）：用于剧集详情页一次性点亮全季分集可用源徽标
  func resolveSeasonStreams(
    context: MediaLookupContext,
    season: Int,
    sources: [(config: MediaSourceConfig, secret: MediaSourceSecret)],
    preferredSourceID: UUID? = nil,
    forceRefresh: Bool = false
  ) -> AsyncStream<SeasonSourceResolutionSnapshot> {
    let enabledSources = sources.filter { $0.config.isEnabled }
    let registry = self.registry
    let timeoutSeconds = self.perSourceTimeoutSeconds

    return AsyncStream { continuation in
      let task = Task {
        guard !enabledSources.isEmpty else {
          continuation.yield(SeasonSourceResolutionSnapshot(streamsByEpisode: [:], sourceStates: [:], isFinished: true))
          continuation.finish()
          return
        }

        let priorityMap = Dictionary(uniqueKeysWithValues: enabledSources.map { ($0.config.id, $0.config.priority) })
        var states: [UUID: SourceQueryState] = [:]
        var mergedByEpisode: [Int: [ResolvedStream]] = [:]
        var pendingSources: [(config: MediaSourceConfig, secret: MediaSourceSecret)] = []

        for entry in enabledSources {
          if !forceRefresh,
             let cached = await self.cachedSeasonStreams(
               sourceID: entry.config.id,
               tvID: context.canonicalID.tmdbID,
               season: season
             )
          {
            let matchedEpisodeCount = cached.values.filter { !$0.isEmpty }.count
            states[entry.config.id] = matchedEpisodeCount > 0 ? .found(matchedEpisodeCount) : .notFound
            for (epNum, streams) in cached {
              mergedByEpisode[epNum, default: []].append(contentsOf: streams)
            }
          } else {
            states[entry.config.id] = .loading
            pendingSources.append(entry)
          }
        }

        let initialSorted = Self.sortSeasonMap(
          mergedByEpisode,
          preferredSourceID: preferredSourceID,
          priorityMap: priorityMap
        )
        if pendingSources.isEmpty {
          continuation.yield(
            SeasonSourceResolutionSnapshot(streamsByEpisode: initialSorted, sourceStates: states, isFinished: true)
          )
          continuation.finish()
          return
        }

        continuation.yield(
          SeasonSourceResolutionSnapshot(streamsByEpisode: initialSorted, sourceStates: states, isFinished: false)
        )

        await withTaskGroup(of: (UUID, Result<[Int: [ResolvedStream]], any Error>).self) { group in
          for entry in pendingSources {
            let config = entry.config
            let secret = entry.secret
            group.addTask {
              guard let provider = registry.provider(for: config.kind) else {
                return (config.id, .failure(SourceAggregatorError.unsupportedProtocol(config.kind.rawValue)))
              }
              let result = await Self.runWithTimeout(seconds: timeoutSeconds) {
                try await provider.resolveSeasonEpisodeStreams(
                  context: context,
                  season: season,
                  config: config,
                  secret: secret
                ) ?? [:]
              }
              return (config.id, result)
            }
          }

          for await (sourceID, result) in group {
            switch result {
            case let .success(seasonMap):
              await self.storeSeasonStreams(
                seasonMap,
                sourceID: sourceID,
                tvID: context.canonicalID.tmdbID,
                season: season
              )
              let matchedEpisodeCount = seasonMap.values.filter { !$0.isEmpty }.count
              states[sourceID] = matchedEpisodeCount > 0 ? .found(matchedEpisodeCount) : .notFound
              for (epNum, streams) in seasonMap {
                mergedByEpisode[epNum, default: []].append(contentsOf: streams)
              }
            case let .failure(error):
              states[sourceID] = Self.failureState(for: error)
            }

            let sorted = Self.sortSeasonMap(
              mergedByEpisode,
              preferredSourceID: preferredSourceID,
              priorityMap: priorityMap
            )
            continuation.yield(
              SeasonSourceResolutionSnapshot(streamsByEpisode: sorted, sourceStates: states, isFinished: false)
            )
          }
        }

        let finalSorted = Self.sortSeasonMap(
          mergedByEpisode,
          preferredSourceID: preferredSourceID,
          priorityMap: priorityMap
        )
        continuation.yield(
          SeasonSourceResolutionSnapshot(streamsByEpisode: finalSorted, sourceStates: states, isFinished: true)
        )
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  /// 并发直搜所有已启用播放源（用于检索未刮削或小众片源）
  func searchDirectAcrossSources(
    query: String,
    sources: [(config: MediaSourceConfig, secret: MediaSourceSecret)]
  ) -> AsyncStream<DirectSourceSearchSnapshot> {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let enabledSources = sources.filter { $0.config.isEnabled }
    let registry = self.registry
    let timeoutSeconds = self.perSourceTimeoutSeconds

    return AsyncStream { continuation in
      let task = Task {
        guard !trimmed.isEmpty, !enabledSources.isEmpty else {
          continuation.yield(DirectSourceSearchSnapshot(items: [], sourceStates: [:], isFinished: true))
          continuation.finish()
          return
        }

        let priorityMap = Dictionary(uniqueKeysWithValues: enabledSources.map { ($0.config.id, $0.config.priority) })
        var states: [UUID: SourceQueryState] = Dictionary(
          uniqueKeysWithValues: enabledSources.map { ($0.config.id, .loading) }
        )
        var collected: [SourceBrowseItem] = []

        continuation.yield(DirectSourceSearchSnapshot(items: [], sourceStates: states, isFinished: false))

        await withTaskGroup(of: (UUID, Result<[SourceBrowseItem], any Error>).self) { group in
          for entry in enabledSources {
            let config = entry.config
            let secret = entry.secret
            group.addTask {
              guard let provider = registry.provider(for: config.kind) else {
                return (config.id, .failure(SourceAggregatorError.unsupportedProtocol(config.kind.rawValue)))
              }
              let result = await Self.runWithTimeout(seconds: timeoutSeconds) {
                try await provider.searchDirectItems(query: trimmed, config: config, secret: secret)
              }
              return (config.id, result)
            }
          }

          for await (sourceID, result) in group {
            switch result {
            case let .success(items):
              if items.isEmpty {
                states[sourceID] = .notFound
              } else {
                states[sourceID] = .found(items.count)
                collected.append(contentsOf: items)
              }
            case let .failure(error):
              states[sourceID] = Self.failureState(for: error)
            }

            let sorted = Self.sortBrowseItems(collected, priorityMap: priorityMap)
            continuation.yield(
              DirectSourceSearchSnapshot(items: sorted, sourceStates: states, isFinished: false)
            )
          }
        }

        let finalSorted = Self.sortBrowseItems(collected, priorityMap: priorityMap)
        continuation.yield(
          DirectSourceSearchSnapshot(items: finalSorted, sourceStates: states, isFinished: true)
        )
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  /// 多源综合排序规则：偏好源 > 服务器优先级 > 分辨率 > HDR/DV > 码率 > 延迟
  nonisolated static func sortStreams(
    _ streams: [ResolvedStream],
    preferredSourceID: UUID?,
    priorityMap: [UUID: Int]
  ) -> [ResolvedStream] {
    streams.sorted { lhs, rhs in
      let lhsPreferred = (lhs.sourceID == preferredSourceID)
      let rhsPreferred = (rhs.sourceID == preferredSourceID)
      if lhsPreferred != rhsPreferred { return lhsPreferred }

      let lhsPriority = priorityMap[lhs.sourceID] ?? Int.max
      let rhsPriority = priorityMap[rhs.sourceID] ?? Int.max
      if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }

      if lhs.resolutionRank != rhs.resolutionRank {
        return lhs.resolutionRank > rhs.resolutionRank
      }

      let lhsHDR = lhs.hdrFormat != nil
      let rhsHDR = rhs.hdrFormat != nil
      if lhsHDR != rhsHDR { return lhsHDR }

      let lhsBitrate = lhs.bitRate ?? 0
      let rhsBitrate = rhs.bitRate ?? 0
      if lhsBitrate != rhsBitrate { return lhsBitrate > rhsBitrate }

      let lhsLatency = lhs.latencyMs ?? Int.max
      let rhsLatency = rhs.latencyMs ?? Int.max
      if lhsLatency != rhsLatency { return lhsLatency < rhsLatency }

      return lhs.displayLabel < rhs.displayLabel
    }
  }

  // MARK: - Private Cache & Helpers

  private func cachedSeasonStreams(
    sourceID: UUID,
    tvID: Int,
    season: Int
  ) -> [Int: [ResolvedStream]]? {
    let key = SeasonCacheKey(sourceID: sourceID, tvID: tvID, season: season)
    guard let entry = seasonCache[key] else { return nil }
    if entry.expiresAt > .now {
      return entry.streamsByEpisode
    }
    seasonCache.removeValue(forKey: key)
    return nil
  }

  private func storeSeasonStreams(
    _ streamsByEpisode: [Int: [ResolvedStream]],
    sourceID: UUID,
    tvID: Int,
    season: Int
  ) {
    let key = SeasonCacheKey(sourceID: sourceID, tvID: tvID, season: season)
    seasonCache[key] = CachedSeasonEntry(
      streamsByEpisode: streamsByEpisode,
      expiresAt: Date.now.addingTimeInterval(seasonCacheTTLSeconds)
    )
    if seasonCache.count > 120 {
      let now = Date.now
      seasonCache = seasonCache.filter { $0.value.expiresAt > now }
    }
  }

  private nonisolated static func sortSeasonMap(
    _ raw: [Int: [ResolvedStream]],
    preferredSourceID: UUID?,
    priorityMap: [UUID: Int]
  ) -> [Int: [ResolvedStream]] {
    raw.mapValues { streams in
      sortStreams(streams, preferredSourceID: preferredSourceID, priorityMap: priorityMap)
    }
  }

  private nonisolated static func sortBrowseItems(
    _ items: [SourceBrowseItem],
    priorityMap: [UUID: Int]
  ) -> [SourceBrowseItem] {
    items.sorted { lhs, rhs in
      let lp = priorityMap[lhs.sourceID] ?? Int.max
      let rp = priorityMap[rhs.sourceID] ?? Int.max
      if lp != rp { return lp < rp }
      if lhs.title != rhs.title { return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending }
      return (lhs.year ?? 0) > (rhs.year ?? 0)
    }
  }

  private nonisolated static func failureState(for error: any Error) -> SourceQueryState {
    if let authError = error as? any MediaSourceAuthClassifiable, authError.isAuthenticationExpired {
      return .unauthorized
    }
    return .failed(error.localizedDescription)
  }

  private static func runWithTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
  ) async -> Result<T, any Error> {
    await withTaskGroup(of: Result<T, any Error>.self) { group in
      group.addTask {
        do {
          return .success(try await operation())
        } catch {
          return .failure(error)
        }
      }
      group.addTask {
        try? await Task.sleep(for: .seconds(seconds))
        return .failure(SourceAggregatorError.timedOut(seconds))
      }
      let first = await group.next() ?? .failure(SourceAggregatorError.timedOut(seconds))
      group.cancelAll()
      return first
    }
  }
}

nonisolated enum SourceAggregatorError: Error, LocalizedError, Equatable, Sendable {
  case unsupportedProtocol(String)
  case timedOut(TimeInterval)

  var errorDescription: String? {
    switch self {
    case let .unsupportedProtocol(kind):
      "Unsupported media source protocol: \(kind)"
    case let .timedOut(seconds):
      "Source timed out after \(Int(seconds))s"
    }
  }
}
