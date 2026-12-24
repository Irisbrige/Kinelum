import Foundation
@testable import OlyTheater
import Testing

struct ContinueWatchingMergerTests {
  @Test func mergesLocalAndRemoteDeduplicatingByLatestTimestampAndFilteringWatched() {
    let movieA = CanonicalMediaID(kind: .movie, tmdbID: 101)
    let movieB = CanonicalMediaID(kind: .movie, tmdbID: 202)
    let showEp = CanonicalMediaID(kind: .tv, tmdbID: 303)
    let source1 = UUID()
    let source2 = UUID()

    let tOld = Date(timeIntervalSince1970: 1_700_000_000)
    let tMid = Date(timeIntervalSince1970: 1_700_001_000)
    let tNew = Date(timeIntervalSince1970: 1_700_002_000)

    let local = [
      WatchProgress(
        progressKey: movieA.progressKey(),
        canonicalID: movieA,
        seasonNumber: nil,
        episodeNumber: nil,
        positionSeconds: 1200,
        durationSeconds: 7200,
        isWatched: false,
        lastSourceID: source1,
        lastPlayedAt: tOld,
        updatedAt: tOld
      ),
      WatchProgress(
        progressKey: movieB.progressKey(),
        canonicalID: movieB,
        seasonNumber: nil,
        episodeNumber: nil,
        positionSeconds: 500,
        durationSeconds: 5000,
        isWatched: false,
        lastSourceID: source1,
        lastPlayedAt: tMid,
        updatedAt: tMid
      ),
    ]

    let remote = [
      // movieA 在远端有更新的进度 -> 应覆盖 local
      RemoteProgressItem(
        sourceID: source2,
        canonicalID: movieA,
        seasonNumber: nil,
        episodeNumber: nil,
        positionSeconds: 3600,
        durationSeconds: 7200,
        isWatched: false,
        lastPlayedAt: tNew
      ),
      // movieB 在远端已标为已看且时间更新 -> 应从 Continue Watching 过滤
      RemoteProgressItem(
        sourceID: source2,
        canonicalID: movieB,
        seasonNumber: nil,
        episodeNumber: nil,
        positionSeconds: 4950,
        durationSeconds: 5000,
        isWatched: true,
        lastPlayedAt: tNew
      ),
      // showEp 仅在远端存在 -> 应合入
      RemoteProgressItem(
        sourceID: source2,
        canonicalID: showEp,
        seasonNumber: 1,
        episodeNumber: 4,
        positionSeconds: 900,
        durationSeconds: 3000,
        isWatched: false,
        lastPlayedAt: tMid
      ),
    ]

    let merged = ContinueWatchingMerger.merge(local: local, remote: remote)
    #expect(merged.count == 2)
    #expect(merged[0].canonicalID == movieA)
    #expect(merged[0].positionSeconds == 3600)
    #expect(merged[0].lastSourceID == source2)
    #expect(merged[1].canonicalID == showEp)
    #expect(merged[1].seasonNumber == 1)
    #expect(merged[1].episodeNumber == 4)
  }
}
