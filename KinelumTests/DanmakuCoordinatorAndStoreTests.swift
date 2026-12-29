import Foundation
@testable import Kinelum
import SwiftData
import Testing

private actor MockDanmakuProvider: DanmakuProvider {
  var matchCalls: [String] = []
  var searchCalls: [String] = []
  var fetchedSeriesIDs: [Int] = []
  var fetchedCommentIDs: [Int] = []

  var matchHandler: @Sendable (String) async throws -> [DanmakuMatchCandidate] = { _ in [] }
  var searchHandler: @Sendable (String) async throws -> [DanmakuSeries] = { _ in [] }
  var seriesHandler: @Sendable (Int) async throws -> DanmakuSeriesDetail = { id in
    DanmakuSeriesDetail(animeID: id, title: "Mock", typeDescription: "国产剧", sourceTag: "qq", episodes: [])
  }
  var commentsHandler: @Sendable (Int) async throws -> DanmakuCommentPackage = { id in
    DanmakuCommentPackage(
      commentID: id,
      animeID: 1,
      animeTitle: "Mock",
      episodeTitle: "EP",
      sourceTag: "qq",
      videoDurationSeconds: 1800,
      comments: [DanmakuComment(id: 1, timeSeconds: 1, text: "hello")]
    )
  }

  func setHandlers(
    match: (@Sendable (String) async throws -> [DanmakuMatchCandidate])? = nil,
    search: (@Sendable (String) async throws -> [DanmakuSeries])? = nil,
    series: (@Sendable (Int) async throws -> DanmakuSeriesDetail)? = nil,
    comments: (@Sendable (Int) async throws -> DanmakuCommentPackage)? = nil
  ) {
    if let match { matchHandler = match }
    if let search { searchHandler = search }
    if let series { seriesHandler = series }
    if let comments { commentsHandler = comments }
  }

  func match(fileName: String, fileSizeBytes: Int64?, durationSeconds: TimeInterval?) async throws -> [DanmakuMatchCandidate] {
    matchCalls.append(fileName)
    return try await matchHandler(fileName)
  }

  func searchSeries(keyword: String) async throws -> [DanmakuSeries] {
    searchCalls.append(keyword)
    return try await searchHandler(keyword)
  }

  func fetchSeriesDetail(animeID: Int) async throws -> DanmakuSeriesDetail {
    fetchedSeriesIDs.append(animeID)
    return try await seriesHandler(animeID)
  }

  func fetchComments(
    commentID: Int,
    animeID: Int?,
    animeTitle: String?,
    episodeTitle: String?,
    sourceTag: String?
  ) async throws -> DanmakuCommentPackage {
    fetchedCommentIDs.append(commentID)
    return try await commentsHandler(commentID)
  }
}

@Suite(.serialized)
struct DanmakuCoordinatorAndStoreTests {
  private func sampleTVContext(episode: Int = 2, fileName: String? = "RealRelease.Name.mkv") -> DanmakuLookupContext {
    DanmakuLookupContext(
      canonicalID: CanonicalMediaID(kind: .tv, tmdbID: 1399),
      sourceItemKey: "source:test:item1",
      title: "庆余年",
      originalTitle: "Joy of Life",
      releaseYear: 2024,
      seasonNumber: 2,
      episodeNumber: episode,
      episodeTitle: "第\(episode)集",
      fileName: fileName,
      fileSizeBytes: 1_000_000,
      durationSeconds: 2700
    )
  }

  @Test func coordinatorPrioritizesEpisodeBindingThenSeriesBindingWithOffset() async throws {
    let provider = MockDanmakuProvider()
    await provider.setHandlers(
      series: { id in
        DanmakuSeriesDetail(
          animeID: id,
          title: "庆余年 第二季",
          typeDescription: "国产剧",
          sourceTag: "tencent",
          episodes: [
            DanmakuEpisode(episodeID: 501, title: "第13集", episodeNumberRaw: "13", parsedEpisodeNumber: 13, seasonID: "s2"),
            DanmakuEpisode(episodeID: 502, title: "第14集", episodeNumberRaw: "14", parsedEpisodeNumber: 14, seasonID: "s2"),
          ]
        )
      }
    )
    let coordinator = DanmakuCoordinator(provider: provider)
    let ctx = sampleTVContext(episode: 2)

    // Level 0 优先
    let epBinding = DanmakuBinding(
      bindingKey: ctx.episodeBindingKey,
      scope: .episode,
      canonicalKey: ctx.canonicalID?.storageKey,
      animeID: 999,
      animeTitle: "Manual",
      episodeID: 777,
      episodeTitle: "EP2",
      timeOffsetSeconds: 2.5
    )
    let out0 = try await coordinator.resolve(context: ctx, episodeBinding: epBinding, seriesBinding: nil)
    #expect(out0.result?.matchLevel == .episodeBinding)
    #expect(out0.result?.resolvedEpisodeID == 777)
    #expect(out0.result?.timeOffsetSeconds == 2.5)
    #expect(await provider.matchCalls.isEmpty)

    // Level 1 同季复用 + episodeNumberOffset (2 + 12 = 14)
    let seriesBinding = DanmakuBinding(
      bindingKey: ctx.seriesBindingKey!,
      scope: .series,
      canonicalKey: ctx.canonicalID?.storageKey,
      animeID: 2125916,
      animeTitle: "庆余年 第二季",
      episodeID: nil,
      episodeNumberOffset: 12
    )
    let out1 = try await coordinator.resolve(context: ctx, episodeBinding: nil, seriesBinding: seriesBinding)
    #expect(out1.result?.matchLevel == .seriesBinding)
    #expect(out1.result?.resolvedEpisodeID == 502)
  }

  @Test func coordinatorFallsBackFromSyntheticNameToRealFileNameAndRespectsSearchThreshold() async throws {
    let provider = MockDanmakuProvider()
    await provider.setHandlers(
      match: { fileName in
        if fileName == "RealRelease.Name.mkv" {
          return [
            DanmakuMatchCandidate(
              episodeID: 9001,
              animeID: 88,
              animeTitle: "庆余年 第二季(2024)",
              episodeTitle: "第2集",
              typeDescription: "国产剧",
              sourceTag: "qq",
              shiftSeconds: 0
            ),
          ]
        }
        return []
      }
    )
    let coordinator = DanmakuCoordinator(provider: provider)
    let ctx = sampleTVContext(episode: 2, fileName: "RealRelease.Name.mkv")
    let out = try await coordinator.resolve(context: ctx, episodeBinding: nil, seriesBinding: nil)
    #expect(out.result?.matchLevel == .autoMatch)
    #expect(out.result?.resolvedEpisodeID == 9001)
    #expect(await provider.matchCalls == ["庆余年 S02E02.mkv", "RealRelease.Name.mkv"])

    // Level 3 低置信度宁缺毋滥
    let lowProvider = MockDanmakuProvider()
    await lowProvider.setHandlers(
      match: { _ in [] },
      search: { _ in
        [
          DanmakuSeries(
            animeID: 101,
            title: "完全无关的作品",
            typeDescription: "电影",
            sourceTag: "bili",
            releaseYear: 1998,
            episodeCount: 1,
            imageURLString: nil
          ),
        ]
      }
    )
    let lowCoord = DanmakuCoordinator(provider: lowProvider)
    let lowOut = try await lowCoord.resolve(context: ctx, episodeBinding: nil, seriesBinding: nil)
    #expect(lowOut.result == nil)
    #expect(lowOut.searchSuggestions.count == 1)

    // 电影多版本分集（如原声版 / 国语版）在 Level 3 应自动选中原声版
    let movieProvider = MockDanmakuProvider()
    await movieProvider.setHandlers(
      match: { _ in [] },
      search: { _ in
        [
          DanmakuSeries(
            animeID: 7471610,
            title: "沙丘2(2024)【外语电影】from tencent",
            typeDescription: "外语电影",
            sourceTag: "tencent",
            releaseYear: 2024,
            episodeCount: 2,
            imageURLString: nil
          ),
        ]
      },
      series: { id in
        DanmakuSeriesDetail(
          animeID: id,
          title: "沙丘2(2024)【外语电影】from tencent",
          typeDescription: "外语电影",
          sourceTag: "tencent",
          episodes: [
            DanmakuEpisode(episodeID: 10340, title: "【qq】 沙丘2（国语版）", episodeNumberRaw: "1", parsedEpisodeNumber: 1, seasonID: "s1"),
            DanmakuEpisode(episodeID: 10339, title: "【qq】 沙丘2（原声版）", episodeNumberRaw: "2", parsedEpisodeNumber: 2, seasonID: "s1"),
          ]
        )
      }
    )
    let movieCtx = DanmakuLookupContext(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: 693134),
      sourceItemKey: "source:test:dune2",
      title: "沙丘2",
      originalTitle: "Dune: Part Two",
      releaseYear: 2024,
      seasonNumber: nil,
      episodeNumber: nil,
      episodeTitle: nil,
      fileName: "Dune.Part.Two.2024.mkv",
      fileSizeBytes: 5_000_000_000,
      durationSeconds: 9960
    )
    let movieCoord = DanmakuCoordinator(provider: movieProvider)
    let movieOut = try await movieCoord.resolve(context: movieCtx, episodeBinding: nil, seriesBinding: nil)
    #expect(movieOut.result?.matchLevel == .searchFallback)
    #expect(movieOut.result?.resolvedEpisodeID == 10339)
  }

  @Test func coordinatorEnforcesCooldownAfterDanmuUnavailable() async throws {
    let provider = MockDanmakuProvider()
    await provider.setHandlers(
      match: { _ in throw RelayClientError.danmuUnavailable(retryAfterSeconds: 30) }
    )
    let now = Date(timeIntervalSince1970: 10_000)
    let coordinator = DanmakuCoordinator(provider: provider, nowProvider: { now })
    let ctx = sampleTVContext()

    await #expect(throws: RelayClientError.danmuUnavailable(retryAfterSeconds: 30)) {
      _ = try await coordinator.resolve(context: ctx, episodeBinding: nil, seriesBinding: nil)
    }
    // 冷却期内不再触发第二次 match 调用
    await #expect(throws: RelayClientError.danmuUnavailable(retryAfterSeconds: 30)) {
      _ = try await coordinator.resolve(context: ctx, episodeBinding: nil, seriesBinding: nil)
    }
    #expect(await provider.matchCalls.count == 1)
  }

  @Test @MainActor func storePersistsUpdatesAndDeletesDanmakuBindings() throws {
    let schema = PersistenceStore.schema
    let config = ModelConfiguration("DanmakuStoreTest-\(UUID().uuidString)", schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [config])
    let store = TheaterStore(modelContext: container.mainContext, vault: CredentialVault())

    let epKey = "tmdb:tv:1399:s2:e1"
    let seriesKey = "series:tmdb:tv:1399:s2"
    try store.upsertDanmakuBinding(
      DanmakuBinding(
        bindingKey: epKey,
        scope: .episode,
        canonicalKey: "tmdb:tv:1399",
        animeID: 2125916,
        animeTitle: "庆余年 第二季",
        episodeID: 10076,
        episodeTitle: "第1集",
        sourceTag: "tencent",
        timeOffsetSeconds: 0,
        isManualOverride: true
      )
    )
    try store.upsertDanmakuBinding(
      DanmakuBinding(
        bindingKey: seriesKey,
        scope: .series,
        canonicalKey: "tmdb:tv:1399",
        animeID: 2125916,
        animeTitle: "庆余年 第二季",
        episodeNumberOffset: 0,
        isManualOverride: true
      )
    )

    try store.updateDanmakuTimeOffset(forKey: epKey, offsetSeconds: -1.5)
    let loaded = try store.danmakuBinding(forKey: epKey)
    #expect(loaded?.episodeID == 10076)
    #expect(loaded?.timeOffsetSeconds == -1.5)
    #expect(loaded?.isManualOverride == true)

    try store.deleteDanmakuBindings(forCanonicalKey: "tmdb:tv:1399")
    #expect(try store.danmakuBinding(forKey: epKey) == nil)
    #expect(try store.danmakuBinding(forKey: seriesKey) == nil)
  }

  @Test @MainActor func sessionControllerDefaultsOffAndMakesZeroRequestsWhenDisabled() async throws {
    let suiteName = "DanmakuDisabledTest-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let appearance = DanmakuAppearanceStore(defaults: defaults)
    #expect(appearance.isEnabled == false)

    let provider = MockDanmakuProvider()
    let coordinator = DanmakuCoordinator(provider: provider)
    let schema = PersistenceStore.schema
    let config = ModelConfiguration("DanmakuCtrlTest-\(UUID().uuidString)", schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [config])
    let store = TheaterStore(modelContext: container.mainContext, vault: CredentialVault())

    let controller = DanmakuSessionController(
      coordinator: coordinator,
      store: store,
      appearanceStore: appearance
    )
    controller.attachContext(sampleTVContext(), currentTime: 0, isPlaying: true, rate: 1.0)
    try await Task.sleep(for: .milliseconds(50))
    #expect(await provider.matchCalls.isEmpty)
    #expect(await provider.searchCalls.isEmpty)
    #expect(appearance.isEnabled == false)
  }
}
