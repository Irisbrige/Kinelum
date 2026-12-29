import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

#if canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage
#elseif canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#endif

/// 海报/剧照多级缓存加载器：
/// - 严格仅请求 KinelumRelay 白名单尺寸（w185/w342/w500/w780/w1280）
/// - 内存 LRU (NSCache) + 磁盘 LRU 缓存（默认上限 2GB）+ ImageIO 下采样解码
/// - 合并并发相同图片请求，避免海报墙快速滚动产生重复下载
actor PosterImageLoader {
  private let client: RelayCatalogClient
  private let session: URLSession
  private let cacheDirectory: URL
  private let maxDiskCacheBytes: Int64
  private let pruneCheckInterval: Int
  private let memoryCache = NSCache<NSString, CGImage>()
  private var inFlightTasks: [String: Task<CGImage?, Never>] = [:]
  private var writesSinceLastPrune = 0

  init(
    client: RelayCatalogClient,
    session: URLSession = .shared,
    cacheDirectory: URL? = nil,
    maxDiskCacheBytes: Int64 = 2 * 1024 * 1024 * 1024,
    pruneCheckInterval: Int = 25
  ) {
    self.client = client
    self.session = session
    self.maxDiskCacheBytes = maxDiskCacheBytes
    self.pruneCheckInterval = max(pruneCheckInterval, 1)
    if let cacheDirectory {
      self.cacheDirectory = cacheDirectory
    } else {
      let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
      self.cacheDirectory = base.appendingPathComponent("Kinelum/ImageCache", isDirectory: true)
    }
    self.memoryCache.countLimit = 300
    try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
  }

  func loadCGImage(path: String, size: CatalogImageSize) async -> CGImage? {
    let cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
    guard !cleanPath.isEmpty else { return nil }
    let key = "\(size.rawValue)/\(cleanPath)"

    if let hit = memoryCache.object(forKey: key as NSString) {
      return hit
    }

    if let existingTask = inFlightTasks[key] {
      return await existingTask.value
    }

    let task = Task<CGImage?, Never> {
      await self.fetchAndDecode(cleanPath: cleanPath, size: size, cacheKey: key)
    }
    inFlightTasks[key] = task
    let result = await task.value
    inFlightTasks.removeValue(forKey: key)
    return result
  }

  /// 仅执行带签名（含 401 时钟偏移重试）的图片下载，供 Kingfisher `ImageDataProvider` 使用，不重复写入本机磁盘缓存
  func fetchSignedImageData(path: String, size: CatalogImageSize) async throws -> Data {
    let cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
    guard !cleanPath.isEmpty else {
      throw URLError(.badURL)
    }
    return try await downloadSignedImageData(cleanPath: cleanPath, size: size, allowClockRetry: true)
  }

  func diskCacheSizeBytes() -> Int64 {
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: cacheDirectory,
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

  /// 按最近访问时间（文件修改时间）执行 LRU 淘汰，确保磁盘缓存不超过 maxDiskCacheBytes
  func enforceDiskCacheLimit() {
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: cacheDirectory,
      includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else { return }

    var entries: [(url: URL, size: Int64, modified: Date)] = []
    var totalBytes: Int64 = 0
    for url in urls {
      let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
      let size = Int64(values?.fileSize ?? 0)
      let mod = values?.contentModificationDate ?? .distantPast
      totalBytes += size
      entries.append((url, size, mod))
    }

    guard totalBytes > maxDiskCacheBytes else { return }
    let targetBytes = Int64(Double(maxDiskCacheBytes) * 0.8)
    for entry in entries.sorted(by: { $0.modified < $1.modified }) {
      guard totalBytes > targetBytes else { break }
      try? fm.removeItem(at: entry.url)
      totalBytes -= entry.size
    }
  }

  func clearDiskCache() {
    memoryCache.removeAllObjects()
    try? FileManager.default.removeItem(at: cacheDirectory)
    try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
  }

  // MARK: - Private

  private func fetchAndDecode(cleanPath: String, size: CatalogImageSize, cacheKey: String) async -> CGImage? {
    let diskURL = diskFileURL(for: cacheKey)
    if let diskData = try? Data(contentsOf: diskURL),
       let decoded = Self.decodeImage(from: diskData, maxPixelSize: Self.maxPixelDimension(for: size))
    {
      // 刷新文件修改时间以维护 LRU 顺序
      try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: diskURL.path)
      memoryCache.setObject(decoded, forKey: cacheKey as NSString)
      return decoded
    }

    guard let data = await downloadSignedImage(cleanPath: cleanPath, size: size, allowClockRetry: true),
          let decoded = Self.decodeImage(from: data, maxPixelSize: Self.maxPixelDimension(for: size))
    else {
      return nil
    }

    memoryCache.setObject(decoded, forKey: cacheKey as NSString)
    if (try? data.write(to: diskURL, options: .atomic)) != nil {
      writesSinceLastPrune += 1
      if writesSinceLastPrune >= pruneCheckInterval {
        writesSinceLastPrune = 0
        enforceDiskCacheLimit()
      }
    }
    return decoded
  }

  private func downloadSignedImage(
    cleanPath: String,
    size: CatalogImageSize,
    allowClockRetry: Bool
  ) async -> Data? {
    try? await downloadSignedImageData(cleanPath: cleanPath, size: size, allowClockRetry: allowClockRetry)
  }

  private func downloadSignedImageData(
    cleanPath: String,
    size: CatalogImageSize,
    allowClockRetry: Bool
  ) async throws -> Data {
    let request = try await client.signedImageRequest(path: cleanPath, size: size)
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw URLError(.badServerResponse)
    }

    if (200..<300).contains(http.statusCode), !data.isEmpty {
      return data
    }

    if http.statusCode == 401, allowClockRetry,
       let serverTime = http.value(forHTTPHeaderField: "X-Kinelum-Server-Time").flatMap(TimeInterval.init)
    {
      await client.updateClockOffset(serverTime: serverTime)
      return try await downloadSignedImageData(cleanPath: cleanPath, size: size, allowClockRetry: false)
    }
    throw URLError(.badServerResponse)
  }

  private func diskFileURL(for key: String) -> URL {
    let digest = SHA256.hash(data: Data(key.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return cacheDirectory.appendingPathComponent(hex)
  }

  private static func maxPixelDimension(for size: CatalogImageSize) -> Int {
    switch size {
    case .w185: 370
    case .w342: 684
    case .w500: 1000
    case .w780: 1560
    case .w1280: 2560
    }
  }

  private static func decodeImage(from data: Data, maxPixelSize: Int) -> CGImage? {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
      return nil
    }
    let thumbOptions: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
  }
}
