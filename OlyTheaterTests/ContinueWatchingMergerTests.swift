import Foundation
@testable import OlyTheater
import SwiftData
import Testing

private nonisolated final class StubContinueCatalogProvider: CatalogProvider {
  let detailsByID: [CanonicalMediaID: MediaDetail]
  let seasonsByKey: [String: SeasonDetail]

  init(
    detailsByID: [CanonicalMediaID: MediaDetail] = [:],
    seasonsByKey: [String: SeasonDetail] = [:]
  ) {
    self.detailsByID = detailsByID
    self.seasonsByKey = seasonsByKey
  }

  func fetchTrending(kind: MediaKind?, timeWindow: String, page: Int) async throws -> PagedMediaResult {
    PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
  }
  func fetchMovieList(category: String, page: Int) async throws -> PagedMediaResult {
    PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
  }
  func fetchTVList(category: String, page: Int) async throws -> PagedMediaResult {
    PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
  }
  func discover(_ filter: DiscoverFilter) async throws -> PagedMediaResult {
    PagedMediaResult(page: 1, totalPages: 1, totalResults: 0, items: [])
  }
  func fetchDetail(for id: CanonicalMediaID) async throws -> MediaDetail {
    guard let detail = detailsByID[id] else { throw URLError(.fileDoesNotExist) }
    return detail
  }
  func fetchSeasonDetail(tvID: Int, seasonNumber: Int) async throws -> SeasonDetail {
    guard let season = seasonsByKey["\(tvID):\(seasonNumber)"] else { throw URLError(.fileDoesNotExist) }
    return season
  }
  func fetchPersonDetail(personID: Int) async throws -> PersonDetail {
    throw URLError(.fileDoesNotExist)
  }
  func fetchGenres(kind: MediaKind) async throws -> [MediaGenre] { [] }
  func search(query: String, page: Int) async throws -> PagedSearchResult {
    PagedSearchResult(page: 1, totalPages: 1, totalResults: 0, media: [], people: [])
  }
}

private actor StubResumeSourceProvider: MediaSourceProvider {
  let kind: MediaSourceKind = .emby
  private var responses: [UUID: (delayNs: UInt64, result: Result<[RemoteProgressItem], any Error>)] = [:]

  func setResponse(
    for sourceID: UUID,
    delayNs: UInt64 = 0,
    result: Result<[RemoteProgressItem], any Error>
  ) {
    responses[sourceID] = (delayNs, result)
  }

  func testConnection(config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> SourceConnectionInfo {
    SourceConnectionInfo(serverName: config.displayName, serverVersion: "4.8", userDisplayName: "u", latencyMs: 1)
  }
  func resolveMovieStreams(context: MediaLookupContext, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [ResolvedStream] { [] }
  func resolveEpisodeStreams(context: MediaLookupContext, season: Int, episode: Int, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [ResolvedStream] { [] }
  func buildPlaybackTicket(for stream: ResolvedStream, config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> PlaybackTicket {
    throw URLError(.unsupportedURL)
  }

  func fetchContinueWatching(config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> [RemoteProgressItem] {
    guard let entry = responses[config.id] else { return [] }
    if entry.delayNs > 0 {
      try await Task.sleep(nanoseconds: entry.delayNs)
    }
    return try entry.result.get()
  }
}

@Suite(.serialized)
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

  @Test func coordinatorPushesUpNextFiltersUnairedEnrichesRemoteArtworkAndRespectsDismissal() async {
    let sourceID = UUID()
    let showSameSeason = CanonicalMediaID(kind: .tv, tmdbID: 501)
    let showCrossSeason = CanonicalMediaID(kind: .tv, tmdbID: 502)
    let showUnaired = CanonicalMediaID(kind: .tv, tmdbID: 503)
    let remoteMovie = CanonicalMediaID(kind: .movie, tmdbID: 601)
    let dismissedMovie = CanonicalMediaID(kind: .movie, tmdbID: 602)

    let refDate = Date(timeIntervalSince1970: 1_750_000_000) // 2025-06-15
    let t1 = refDate.addingTimeInterval(-300)
    let t2 = refDate.addingTimeInterval(-200)
    let t3 = refDate.addingTimeInterval(-100)

    let localRecords: [WatchProgress] = [
      // S1E1 看完 -> 应推入 S1E2
      WatchProgress(
        progressKey: showSameSeason.progressKey(season: 1, episode: 1),
        canonicalID: showSameSeason,
        seasonNumber: 1,
        episodeNumber: 1,
        positionSeconds: 0,
        durationSeconds: 3000,
        isWatched: true,
        lastSourceID: sourceID,
        titleSnapshot: "Show One",
        lastPlayedAt: t1,
        updatedAt: t1
      ),
      // S1E2 季终集看完 -> 应跨季推入 S2E1（跳过 Season 0）
      WatchProgress(
        progressKey: showCrossSeason.progressKey(season: 1, episode: 2),
        canonicalID: showCrossSeason,
        seasonNumber: 1,
        episodeNumber: 2,
        positionSeconds: 0,
        durationSeconds: 3000,
        isWatched: true,
        lastSourceID: sourceID,
        titleSnapshot: "Show Two",
        lastPlayedAt: t2,
        updatedAt: t2
      ),
      // S1E1 看完但 S1E2 尚未播出 -> 不应推入
      WatchProgress(
        progressKey: showUnaired.progressKey(season: 1, episode: 1),
        canonicalID: showUnaired,
        seasonNumber: 1,
        episodeNumber: 1,
        positionSeconds: 0,
        durationSeconds: 3000,
        isWatched: true,
        lastSourceID: sourceID,
        titleSnapshot: "Future Show",
        lastPlayedAt: t1,
        updatedAt: t1
      ),
    ]

    let remoteItems: [RemoteProgressItem] = [
      // 仅远端有记录且缺封面 -> 应通过 CatalogProvider 补齐 backdropPath 与标题
      RemoteProgressItem(
        sourceID: sourceID,
        canonicalID: remoteMovie,
        positionSeconds: 1500,
        durationSeconds: 7200,
        isWatched: false,
        titleSnapshot: nil,
        lastPlayedAt: t3
      ),
      // 已被用户手动移出继续观看 -> 应过滤
      RemoteProgressItem(
        sourceID: sourceID,
        canonicalID: dismissedMovie,
        positionSeconds: 900,
        durationSeconds: 5000,
        isWatched: false,
        titleSnapshot: "Dismissed Movie",
        lastPlayedAt: t3
      ),
    ]

    let catalog = StubContinueCatalogProvider(
      detailsByID: [
        remoteMovie: MediaDetail(
          canonicalID: remoteMovie,
          imdbID: nil,
          title: "Enriched Remote Movie",
          originalTitle: nil,
          tagline: nil,
          overview: nil,
          posterPath: "/remote-poster.jpg",
          backdropPath: "/remote-backdrop.jpg",
          logoPath: nil,
          releaseDate: "2024-01-01",
          runtimeMinutes: 120,
          voteAverage: 8.1,
          status: nil,
          genres: [],
          cast: [],
          seasons: [],
          recommendations: []
        ),
        showCrossSeason: MediaDetail(
          canonicalID: showCrossSeason,
          imdbID: nil,
          title: "Show Two",
          originalTitle: nil,
          tagline: nil,
          overview: nil,
          posterPath: "/s2-poster.jpg",
          backdropPath: "/s2-backdrop.jpg",
          logoPath: nil,
          releaseDate: "2023-01-01",
          runtimeMinutes: 50,
          voteAverage: 8.4,
          status: nil,
          genres: [],
          cast: [],
          seasons: [
            SeasonSummary(seasonNumber: 0, name: "Specials", overview: nil, posterPath: nil, airDate: nil, episodeCount: 1),
            SeasonSummary(seasonNumber: 1, name: "Season 1", overview: nil, posterPath: nil, airDate: nil, episodeCount: 2),
            SeasonSummary(seasonNumber: 2, name: "Season 2", overview: nil, posterPath: nil, airDate: nil, episodeCount: 1),
          ],
          recommendations: []
        ),
      ],
      seasonsByKey: [
        "501:1": SeasonDetail(
          seasonNumber: 1,
          name: "Season 1",
          overview: nil,
          posterPath: nil,
          episodes: [
            EpisodeDetail(seasonNumber: 1, episodeNumber: 1, name: "Ep 1", overview: nil, stillPath: "/e1.jpg", airDate: "2024-01-01", runtimeMinutes: 45, voteAverage: nil),
            EpisodeDetail(seasonNumber: 1, episodeNumber: 2, name: "Ep 2", overview: nil, stillPath: "/e2.jpg", airDate: "2024-01-08", runtimeMinutes: 48, voteAverage: nil),
          ]
        ),
        "502:1": SeasonDetail(
          seasonNumber: 1,
          name: "Season 1",
          overview: nil,
          posterPath: nil,
          episodes: [
            EpisodeDetail(seasonNumber: 1, episodeNumber: 2, name: "Finale", overview: nil, stillPath: "/s1e2.jpg", airDate: "2024-02-01", runtimeMinutes: 55, voteAverage: nil),
          ]
        ),
        "502:2": SeasonDetail(
          seasonNumber: 2,
          name: "Season 2",
          overview: nil,
          posterPath: nil,
          episodes: [
            EpisodeDetail(seasonNumber: 2, episodeNumber: 1, name: "New Beginning", overview: nil, stillPath: "/s2e1.jpg", airDate: "2025-01-10", runtimeMinutes: 52, voteAverage: nil),
          ]
        ),
        "503:1": SeasonDetail(
          seasonNumber: 1,
          name: "Season 1",
          overview: nil,
          posterPath: nil,
          episodes: [
            EpisodeDetail(seasonNumber: 1, episodeNumber: 1, name: "Pilot", overview: nil, stillPath: "/p.jpg", airDate: "2025-06-01", runtimeMinutes: 40, voteAverage: nil),
            EpisodeDetail(seasonNumber: 1, episodeNumber: 2, name: "Next Month", overview: nil, stillPath: "/nm.jpg", airDate: "2029-12-01", runtimeMinutes: 40, voteAverage: nil),
          ]
        ),
      ]
    )

    let items = await ContinueWatchingCoordinator.buildItems(
      localRecords: localRecords,
      remoteItems: remoteItems,
      dismissedKeys: [dismissedMovie.progressKey()],
      catalogProvider: catalog,
      referenceDate: refDate,
      limit: 10
    )

    #expect(items.count == 3)
    #expect(items[0].canonicalID == remoteMovie)
    #expect(items[0].titleSnapshot == "Enriched Remote Movie")
    #expect(items[0].backdropPathSnapshot == "/remote-backdrop.jpg")
    #expect(!items[0].isUpNextPlaceholder)

    #expect(items[1].canonicalID == showCrossSeason)
    #expect(items[1].seasonNumber == 2)
    #expect(items[1].episodeNumber == 1)
    #expect(items[1].isUpNextPlaceholder)
    #expect(items[1].backdropPathSnapshot == "/s2e1.jpg")

    #expect(items[2].canonicalID == showSameSeason)
    #expect(items[2].seasonNumber == 1)
    #expect(items[2].episodeNumber == 2)
    #expect(items[2].isUpNextPlaceholder)
  }

  @Test @MainActor func storeDismissAndMarkWatchedRoundTrip() throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterDismissTests-\(UUID().uuidString)"
    )
    let store = TheaterStore(
      modelContext: modelContainer.mainContext,
      vault: CredentialVault(keyProvider: InMemoryMasterKeyStore())
    )
    let movie = CanonicalMediaID(kind: .movie, tmdbID: 777)

    _ = try store.upsertProgress(
      canonicalID: movie,
      positionSeconds: 1200,
      durationSeconds: 6000,
      sourceID: UUID()
    )
    #expect(try store.continueWatchingItems().count == 1)

    try store.dismissFromContinueWatching(canonicalID: movie)
    #expect(try store.continueWatchingItems().isEmpty)
    #expect(try store.dismissedProgressKeys().contains(movie.progressKey()))

    // 再次观看后应自动清除移出标记并重新出现
    _ = try store.upsertProgress(
      canonicalID: movie,
      positionSeconds: 1300,
      durationSeconds: 6000,
      sourceID: UUID()
    )
    #expect(try store.continueWatchingItems().count == 1)

    _ = try store.markWatched(canonicalID: movie)
    #expect(try store.continueWatchingItems().isEmpty)
    #expect(try store.progress(for: movie)?.isWatched == true)
  }

  @Test @MainActor func appContainerCachesAndIncrementallyUpdatesContinueWatching() async throws {
    let modelContainer = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterContinueCacheTests-\(UUID().uuidString)"
    )
    let sourceFast = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Fast Emby",
      baseURL: URL(string: "https://fast.example.com")!,
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let sourceSlow = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Slow Emby",
      baseURL: URL(string: "https://slow.example.com")!,
      isEnabled: true,
      priority: 1,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    let secret = MediaSourceSecret(accessToken: "tok", userID: "u1")

    let localMovie = CanonicalMediaID(kind: .movie, tmdbID: 1001)
    let fastRemoteMovie = CanonicalMediaID(kind: .movie, tmdbID: 1002)
    let slowRemoteMovie = CanonicalMediaID(kind: .movie, tmdbID: 1003)

    let stubProvider = StubResumeSourceProvider()
    let stubCatalog = StubContinueCatalogProvider(
      detailsByID: [
        fastRemoteMovie: MediaDetail(
          canonicalID: fastRemoteMovie,
          imdbID: nil,
          title: "Fast Remote Title",
          originalTitle: nil,
          tagline: nil,
          overview: nil,
          posterPath: "/fast-poster.jpg",
          backdropPath: "/fast-backdrop.jpg",
          logoPath: nil,
          releaseDate: "2025-01-01",
          runtimeMinutes: 100,
          voteAverage: 7.5,
          status: nil,
          genres: [],
          cast: [],
          seasons: [],
          recommendations: []
        ),
        slowRemoteMovie: MediaDetail(
          canonicalID: slowRemoteMovie,
          imdbID: nil,
          title: "Slow Remote Title",
          originalTitle: nil,
          tagline: nil,
          overview: nil,
          posterPath: "/slow-poster.jpg",
          backdropPath: "/slow-backdrop.jpg",
          logoPath: nil,
          releaseDate: "2025-01-01",
          runtimeMinutes: 110,
          voteAverage: 7.8,
          status: nil,
          genres: [],
          cast: [],
          seasons: [],
          recommendations: []
        ),
      ]
    )

    let tLocal = Date(timeIntervalSince1970: 1_700_000_100)
    let tFast = Date(timeIntervalSince1970: 1_700_000_200)
    let tSlow = Date(timeIntervalSince1970: 1_700_000_300)

    await stubProvider.setResponse(
      for: sourceFast.id,
      delayNs: 0,
      result: .success([
        RemoteProgressItem(
          sourceID: sourceFast.id,
          canonicalID: fastRemoteMovie,
          seasonNumber: nil,
          episodeNumber: nil,
          positionSeconds: 600,
          durationSeconds: 3600,
          isWatched: false,
          lastPlayedAt: tFast
        ),
      ])
    )
    await stubProvider.setResponse(
      for: sourceSlow.id,
      delayNs: 120_000_000,
      result: .success([
        RemoteProgressItem(
          sourceID: sourceSlow.id,
          canonicalID: slowRemoteMovie,
          seasonNumber: nil,
          episodeNumber: nil,
          positionSeconds: 900,
          durationSeconds: 3600,
          isWatched: false,
          lastPlayedAt: tSlow
        ),
      ])
    )

    let container = AppContainer(
      modelContainer: modelContainer,
      vault: CredentialVault(keyProvider: InMemoryMasterKeyStore()),
      sourceRegistry: MediaSourceRegistry(providers: [stubProvider]),
      catalogProvider: stubCatalog
    )
    _ = try await container.store.saveSource(config: sourceFast, secret: secret)
    _ = try await container.store.saveSource(config: sourceSlow, secret: secret)
    _ = try container.store.upsertProgress(
      canonicalID: localMovie,
      positionSeconds: 300,
      durationSeconds: 3600,
      sourceID: sourceFast.id,
      titleSnapshot: "Local Movie",
      backdropPathSnapshot: "/local.jpg",
      playedAt: tLocal
    )

    // 1. 首次零延迟快照应立即包含本地进度
    let immediate = container.cachedContinueWatching(limit: 10)
    #expect(immediate.map(\.canonicalID) == [localMovie])

    // 2. 多源合并为单次批量回调，按真实 lastPlayedAt 排序（不按源返回先后抖动）
    var updates: [[CanonicalMediaID]] = []
    let finalItems = await container.loadMergedContinueWatching(limit: 10) { partial in
      updates.append(partial.map(\.canonicalID))
    }
    #expect(finalItems.map(\.canonicalID) == [slowRemoteMovie, fastRemoteMovie, localMovie])
    #expect(updates.count == 1)
    #expect(updates.first == [slowRemoteMovie, fastRemoteMovie, localMovie])

    // 3. 冷却期内非强制刷新直接返回缓存快照，不重复打扰多个远端源
    await stubProvider.setResponse(for: sourceSlow.id, result: .success([]))
    var cooldownUpdates: [[CanonicalMediaID]] = []
    let cooldownItems = await container.loadMergedContinueWatching(limit: 10, force: false) { partial in
      cooldownUpdates.append(partial.map(\.canonicalID))
    }
    #expect(cooldownItems.map(\.canonicalID) == [slowRemoteMovie, fastRemoteMovie, localMovie])
    #expect(cooldownUpdates.isEmpty)

    // 4. 切换页面后再次读取快照应直接包含完整远端数据与已补齐封面
    let warmSnapshot = container.cachedContinueWatching(limit: 10)
    #expect(warmSnapshot.map(\.canonicalID) == [slowRemoteMovie, fastRemoteMovie, localMovie])
    #expect(warmSnapshot.first(where: { $0.canonicalID == fastRemoteMovie })?.backdropPathSnapshot == "/fast-backdrop.jpg")

    // 5. 强制刷新时远端失败保留既有缓存，成功返回空列表时移除对应条目
    await stubProvider.setResponse(for: sourceFast.id, result: .failure(URLError(.timedOut)))
    let afterRefresh = await container.loadMergedContinueWatching(limit: 10, force: true)
    #expect(afterRefresh.map(\.canonicalID) == [fastRemoteMovie, localMovie])

    // 6. 本地移出应立即反映在缓存快照中
    container.removeFromContinueWatching(localMovie.progressItemPlaceholder(lastPlayedAt: tLocal))
    let afterDismiss = container.cachedContinueWatching(limit: 10)
    #expect(afterDismiss.map(\.canonicalID) == [fastRemoteMovie])
  }

  @Test func parsesEmbyISO8601DatesWithFractionalSeconds() {
    let dotNet = EmbySourceProvider.parseEmbyDate("2026-12-26T14:55:12.1234567Z")
    let millis = EmbySourceProvider.parseEmbyDate("2026-12-26T14:55:12.123Z")
    let plain = EmbySourceProvider.parseEmbyDate("2026-12-26T14:55:12Z")
    let offset = EmbySourceProvider.parseEmbyDate("2026-12-26T22:55:12.5000000+08:00")

    #expect(dotNet != nil)
    #expect(millis != nil)
    #expect(plain != nil)
    #expect(offset != nil)
    if let dotNet, let plain, let offset {
      #expect(abs(dotNet.timeIntervalSince(plain) - 0.123) < 0.01)
      #expect(abs(offset.timeIntervalSince(plain) - 0.5) < 0.01)
    }
    #expect(EmbySourceProvider.parseEmbyDate(nil) == nil)
    #expect(EmbySourceProvider.parseEmbyDate("") == nil)
    #expect(EmbySourceProvider.parseEmbyDate("not-a-date") == nil)
  }
}

private extension CanonicalMediaID {
  func progressItemPlaceholder(lastPlayedAt: Date) -> WatchProgress {
    WatchProgress(
      progressKey: progressKey(),
      canonicalID: self,
      positionSeconds: 300,
      durationSeconds: 3600,
      isWatched: false,
      lastPlayedAt: lastPlayedAt,
      updatedAt: lastPlayedAt
    )
  }
}
