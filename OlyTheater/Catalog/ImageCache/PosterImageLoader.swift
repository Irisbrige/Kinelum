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
/// - 严格仅请求 OlyTheaterRelay 白名单尺寸（w185/w342/w500/w780/w1280）
/// - 内存 LRU (NSCache) + 磁盘缓存 + ImageIO 下采样解码
/// - 合并并发相同图片请求，避免海报墙快速滚动产生重复下载
actor PosterImageLoader {
  private let client: RelayCatalogClient
  private let session: URLSession
  private let cacheDirectory: URL
  private let memoryCache = NSCache<NSString, CGImage>()
  private var inFlightTasks: [String: Task<CGImage?, Never>] = [:]

  init(
    client: RelayCatalogClient,
    session: URLSession = .shared,
    cacheDirectory: URL? = nil
  ) {
    self.client = client
    self.session = session
    if let cacheDirectory {
      self.cacheDirectory = cacheDirectory
    } else {
      let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
      self.cacheDirectory = base.appendingPathComponent("OlyTheater/ImageCache", isDirectory: true)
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
      memoryCache.setObject(decoded, forKey: cacheKey as NSString)
      return decoded
    }

    guard let data = await downloadSignedImage(cleanPath: cleanPath, size: size, allowClockRetry: true),
          let decoded = Self.decodeImage(from: data, maxPixelSize: Self.maxPixelDimension(for: size))
    else {
      return nil
    }

    memoryCache.setObject(decoded, forKey: cacheKey as NSString)
    try? data.write(to: diskURL, options: .atomic)
    return decoded
  }

  private func downloadSignedImage(
    cleanPath: String,
    size: CatalogImageSize,
    allowClockRetry: Bool
  ) async -> Data? {
    guard let request = try? await client.signedImageRequest(path: cleanPath, size: size) else {
      return nil
    }
    guard let (data, response) = try? await session.data(for: request),
          let http = response as? HTTPURLResponse
    else {
      return nil
    }

    if (200..<300).contains(http.statusCode), !data.isEmpty {
      return data
    }

    if http.statusCode == 401, allowClockRetry,
       let serverTime = http.value(forHTTPHeaderField: "X-Oly-Server-Time").flatMap(TimeInterval.init)
    {
      await client.updateClockOffset(serverTime: serverTime)
      return await downloadSignedImage(cleanPath: cleanPath, size: size, allowClockRetry: false)
    }
    return nil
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
