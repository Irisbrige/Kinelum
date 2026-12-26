import Foundation
@testable import OlyTheater
import SwiftData
import Testing

@Suite(.serialized)
@MainActor
struct TheaterStoreTests {
  private struct Harness {
    let store: TheaterStore
    let container: ModelContainer
  }

  private func makeStore() throws -> Harness {
    let container = try PersistenceStore.makeContainer(
      inMemory: true,
      name: "OlyTheaterTests-\(UUID().uuidString)"
    )
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let store = TheaterStore(modelContext: container.mainContext, vault: vault)
    return Harness(store: store, container: container)
  }

  @Test func savesSourcesWithEncryptedSecretsAndOrdersByPriority() async throws {
    let harness = try makeStore()
    let store = harness.store
    let embyA = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Secondary Emby",
      baseURL: try #require(URL(string: "https://emby-b.example.com")),
      isEnabled: true,
      priority: 2,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: ["lib-1"]
    )
    let embyB = MediaSourceConfig(
      id: UUID(),
      kind: .emby,
      displayName: "Primary Emby",
      baseURL: try #require(URL(string: "https://emby-a.example.com")),
      isEnabled: true,
      priority: 1,
      syncWatchProgress: true,
      enablePlayableIndex: true,
      includedLibraryIDs: []
    )

    try await store.saveSource(config: embyA, secret: MediaSourceSecret(accessToken: "token-b"))
    try await store.saveSource(config: embyB, secret: MediaSourceSecret(accessToken: "token-a", userID: "u1"))

    let sources = try store.fetchSources()
    #expect(sources.map(\.displayName) == ["Primary Emby", "Secondary Emby"])

    let secretA = try await store.loadSecret(for: embyB.id)
    #expect(secretA?.accessToken == "token-a")
    #expect(secretA?.userID == "u1")

    try store.deleteSource(id: embyA.id)
    #expect(try store.fetchSources().count == 1)
  }

  @Test func crossSourceUnifiedWatchProgressAndWatchedThreshold() throws {
    let harness = try makeStore()
    let store = harness.store
    let movieID = CanonicalMediaID(kind: .movie, tmdbID: 693134)
    let sourceA = UUID()
    let sourceB = UUID()

    // 在 Emby A 观看到 40%
    let p1 = try store.upsertProgress(
      canonicalID: movieID,
      positionSeconds: 4000,
      durationSeconds: 10000,
      sourceID: sourceA
    )
    #expect(!p1.isWatched)
    #expect(p1.positionSeconds == 4000)
    #expect(p1.lastSourceID == sourceA)

    // 切到 Emby B 继续看到 92%，触发已看并归零断点
    let p2 = try store.upsertProgress(
      canonicalID: movieID,
      positionSeconds: 9200,
      durationSeconds: 10000,
      sourceID: sourceB
    )
    #expect(p2.isWatched)
    #expect(p2.positionSeconds == 0)
    #expect(p2.lastSourceID == sourceB)

    // 已看影片不再出现在继续观看列表
    #expect(try store.continueWatchingItems().isEmpty)
  }

  @Test func episodeProgressKeysAndPlayableIndexAreIsolated() throws {
    let harness = try makeStore()
    let store = harness.store
    let showID = CanonicalMediaID(kind: .tv, tmdbID: 1399)
    let sourceID = UUID()

    _ = try store.upsertProgress(
      canonicalID: showID,
      season: 1,
      episode: 1,
      positionSeconds: 600,
      durationSeconds: 3000,
      sourceID: sourceID
    )
    _ = try store.upsertProgress(
      canonicalID: showID,
      season: 1,
      episode: 2,
      positionSeconds: 1200,
      durationSeconds: 3000,
      sourceID: sourceID
    )

    let ep1 = try store.progress(for: showID, season: 1, episode: 1)
    let ep2 = try store.progress(for: showID, season: 1, episode: 2)
    #expect(ep1?.positionSeconds == 600)
    #expect(ep2?.positionSeconds == 1200)

    try store.replacePlayableIndex(for: sourceID, canonicalKeys: [showID.storageKey])
    #expect(try store.playableSourceIDs(for: showID) == [sourceID])

    let summary = try store.fetchPlayableIndexSummary(for: [sourceID])
    #expect(summary.keys == [showID.storageKey])
    #expect(summary.countsBySource[sourceID] == 1)

    try store.clearPlayableIndex(for: sourceID)
    #expect(try store.playableSourceIDs(for: showID).isEmpty)
  }

  @Test func updatesLastConnectedTimestampAndPreservesConfigIDOnEdit() async throws {
    let harness = try makeStore()
    let store = harness.store
    let id = UUID()
    let initial = MediaSourceConfig(
      id: id,
      kind: .emby,
      displayName: "Initial",
      baseURL: try #require(URL(string: "https://emby.example.com")),
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: false,
      includedLibraryIDs: []
    )
    try await store.saveSource(config: initial, secret: MediaSourceSecret(accessToken: "t1"))

    let connectedAt = Date(timeIntervalSince1970: 1_750_000_000)
    try store.updateSourceLastConnected(id: id, date: connectedAt)
    let fetched = try store.fetchSources().first
    #expect(fetched?.id == id)
    #expect(fetched?.lastConnectedAt == connectedAt)

    // 编辑配置保留同一 UUID，并更新媒体库白名单与可播索引开关
    let edited = MediaSourceConfig(
      id: id,
      kind: .emby,
      displayName: "Renamed NAS",
      baseURL: initial.baseURL,
      isEnabled: true,
      priority: 0,
      syncWatchProgress: true,
      enablePlayableIndex: true,
      includedLibraryIDs: ["lib-1", "lib-2"],
      lastConnectedAt: connectedAt
    )
    try await store.saveSource(config: edited, secret: MediaSourceSecret(accessToken: "t2"))
    let afterEdit = try store.fetchSources()
    #expect(afterEdit.count == 1)
    #expect(afterEdit[0].displayName == "Renamed NAS")
    #expect(afterEdit[0].includedLibraryIDs == ["lib-1", "lib-2"])
    #expect(afterEdit[0].enablePlayableIndex == true)
  }

  @Test func watchlistLegacyFavoriteMigrationHistoryAndMarkUnwatchedWork() throws {
    let harness = try makeStore()
    let store = harness.store
    let dune = CanonicalMediaID(kind: .movie, tmdbID: 693134)
    let got = CanonicalMediaID(kind: .tv, tmdbID: 1399)

    // 片单增删
    _ = try store.setWatchlist(true, for: dune, titleSnapshot: "Dune: Part Two")
    #expect(try store.fetchWatchlistOnly().map(\.canonicalID) == [dune])

    // 历史 isFavorite 记录迁移并入片单并清零旧标记
    let legacyFavorite = WatchlistRecord(
      canonicalID: got,
      titleSnapshot: "Game of Thrones",
      isFavorite: true,
      isInWatchlist: false
    )
    harness.container.mainContext.insert(legacyFavorite)
    try harness.container.mainContext.save()

    try store.migrateLegacyFavoritesIntoWatchlist()
    #expect(Set(try store.fetchWatchlistOnly().map(\.canonicalID)) == Set([dune, got]))
    #expect(legacyFavorite.isFavorite == false)
    #expect(legacyFavorite.isInWatchlist == true)

    _ = try store.setWatchlist(false, for: dune, titleSnapshot: "Dune: Part Two")
    #expect(try store.fetchWatchlistOnly().map(\.canonicalID) == [got])

    // 观看历史按 lastPlayedAt 倒序返回，且 markUnwatched 清除已看与断点
    let t1 = Date(timeIntervalSince1970: 1_750_000_000)
    let t2 = Date(timeIntervalSince1970: 1_750_010_000)
    _ = try store.markWatched(canonicalID: dune, titleSnapshot: "Dune: Part Two", playedAt: t1)
    _ = try store.upsertProgress(
      canonicalID: got,
      season: 1,
      episode: 1,
      positionSeconds: 1200,
      durationSeconds: 3600,
      sourceID: nil,
      titleSnapshot: "Game of Thrones",
      playedAt: t2
    )

    let history = try store.fetchWatchHistory(limit: 20)
    #expect(history.count == 2)
    #expect(history[0].canonicalID == got)
    #expect(history[1].canonicalID == dune)

    try store.markUnwatched(canonicalID: dune)
    let duneProgress = try store.progress(for: dune)
    #expect(duneProgress?.isWatched == false)
    #expect(duneProgress?.positionSeconds == 0)
    #expect(try store.fetchWatchHistory(limit: 20).map(\.canonicalID) == [got])
  }

  @Test func searchHistoryStoreDeduplicatesReordersAndCapsAtMaxItems() throws {
    let suiteName = "com.irisbrige.OlyTheater.SearchHistoryTest.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let history = SearchHistoryStore(defaults: defaults, storageKey: "test-history", maxItems: 3)
    #expect(history.load().isEmpty)

    _ = history.record("Dune")
    _ = history.record("Inception")
    _ = history.record("Interstellar")
    #expect(history.load() == ["Interstellar", "Inception", "Dune"])

    // 忽略大小写去重并置顶
    _ = history.record("  dune ")
    #expect(history.load() == ["dune", "Interstellar", "Inception"])

    // 超出上限淘汰最旧项
    _ = history.record("Arrival")
    #expect(history.load() == ["Arrival", "dune", "Interstellar"])

    // 单条删除与全部清空
    _ = history.remove("DUNE")
    #expect(history.load() == ["Arrival", "Interstellar"])

    _ = history.clear()
    #expect(history.load().isEmpty)
  }
}
