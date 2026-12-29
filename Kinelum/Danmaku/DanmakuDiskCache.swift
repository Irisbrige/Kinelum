import CryptoKit
import Foundation

private nonisolated struct DanmakuCacheEnvelope: Codable, Sendable {
  let storedAt: Date
  let ttlSeconds: TimeInterval
  let payload: Data
}

nonisolated struct DanmakuDiskCacheEntry: Sendable {
  let data: Data
  let isFresh: Bool
  let isUsableStale: Bool
}

/// 独立弹幕磁盘缓存（Caches/Kinelum/DanmakuCache，100 MB LRU，绝不挤占 50 MB 目录离线缓存）
actor DanmakuDiskCache {
  static let defaultMaxBytes: Int64 = 100 * 1024 * 1024
  static let maxSingleEntryBytes: Int = 16 * 1024 * 1024
  static let defaultStaleMaxAgeSeconds: TimeInterval = 7 * 86_400

  private let directory: URL?
  private let maxBytes: Int64
  private let maxEntryBytes: Int
  private let staleMaxAgeSeconds: TimeInterval
  private var writesSincePrune = 0
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()

  init(
    directory: URL? = nil,
    enableDiskCache: Bool = true,
    maxBytes: Int64 = DanmakuDiskCache.defaultMaxBytes,
    maxEntryBytes: Int = DanmakuDiskCache.maxSingleEntryBytes,
    staleMaxAgeSeconds: TimeInterval = DanmakuDiskCache.defaultStaleMaxAgeSeconds
  ) {
    self.maxBytes = maxBytes
    self.maxEntryBytes = maxEntryBytes
    self.staleMaxAgeSeconds = staleMaxAgeSeconds

    if enableDiskCache {
      if let directory {
        self.directory = directory
      } else if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
        self.directory = nil
      } else {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
          ?? FileManager.default.temporaryDirectory
        self.directory = base.appendingPathComponent("Kinelum/DanmakuCache", isDirectory: true)
      }
      if let dir = self.directory {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      }
    } else {
      self.directory = nil
    }
  }

  func read(key: String, now: Date = .now) -> DanmakuDiskCacheEntry? {
    guard let url = fileURL(for: key),
          let raw = try? Data(contentsOf: url),
          let envelope = try? decoder.decode(DanmakuCacheEnvelope.self, from: raw)
    else { return nil }

    let age = now.timeIntervalSince(envelope.storedAt)
    let isFresh = age <= envelope.ttlSeconds
    let isUsableStale = age <= staleMaxAgeSeconds
    guard isFresh || isUsableStale else {
      try? FileManager.default.removeItem(at: url)
      return nil
    }
    try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    return DanmakuDiskCacheEntry(data: envelope.payload, isFresh: isFresh, isUsableStale: isUsableStale)
  }

  @discardableResult
  func write(key: String, data: Data, ttlSeconds: TimeInterval, now: Date = .now) -> Bool {
    guard ttlSeconds > 0,
          data.count <= maxEntryBytes,
          let url = fileURL(for: key)
    else { return false }
    let envelope = DanmakuCacheEnvelope(storedAt: now, ttlSeconds: ttlSeconds, payload: data)
    guard let encoded = try? encoder.encode(envelope) else { return false }
    do {
      try encoded.write(to: url, options: .atomic)
      try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    } catch {
      return false
    }
    writesSincePrune += 1
    if writesSincePrune >= 8 {
      writesSincePrune = 0
      pruneIfNeeded()
    }
    return true
  }

  func forcePrune() {
    pruneIfNeeded()
  }

  func diskSizeBytes() -> Int64 {
    guard let dir = directory else { return 0 }
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: [.fileSizeKey],
      options: [.skipsHiddenFiles]
    ) else { return 0 }
    var total: Int64 = 0
    for url in urls {
      if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        total += Int64(size)
      }
    }
    return total
  }

  func clear() {
    guard let dir = directory else { return }
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }

  private func fileURL(for key: String) -> URL? {
    guard let dir = directory else { return nil }
    let digest = SHA256.hash(data: Data(key.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return dir.appendingPathComponent("\(hex).danmaku")
  }

  private func pruneIfNeeded() {
    guard let dir = directory else { return }
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else { return }

    var entries: [(url: URL, size: Int64, modified: Date)] = []
    var totalBytes: Int64 = 0
    for url in urls {
      let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
      let size = Int64(values?.fileSize ?? 0)
      let modified = values?.contentModificationDate ?? .distantPast
      totalBytes += size
      entries.append((url, size, modified))
    }

    guard totalBytes > maxBytes else { return }
    let targetBytes = Int64(Double(maxBytes) * 0.8)
    for entry in entries.sorted(by: { $0.modified < $1.modified }) {
      if totalBytes <= targetBytes { break }
      try? fm.removeItem(at: entry.url)
      totalBytes -= entry.size
    }
  }
}
