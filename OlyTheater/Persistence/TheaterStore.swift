import Foundation
import SwiftData

@MainActor
final class TheaterStore {
  private let modelContext: ModelContext
  private let vault: CredentialVault

  init(modelContext: ModelContext, vault: CredentialVault) {
    self.modelContext = modelContext
    self.vault = vault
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
        encryptedSecretBlob: encrypted
      )
      modelContext.insert(record)
    }
    try modelContext.save()
    return config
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
      predicate: #Predicate { !$0.isWatched && $0.positionSeconds > 0 },
      sortBy: [SortDescriptor(\WatchProgressRecord.lastPlayedAt, order: .reverse)]
    )
    descriptor.fetchLimit = limit
    return try modelContext.fetch(descriptor).map { $0.toValue() }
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
    let descriptor = FetchDescriptor<WatchlistRecord>(
      predicate: #Predicate { $0.isInWatchlist || $0.isFavorite },
      sortBy: [SortDescriptor(\WatchlistRecord.updatedAt, order: .reverse)]
    )
    return try modelContext.fetch(descriptor).map { $0.toValue() }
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
}
