import Foundation

/// 多播放源并发聚合引擎：
/// - 同时向所有已启用播放源发起查询，单源超时（默认 5s）独立隔离，绝不阻塞其他在线源
/// - 通过 AsyncStream 增量流式推送解析结果，最快返回的服务器毫秒级点亮播放按钮
/// - 按“偏好源 > 服务器优先级 > 分辨率 > HDR/DV > 码率 > 延迟”统一排序
actor SourceAggregator {
  private let registry: MediaSourceRegistry
  private let perSourceTimeoutSeconds: TimeInterval

  init(
    registry: MediaSourceRegistry,
    perSourceTimeoutSeconds: TimeInterval = 5.0
  ) {
    self.registry = registry
    self.perSourceTimeoutSeconds = perSourceTimeoutSeconds
  }

  /// 并发解析电影或剧集单集的全部可用播放源（增量返回快照）
  func resolveStreams(
    context: MediaLookupContext,
    season: Int? = nil,
    episode: Int? = nil,
    sources: [(config: MediaSourceConfig, secret: MediaSourceSecret)],
    preferredSourceID: UUID? = nil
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
        var states: [UUID: SourceQueryState] = Dictionary(
          uniqueKeysWithValues: enabledSources.map { ($0.config.id, .loading) }
        )
        var collectedStreams: [ResolvedStream] = []

        continuation.yield(
          SourceResolutionSnapshot(streams: [], sourceStates: states, isFinished: false)
        )

        await withTaskGroup(of: (UUID, Result<[ResolvedStream], any Error>).self) { group in
          for entry in enabledSources {
            let config = entry.config
            let secret = entry.secret
            group.addTask {
              guard let provider = registry.provider(for: config.kind) else {
                return (config.id, .failure(SourceAggregatorError.unsupportedProtocol(config.kind.rawValue)))
              }
              let result = await Self.runWithTimeout(seconds: timeoutSeconds) {
                if context.canonicalID.kind == .tv, let season, let episode {
                  return try await provider.resolveEpisodeStreams(
                    context: context,
                    season: season,
                    episode: episode,
                    config: config,
                    secret: secret
                  )
                } else {
                  return try await provider.resolveMovieStreams(
                    context: context,
                    config: config,
                    secret: secret
                  )
                }
              }
              return (config.id, result)
            }
          }

          for await (sourceID, result) in group {
            switch result {
            case let .success(streams):
              if streams.isEmpty {
                states[sourceID] = .notFound
              } else {
                states[sourceID] = .found(streams.count)
                collectedStreams.append(contentsOf: streams)
              }
            case let .failure(error):
              states[sourceID] = .failed(error.localizedDescription)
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
