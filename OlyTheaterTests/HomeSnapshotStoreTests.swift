import Foundation
@testable import OlyTheater
import Testing

@Suite(.serialized)
struct HomeSnapshotStoreTests {
  private func makeTempDirectory() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("OlyTheaterHomeSnapshotTests-\(UUID().uuidString)", isDirectory: true)
  }

  private func makeSummary(id: Int, title: String) -> MediaSummary {
    MediaSummary(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: id),
      title: title,
      originalTitle: nil,
      overview: nil,
      posterPath: "/poster-\(id).jpg",
      backdropPath: "/backdrop-\(id).jpg",
      releaseDate: "2026-01-01",
      voteAverage: 8.0,
      genreIDs: [18]
    )
  }

  @Test @MainActor func persistsSnapshotsPerLanguageAndSkipsUnchangedWrites() throws {
    let dir = makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = HomeSnapshotStore(directory: dir, enableDiskCache: true)
    #expect(store.loadSnapshot(languageCode: "zh-CN") == nil)

    let empty = HomeCatalogSnapshot(
      languageCode: "zh-CN",
      trending: [],
      nowPlayingMovies: [],
      onTheAirTV: [],
      popularMovies: [],
      popularTV: [],
      topRatedMovies: [],
      topRatedTV: [],
      curatedPlatformItemsByID: [:],
      heroLogoPaths: [:],
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    #expect(!store.saveSnapshotIfChanged(empty))
    #expect(store.diskCacheSizeBytes() == 0)

    let zhSnapshot1 = HomeCatalogSnapshot(
      languageCode: "zh-CN",
      trending: [makeSummary(id: 1, title: "流浪地球")],
      nowPlayingMovies: [],
      onTheAirTV: [],
      popularMovies: [],
      popularTV: [],
      topRatedMovies: [],
      topRatedTV: [],
      curatedPlatformItemsByID: ["netflix": [makeSummary(id: 2, title: "黑镜")]],
      heroLogoPaths: ["tmdb:movie:1": "/logo-1.png"],
      updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    #expect(store.saveSnapshotIfChanged(zhSnapshot1))
    #expect(store.diskCacheSizeBytes() > 0)

    // 仅 updatedAt 变化时应跳过更新与落盘
    let zhSnapshotSameContent = HomeCatalogSnapshot(
      languageCode: "zh-CN",
      trending: zhSnapshot1.trending,
      nowPlayingMovies: zhSnapshot1.nowPlayingMovies,
      onTheAirTV: zhSnapshot1.onTheAirTV,
      popularMovies: zhSnapshot1.popularMovies,
      popularTV: zhSnapshot1.popularTV,
      topRatedMovies: zhSnapshot1.topRatedMovies,
      topRatedTV: zhSnapshot1.topRatedTV,
      curatedPlatformItemsByID: zhSnapshot1.curatedPlatformItemsByID,
      heroLogoPaths: zhSnapshot1.heroLogoPaths,
      updatedAt: Date(timeIntervalSince1970: 1_700_009_999)
    )
    #expect(!store.saveSnapshotIfChanged(zhSnapshotSameContent))

    // 模拟 App 重启：创建全新 HomeSnapshotStore 读取磁盘缓存
    let reopened = HomeSnapshotStore(directory: dir, enableDiskCache: true)
    let loadedZh = reopened.loadSnapshot(languageCode: "zh-CN")
    #expect(loadedZh?.hasSameContent(as: zhSnapshot1) == true)
    #expect(reopened.loadSnapshot(languageCode: "en-US") == nil)

    // 内容变化时应返回 true 并持久化新内容
    let zhSnapshotUpdated = HomeCatalogSnapshot(
      languageCode: "zh-CN",
      trending: [makeSummary(id: 1, title: "流浪地球"), makeSummary(id: 3, title: "奥本海默")],
      nowPlayingMovies: [],
      onTheAirTV: [],
      popularMovies: [],
      popularTV: [],
      topRatedMovies: [],
      topRatedTV: [],
      curatedPlatformItemsByID: zhSnapshot1.curatedPlatformItemsByID,
      heroLogoPaths: zhSnapshot1.heroLogoPaths,
      updatedAt: Date(timeIntervalSince1970: 1_700_010_000)
    )
    #expect(reopened.saveSnapshotIfChanged(zhSnapshotUpdated))
    let reopenedAgain = HomeSnapshotStore(directory: dir, enableDiskCache: true)
    #expect(reopenedAgain.loadSnapshot(languageCode: "zh-CN")?.trending.count == 2)

    // 清理缓存后内存与磁盘都应为空
    reopenedAgain.clear()
    #expect(reopenedAgain.loadSnapshot(languageCode: "zh-CN") == nil)
    #expect(reopenedAgain.diskCacheSizeBytes() == 0)
  }
}
