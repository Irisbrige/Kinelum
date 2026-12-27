import Foundation

/// 合并本地跨源观看进度与多个 Emby 服务端的 Resume 记录：
/// - 按 progressKey（电影 tmdb:movie:id / 剧集 tmdb:tv:id:sX:eY）去重
/// - 冲突时以最新 lastPlayedAt 为准
/// - 过滤已看完、已手动移出继续观看或未开始（<= 5s）的条目，按最近观看倒序排列
nonisolated enum ContinueWatchingMerger {
  static func merge(
    local: [WatchProgress],
    remote: [RemoteProgressItem],
    dismissedKeys: Set<String> = [],
    limit: Int = 20
  ) -> [WatchProgress] {
    var byKey: [String: WatchProgress] = [:]

    for item in local {
      byKey[item.progressKey] = item
    }

    for item in remote {
      let key = item.canonicalID.progressKey(season: item.seasonNumber, episode: item.episodeNumber)
      let existing = byKey[key]
      let isDismissed = dismissedKeys.contains(key) || (existing?.isDismissedFromContinueWatching == true)
      let candidate = WatchProgress(
        progressKey: key,
        canonicalID: item.canonicalID,
        seasonNumber: item.seasonNumber,
        episodeNumber: item.episodeNumber,
        positionSeconds: item.positionSeconds,
        durationSeconds: item.durationSeconds,
        isWatched: item.isWatched,
        isDismissedFromContinueWatching: isDismissed,
        lastSourceID: item.sourceID,
        titleSnapshot: item.titleSnapshot ?? existing?.titleSnapshot,
        episodeTitleSnapshot: item.episodeTitleSnapshot ?? existing?.episodeTitleSnapshot,
        backdropPathSnapshot: existing?.backdropPathSnapshot,
        posterPathSnapshot: existing?.posterPathSnapshot,
        lastPlayedAt: item.lastPlayedAt,
        updatedAt: item.lastPlayedAt
      )
      if let existing {
        if candidate.lastPlayedAt > existing.lastPlayedAt {
          byKey[key] = candidate
        }
      } else {
        byKey[key] = candidate
      }
    }

    return byKey.values
      .filter { !$0.isWatched && !$0.isDismissedFromContinueWatching && !dismissedKeys.contains($0.progressKey) && $0.positionSeconds > 5 }
      .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
      .prefix(limit)
      .map { $0 }
  }
}
