import Foundation

/// 跨源「继续观看」协调器：
/// 1. 合并本地与多 Emby 源进行中进度（尊重用户手动移出列表）
/// 2. 对近期播完单集（isWatched == true）的剧集自动推导并推入下一集（含跨季首集，过滤未播出）
/// 3. 对缺失剧照/海报/片名的远端条目按 CanonicalMediaID 并发补齐目录元数据
nonisolated enum ContinueWatchingCoordinator {
  static func buildItems(
    localRecords: [WatchProgress],
    remoteItems: [RemoteProgressItem],
    dismissedKeys: Set<String>,
    catalogProvider: any CatalogProvider,
    referenceDate: Date = .now,
    limit: Int = 20
  ) async -> [WatchProgress] {
    let activeMerged = ContinueWatchingMerger.merge(
      local: localRecords,
      remote: remoteItems,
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

    // 找出最近播完且当前无进行中单集的剧集（每部剧取最新播完的一集）
    var latestCompletedBySeries: [String: WatchProgress] = [:]
    for record in localRecords {
      guard record.canonicalID.kind == .tv,
            record.isWatched,
            !record.isDismissedFromContinueWatching,
            !dismissedKeys.contains(record.progressKey),
            !activeSeriesKeys.contains(record.canonicalID.storageKey),
            record.seasonNumber != nil,
            record.episodeNumber != nil
      else { continue }

      let key = record.canonicalID.storageKey
      if let existing = latestCompletedBySeries[key] {
        if record.lastPlayedAt > existing.lastPlayedAt {
          latestCompletedBySeries[key] = record
        }
      } else {
        latestCompletedBySeries[key] = record
      }
    }

    let completedCandidates = latestCompletedBySeries.values
      .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
      .prefix(10)

    let upNextItems: [WatchProgress] = await withTaskGroup(of: WatchProgress?.self) { group in
      for completed in completedCandidates {
        group.addTask {
          await resolveUpNextItem(
            after: completed,
            dismissedKeys: dismissedKeys,
            watchedEpisodeKeys: watchedEpisodeKeys,
            catalogProvider: catalogProvider,
            referenceDate: referenceDate
          )
        }
      }
      var results: [WatchProgress] = []
      for await item in group {
        if let item {
          results.append(item)
        }
      }
      return results
    }

    var combined = activeMerged + upNextItems
    combined.sort { $0.lastPlayedAt > $1.lastPlayedAt }
    let trimmed = Array(combined.prefix(limit))

    // 对缺失剧照/海报/片名的条目并发补齐目录信息（优先命中 Relay 内存缓存）
    return await enrichMissingArtwork(for: trimmed, catalogProvider: catalogProvider)
  }

  private static func resolveUpNextItem(
    after completed: WatchProgress,
    dismissedKeys: Set<String>,
    watchedEpisodeKeys: Set<String>,
    catalogProvider: any CatalogProvider,
    referenceDate: Date
  ) async -> WatchProgress? {
    guard let season = completed.seasonNumber,
          let episode = completed.episodeNumber
    else { return nil }

    var nextEpisode: EpisodeDetail?
    if let seasonDetail = try? await catalogProvider.fetchSeasonDetail(
      tvID: completed.canonicalID.tmdbID,
      seasonNumber: season
    ) {
      nextEpisode = seasonDetail.episodes.first(where: { $0.episodeNumber == episode + 1 })
    }

    // 当前为本季终集时，探测下一季（跳过 Season 0）首集
    var mediaDetail: MediaDetail?
    if nextEpisode == nil {
      if let detail = try? await catalogProvider.fetchDetail(for: completed.canonicalID) {
        mediaDetail = detail
        let nextSeason = detail.seasons
          .map(\.seasonNumber)
          .filter { $0 > max(season, 0) }
          .sorted()
          .first
        if let nextSeason,
           let nextSeasonDetail = try? await catalogProvider.fetchSeasonDetail(
             tvID: completed.canonicalID.tmdbID,
             seasonNumber: nextSeason
           )
        {
          nextEpisode = nextSeasonDetail.episodes
            .sorted { $0.episodeNumber < $1.episodeNumber }
            .first
        }
      }
    }

    guard let candidate = nextEpisode,
          TheaterPlaybackSession.hasEpisodeAired(candidate.airDate, referenceDate: referenceDate)
    else { return nil }

    let nextKey = completed.canonicalID.progressKey(
      season: candidate.seasonNumber,
      episode: candidate.episodeNumber
    )
    guard !dismissedKeys.contains(nextKey), !watchedEpisodeKeys.contains(nextKey) else {
      return nil
    }

    let durationSeconds = Double((candidate.runtimeMinutes ?? 0) * 60)
    return WatchProgress(
      progressKey: nextKey,
      canonicalID: completed.canonicalID,
      seasonNumber: candidate.seasonNumber,
      episodeNumber: candidate.episodeNumber,
      positionSeconds: 0,
      durationSeconds: durationSeconds,
      isWatched: false,
      isDismissedFromContinueWatching: false,
      isUpNextPlaceholder: true,
      lastSourceID: completed.lastSourceID,
      titleSnapshot: completed.titleSnapshot ?? mediaDetail?.title,
      episodeTitleSnapshot: candidate.name,
      backdropPathSnapshot: candidate.stillPath ?? completed.backdropPathSnapshot ?? mediaDetail?.backdropPath,
      posterPathSnapshot: completed.posterPathSnapshot ?? mediaDetail?.posterPath,
      lastPlayedAt: completed.lastPlayedAt,
      updatedAt: completed.updatedAt
    )
  }

  private static func enrichMissingArtwork(
    for items: [WatchProgress],
    catalogProvider: any CatalogProvider
  ) async -> [WatchProgress] {
    let needsEnrichment = items.enumerated().filter { _, item in
      (item.backdropPathSnapshot == nil && item.posterPathSnapshot == nil)
        || (item.titleSnapshot?.isEmpty ?? true)
    }
    guard !needsEnrichment.isEmpty else { return items }

    var enriched = items
    await withTaskGroup(of: (Int, MediaDetail?).self) { group in
      for (index, item) in needsEnrichment {
        group.addTask {
          let detail = try? await catalogProvider.fetchDetail(for: item.canonicalID)
          return (index, detail)
        }
      }
      for await (index, detail) in group {
        guard let detail else { continue }
        let old = enriched[index]
        enriched[index] = WatchProgress(
          progressKey: old.progressKey,
          canonicalID: old.canonicalID,
          seasonNumber: old.seasonNumber,
          episodeNumber: old.episodeNumber,
          positionSeconds: old.positionSeconds,
          durationSeconds: old.durationSeconds,
          isWatched: old.isWatched,
          isDismissedFromContinueWatching: old.isDismissedFromContinueWatching,
          isUpNextPlaceholder: old.isUpNextPlaceholder,
          lastSourceID: old.lastSourceID,
          titleSnapshot: (old.titleSnapshot?.isEmpty == false) ? old.titleSnapshot : detail.title,
          episodeTitleSnapshot: old.episodeTitleSnapshot,
          backdropPathSnapshot: old.backdropPathSnapshot ?? detail.backdropPath,
          posterPathSnapshot: old.posterPathSnapshot ?? detail.posterPath,
          lastPlayedAt: old.lastPlayedAt,
          updatedAt: old.updatedAt
        )
      }
    }
    return enriched
  }
}
