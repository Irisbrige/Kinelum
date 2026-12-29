import Foundation
import SwiftData

@MainActor
final class TheaterStore {
  private let modelContext: ModelContext
  private let vault: CredentialVault

  init(modelContext: ModelContext, vault: CredentialVault) {
    self.modelContext = modelContext
    self.vault = vault
    try? migrateLegacyFavoritesIntoWatchlist()
  }

  // MARK: - Media Sources

  func fetchSources() throws -> [MediaSourceConfig] {
    let descriptor = FetchDescriptor<MediaSourceRecord>(
      sortBy: [
        SortDescriptor(\MediaSourceRecord.priority, order: .forward),
        SortDescriptor(\MediaSourceRecord.createdAt, order: .forward),
      ]
    )
    return try modelContext.fetch(descriptor).compactMap { $0.toConfig() }
  }

  func fetchEnabledSources() throws -> [MediaSourceConfig] {
    try fetchSources().filter(\.isEnabled)
  }

  @discardableResult
  func saveSource(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> MediaSourceConfig {
    let encrypted = try await vault.seal(secret)
    if let existing = try sourceRecord(id: config.id) {
      existing.kindRaw = config.kind.rawValue
      existing.displayName = config.displayName
      existing.baseURLString = config.baseURL.absoluteString
      existing.isEnabled = config.isEnabled
      existing.priority = config.priority
      existing.syncWatchProgress = config.syncWatchProgress
      existing.enablePlayableIndex = config.enablePlayableIndex
      existing.includedLibraryIDs = config.includedLibraryIDs
      existing.encryptedSecretBlob = encrypted
      if let lastConnectedAt = config.lastConnectedAt {
        existing.lastConnectedAt = lastConnectedAt
      }
    } else {
      let record = MediaSourceRecord(
        id: config.id,
        kind: config.kind,
        displayName: config.displayName,
        baseURLString: config.baseURL.absoluteString,
        isEnabled: config.isEnabled,
        priority: config.priority,
        syncWatchProgress: config.syncWatchProgress,
        enablePlayableIndex: config.enablePlayableIndex,
        includedLibraryIDs: config.includedLibraryIDs,
        encryptedSecretBlob: encrypted,
        lastConnectedAt: config.lastConnectedAt
      )
      modelContext.insert(record)
    }
    try modelContext.save()
    return config
  }

  func updateSourceLastConnected(id: UUID, date: Date = .now) throws {
    guard let record = try sourceRecord(id: id) else { return }
    record.lastConnectedAt = date
    try modelContext.save()
  }

  func loadSecret(for sourceID: UUID) async throws -> MediaSourceSecret? {
    guard let record = try sourceRecord(id: sourceID) else { return nil }
    return try await vault.open(record.encryptedSecretBlob)
  }

  func deleteSource(id: UUID) throws {
    if let record = try sourceRecord(id: id) {
      modelContext.delete(record)
    }
    // 同步清理该源的可播索引
    let targetID = id
    let indexDescriptor = FetchDescriptor<SourcePlayableIndexRecord>(
      predicate: #Predicate { $0.sourceID == targetID }
    )
    for idx in try modelContext.fetch(indexDescriptor) {
      modelContext.delete(idx)
    }
    try modelContext.save()
  }

  private func sourceRecord(id: UUID) throws -> MediaSourceRecord? {
    let targetID = id
    var descriptor = FetchDescriptor<MediaSourceRecord>(
      predicate: #Predicate { $0.id == targetID }
    )
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first
  }

  // MARK: - Watch Progress (Cross-Source Unified)

  func progress(
    for canonicalID: CanonicalMediaID,
    season: Int? = nil,
    episode: Int? = nil
  ) throws -> WatchProgress? {
    let key = canonicalID.progressKey(season: season, episode: episode)
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.progressKey == key }
    )
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first?.toValue()
  }

  func allProgress(for canonicalID: CanonicalMediaID) throws -> [WatchProgress] {
    let key = canonicalID.storageKey
    let descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.canonicalKey == key },
      sortBy: [SortDescriptor(\WatchProgressRecord.lastPlayedAt, order: .reverse)]
    )
    return try modelContext.fetch(descriptor).map { $0.toValue() }
  }

  @discardableResult
  func upsertProgress(
    canonicalID: CanonicalMediaID,
    season: Int? = nil,
    episode: Int? = nil,
    positionSeconds: TimeInterval,
    durationSeconds: TimeInterval,
    sourceID: UUID?,
    titleSnapshot: String? = nil,
    episodeTitleSnapshot: String? = nil,
    backdropPathSnapshot: String? = nil,
    posterPathSnapshot: String? = nil,
    watchedThreshold: Double = 0.90,
    playedAt: Date = .now
  ) throws -> WatchProgress {
    let clampedPosition = max(positionSeconds, 0)
    let clampedDuration = max(durationSeconds, 0)
    let reachedEnd = clampedDuration > 0 && (clampedPosition / clampedDuration) >= watchedThreshold

    let key = canonicalID.progressKey(season: season, episode: episode)
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.progressKey == key }
    )
    descriptor.fetchLimit = 1

    let record: WatchProgressRecord
    if let existing = try modelContext.fetch(descriptor).first {
      existing.positionSeconds = reachedEnd ? 0 : clampedPosition
      if clampedDuration > 0 {
        existing.durationSeconds = clampedDuration
      }
      if reachedEnd {
        existing.isWatched = true
      }
      existing.isDismissedFromContinueWatching = false
      if let sourceID {
        existing.lastSourceID = sourceID
      }
      if let titleSnapshot, !titleSnapshot.isEmpty {
        existing.titleSnapshot = titleSnapshot
      }
      if let episodeTitleSnapshot, !episodeTitleSnapshot.isEmpty {
        existing.episodeTitleSnapshot = episodeTitleSnapshot
      }
      if let backdropPathSnapshot, !backdropPathSnapshot.isEmpty {
        existing.backdropPathSnapshot = backdropPathSnapshot
      }
      if let posterPathSnapshot, !posterPathSnapshot.isEmpty {
        existing.posterPathSnapshot = posterPathSnapshot
      }
      existing.lastPlayedAt = playedAt
      existing.updatedAt = .now
      record = existing
    } else {
      let created = WatchProgressRecord(
        canonicalID: canonicalID,
        seasonNumber: season,
        episodeNumber: episode,
        positionSeconds: reachedEnd ? 0 : clampedPosition,
        durationSeconds: clampedDuration,
        isWatched: reachedEnd,
        lastSourceID: sourceID,
        titleSnapshot: titleSnapshot,
        episodeTitleSnapshot: episodeTitleSnapshot,
        backdropPathSnapshot: backdropPathSnapshot,
        posterPathSnapshot: posterPathSnapshot,
        lastPlayedAt: playedAt
      )
      modelContext.insert(created)
      record = created
    }
    try modelContext.save()
    return record.toValue()
  }

  func continueWatchingItems(limit: Int = 30) throws -> [WatchProgress] {
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { !$0.isWatched && !$0.isDismissedFromContinueWatching && $0.positionSeconds > 0 },
      sortBy: [SortDescriptor(\WatchProgressRecord.lastPlayedAt, order: .reverse)]
    )
    descriptor.fetchLimit = limit
    return try modelContext.fetch(descriptor).map { $0.toValue() }
  }

  /// 返回最近播放过的全部进度记录（用于 Continue Watching 推导 Up Next 与过滤已移出项）
  func recentProgressRecords(limit: Int = 100) throws -> [WatchProgress] {
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      sortBy: [SortDescriptor(\WatchProgressRecord.lastPlayedAt, order: .reverse)]
    )
    descriptor.fetchLimit = limit
    return try modelContext.fetch(descriptor).map { $0.toValue() }
  }

  func dismissedProgressKeys() throws -> Set<String> {
    let descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.isDismissedFromContinueWatching }
    )
    return Set(try modelContext.fetch(descriptor).map(\.progressKey))
  }

  @discardableResult
  func markWatched(
    canonicalID: CanonicalMediaID,
    season: Int? = nil,
    episode: Int? = nil,
    sourceID: UUID? = nil,
    titleSnapshot: String? = nil,
    episodeTitleSnapshot: String? = nil,
    backdropPathSnapshot: String? = nil,
    posterPathSnapshot: String? = nil,
    playedAt: Date = .now
  ) throws -> WatchProgress {
    let key = canonicalID.progressKey(season: season, episode: episode)
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.progressKey == key }
    )
    descriptor.fetchLimit = 1

    let record: WatchProgressRecord
    if let existing = try modelContext.fetch(descriptor).first {
      existing.positionSeconds = 0
      existing.isWatched = true
      existing.isDismissedFromContinueWatching = false
      if let sourceID { existing.lastSourceID = sourceID }
      if let titleSnapshot, !titleSnapshot.isEmpty { existing.titleSnapshot = titleSnapshot }
      if let episodeTitleSnapshot, !episodeTitleSnapshot.isEmpty { existing.episodeTitleSnapshot = episodeTitleSnapshot }
      if let backdropPathSnapshot, !backdropPathSnapshot.isEmpty { existing.backdropPathSnapshot = backdropPathSnapshot }
      if let posterPathSnapshot, !posterPathSnapshot.isEmpty { existing.posterPathSnapshot = posterPathSnapshot }
      existing.lastPlayedAt = playedAt
      existing.updatedAt = .now
      record = existing
    } else {
      let created = WatchProgressRecord(
        canonicalID: canonicalID,
        seasonNumber: season,
        episodeNumber: episode,
        positionSeconds: 0,
        durationSeconds: 0,
        isWatched: true,
        isDismissedFromContinueWatching: false,
        lastSourceID: sourceID,
        titleSnapshot: titleSnapshot,
        episodeTitleSnapshot: episodeTitleSnapshot,
        backdropPathSnapshot: backdropPathSnapshot,
        posterPathSnapshot: posterPathSnapshot,
        lastPlayedAt: playedAt
      )
      modelContext.insert(created)
      record = created
    }
    try modelContext.save()
    return record.toValue()
  }

  func markUnwatched(
    canonicalID: CanonicalMediaID,
    season: Int? = nil,
    episode: Int? = nil
  ) throws {
    let key = canonicalID.progressKey(season: season, episode: episode)
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.progressKey == key }
    )
    descriptor.fetchLimit = 1
    if let existing = try modelContext.fetch(descriptor).first {
      existing.isWatched = false
      existing.positionSeconds = 0
      existing.isDismissedFromContinueWatching = false
      existing.updatedAt = .now
      try modelContext.save()
    }
  }

  func fetchWatchHistory(limit: Int = 60) throws -> [WatchProgress] {
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.isWatched || $0.positionSeconds > 5 },
      sortBy: [SortDescriptor(\WatchProgressRecord.lastPlayedAt, order: .reverse)]
    )
    descriptor.fetchLimit = limit
    return try modelContext.fetch(descriptor).map { $0.toValue() }
  }

  func dismissFromContinueWatching(
    canonicalID: CanonicalMediaID,
    season: Int? = nil,
    episode: Int? = nil
  ) throws {
    let key = canonicalID.progressKey(season: season, episode: episode)
    var descriptor = FetchDescriptor<WatchProgressRecord>(
      predicate: #Predicate { $0.progressKey == key }
    )
    descriptor.fetchLimit = 1
    if let existing = try modelContext.fetch(descriptor).first {
      existing.isDismissedFromContinueWatching = true
      existing.updatedAt = .now
    } else {
      let created = WatchProgressRecord(
        canonicalID: canonicalID,
        seasonNumber: season,
        episodeNumber: episode,
        positionSeconds: 0,
        durationSeconds: 0,
        isWatched: false,
        isDismissedFromContinueWatching: true
      )
      modelContext.insert(created)
    }

    // 若为剧集 Up Next 占位卡片，需同时屏蔽其上一集已看记录，避免刷新时再次推入同一集
    if canonicalID.kind == .tv, let season, let episode {
      let seriesKey = canonicalID.storageKey
      let allSeriesDescriptor = FetchDescriptor<WatchProgressRecord>(
        predicate: #Predicate { $0.canonicalKey == seriesKey }
      )
      for item in try modelContext.fetch(allSeriesDescriptor) {
        let isSameOrPrevious =
          (item.seasonNumber == season && item.episodeNumber == episode)
          || (item.isWatched && item.seasonNumber == season && item.episodeNumber == episode - 1)
          || (item.isWatched && episode == 1 && (item.seasonNumber ?? 0) == season - 1)
        if isSameOrPrevious {
          item.isDismissedFromContinueWatching = true
          item.updatedAt = .now
        }
      }
    }

    try modelContext.save()
  }

  // MARK: - Watchlist & Preferred Source

  func watchlistEntry(for canonicalID: CanonicalMediaID) throws -> WatchlistEntry? {
    let key = canonicalID.storageKey
    var descriptor = FetchDescriptor<WatchlistRecord>(
      predicate: #Predicate { $0.canonicalKey == key }
    )
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first?.toValue()
  }

  @discardableResult
  func setWatchlist(
    _ inWatchlist: Bool,
    for canonicalID: CanonicalMediaID,
    titleSnapshot: String,
    posterPathSnapshot: String? = nil
  ) throws -> WatchlistEntry {
    let key = canonicalID.storageKey
    var descriptor = FetchDescriptor<WatchlistRecord>(
      predicate: #Predicate { $0.canonicalKey == key }
    )
    descriptor.fetchLimit = 1

    let record: WatchlistRecord
    if let existing = try modelContext.fetch(descriptor).first {
      existing.isInWatchlist = inWatchlist
      existing.titleSnapshot = titleSnapshot
      existing.posterPathSnapshot = posterPathSnapshot
      existing.updatedAt = .now
      record = existing
    } else {
      let created = WatchlistRecord(
        canonicalID: canonicalID,
        titleSnapshot: titleSnapshot,
        posterPathSnapshot: posterPathSnapshot,
        isInWatchlist: inWatchlist
      )
      modelContext.insert(created)
      record = created
    }
    try modelContext.save()
    return record.toValue()
  }

  func fetchWatchlistItems() throws -> [WatchlistEntry] {
    try fetchWatchlistOnly()
  }

  func fetchWatchlistOnly() throws -> [WatchlistEntry] {
    let descriptor = FetchDescriptor<WatchlistRecord>(
      predicate: #Predicate { $0.isInWatchlist },
      sortBy: [SortDescriptor(\WatchlistRecord.updatedAt, order: .reverse)]
    )
    return try modelContext.fetch(descriptor).map { $0.toValue() }
  }

  /// 将历史“喜爱”记录一次性并入片单，避免合并功能后丢失旧数据
  func migrateLegacyFavoritesIntoWatchlist() throws {
    let descriptor = FetchDescriptor<WatchlistRecord>(
      predicate: #Predicate { $0.isFavorite }
    )
    let legacyRecords = try modelContext.fetch(descriptor)
    guard !legacyRecords.isEmpty else { return }
    for record in legacyRecords {
      record.isInWatchlist = true
      record.isFavorite = false
    }
    try modelContext.save()
  }

  @discardableResult
  func setPreferredSource(
    _ sourceID: UUID?,
    for canonicalID: CanonicalMediaID,
    titleSnapshot: String,
    posterPathSnapshot: String? = nil
  ) throws -> WatchlistEntry {
    let key = canonicalID.storageKey
    var descriptor = FetchDescriptor<WatchlistRecord>(
      predicate: #Predicate { $0.canonicalKey == key }
    )
    descriptor.fetchLimit = 1

    let record: WatchlistRecord
    if let existing = try modelContext.fetch(descriptor).first {
      existing.preferredSourceID = sourceID
      existing.updatedAt = .now
      record = existing
    } else {
      let created = WatchlistRecord(
        canonicalID: canonicalID,
        titleSnapshot: titleSnapshot,
        posterPathSnapshot: posterPathSnapshot,
        preferredSourceID: sourceID
      )
      modelContext.insert(created)
      record = created
    }
    try modelContext.save()
    return record.toValue()
  }

  /// 更新本片/本剧的音轨与字幕语言偏好（传入 nil 表示不修改该项；清空字幕偏好请配合 subtitlesDisabled）
  @discardableResult
  func setTrackPreferences(
    audioLanguage: String?? = nil,
    subtitleLanguage: String?? = nil,
    secondarySubtitleLanguage: String?? = nil,
    subtitlesDisabled: Bool? = nil,
    for canonicalID: CanonicalMediaID,
    titleSnapshot: String,
    posterPathSnapshot: String? = nil
  ) throws -> WatchlistEntry {
    let key = canonicalID.storageKey
    var descriptor = FetchDescriptor<WatchlistRecord>(
      predicate: #Predicate { $0.canonicalKey == key }
    )
    descriptor.fetchLimit = 1

    let record: WatchlistRecord
    if let existing = try modelContext.fetch(descriptor).first {
      if let audioLanguage { existing.preferredAudioLanguage = audioLanguage }
      if let subtitleLanguage { existing.preferredSubtitleLanguage = subtitleLanguage }
      if let secondarySubtitleLanguage { existing.preferredSecondarySubtitleLanguage = secondarySubtitleLanguage }
      if let subtitlesDisabled { existing.prefersSubtitlesDisabled = subtitlesDisabled }
      existing.updatedAt = .now
      record = existing
    } else {
      let created = WatchlistRecord(
        canonicalID: canonicalID,
        titleSnapshot: titleSnapshot,
        posterPathSnapshot: posterPathSnapshot,
        preferredAudioLanguage: audioLanguage ?? nil,
        preferredSubtitleLanguage: subtitleLanguage ?? nil,
        preferredSecondarySubtitleLanguage: secondarySubtitleLanguage ?? nil,
        prefersSubtitlesDisabled: subtitlesDisabled ?? false
      )
      modelContext.insert(created)
      record = created
    }
    try modelContext.save()
    return record.toValue()
  }

  // MARK: - Optional Playable Index

  func replacePlayableIndex(for sourceID: UUID, canonicalKeys: Set<String>) throws {
    let targetID = sourceID
    let descriptor = FetchDescriptor<SourcePlayableIndexRecord>(
      predicate: #Predicate { $0.sourceID == targetID }
    )
    for existing in try modelContext.fetch(descriptor) {
      modelContext.delete(existing)
    }
    for key in canonicalKeys {
      modelContext.insert(SourcePlayableIndexRecord(sourceID: sourceID, canonicalKey: key))
    }
    try modelContext.save()
  }

  func playableSourceIDs(for canonicalID: CanonicalMediaID) throws -> Set<UUID> {
    let key = canonicalID.storageKey
    let descriptor = FetchDescriptor<SourcePlayableIndexRecord>(
      predicate: #Predicate { $0.canonicalKey == key }
    )
    return Set(try modelContext.fetch(descriptor).map(\.sourceID))
  }

  /// 批量查询指定播放源集合下的全部已索引 canonicalKey 与单源条目数（供 AppContainer 内存 O(1) 缓存）
  func fetchPlayableIndexSummary(for sourceIDs: Set<UUID>) throws -> (keys: Set<String>, countsBySource: [UUID: Int]) {
    guard !sourceIDs.isEmpty else { return ([], [:]) }
    let descriptor = FetchDescriptor<SourcePlayableIndexRecord>()
    let records = try modelContext.fetch(descriptor)
    var keys = Set<String>()
    var counts: [UUID: Int] = [:]
    for record in records where sourceIDs.contains(record.sourceID) {
      keys.insert(record.canonicalKey)
      counts[record.sourceID, default: 0] += 1
    }
    return (keys, counts)
  }

  func clearPlayableIndex(for sourceID: UUID) throws {
    let targetID = sourceID
    let descriptor = FetchDescriptor<SourcePlayableIndexRecord>(
      predicate: #Predicate { $0.sourceID == targetID }
    )
    for existing in try modelContext.fetch(descriptor) {
      modelContext.delete(existing)
    }
    try modelContext.save()
  }

  // MARK: - Danmaku Bindings

  func danmakuBinding(forKey key: String) throws -> DanmakuBinding? {
    let targetKey = key
    var descriptor = FetchDescriptor<DanmakuBindingRecord>(
      predicate: #Predicate { $0.bindingKey == targetKey }
    )
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first?.toValue()
  }

  func upsertDanmakuBinding(_ binding: DanmakuBinding) throws {
    let targetKey = binding.bindingKey
    var descriptor = FetchDescriptor<DanmakuBindingRecord>(
      predicate: #Predicate { $0.bindingKey == targetKey }
    )
    descriptor.fetchLimit = 1

    if let existing = try modelContext.fetch(descriptor).first {
      existing.scopeRaw = binding.scope.rawValue
      existing.canonicalKey = binding.canonicalKey
      existing.animeID = binding.animeID
      existing.animeTitle = binding.animeTitle
      existing.episodeID = binding.episodeID
      existing.episodeTitle = binding.episodeTitle
      existing.sourceTag = binding.sourceTag
      existing.timeOffsetSeconds = binding.timeOffsetSeconds
      existing.episodeNumberOffset = binding.episodeNumberOffset
      existing.isManualOverride = binding.isManualOverride
      existing.updatedAt = .now
    } else {
      let record = DanmakuBindingRecord(
        bindingKey: binding.bindingKey,
        scope: binding.scope,
        canonicalKey: binding.canonicalKey,
        animeID: binding.animeID,
        animeTitle: binding.animeTitle,
        episodeID: binding.episodeID,
        episodeTitle: binding.episodeTitle,
        sourceTag: binding.sourceTag,
        timeOffsetSeconds: binding.timeOffsetSeconds,
        episodeNumberOffset: binding.episodeNumberOffset,
        isManualOverride: binding.isManualOverride,
        updatedAt: binding.updatedAt
      )
      modelContext.insert(record)
    }
    try modelContext.save()
  }

  func updateDanmakuTimeOffset(forKey key: String, offsetSeconds: Double) throws {
    let targetKey = key
    var descriptor = FetchDescriptor<DanmakuBindingRecord>(
      predicate: #Predicate { $0.bindingKey == targetKey }
    )
    descriptor.fetchLimit = 1
    guard let existing = try modelContext.fetch(descriptor).first else { return }
    existing.timeOffsetSeconds = offsetSeconds
    existing.updatedAt = .now
    try modelContext.save()
  }

  func deleteDanmakuBinding(forKey key: String) throws {
    let targetKey = key
    let descriptor = FetchDescriptor<DanmakuBindingRecord>(
      predicate: #Predicate { $0.bindingKey == targetKey }
    )
    for existing in try modelContext.fetch(descriptor) {
      modelContext.delete(existing)
    }
    try modelContext.save()
  }

  func deleteDanmakuBindings(forCanonicalKey key: String) throws {
    let targetKey: String? = key
    let descriptor = FetchDescriptor<DanmakuBindingRecord>(
      predicate: #Predicate { $0.canonicalKey == targetKey }
    )
    for existing in try modelContext.fetch(descriptor) {
      modelContext.delete(existing)
    }
    try modelContext.save()
  }
}
