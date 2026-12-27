import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// 协议无关的源端认证缩略图加载器（仅内存缓存，用于源直览与直搜卡片，不与 Relay 签名缓存混用）
actor SourceImageLoader {
  private let session: URLSession
  private let cache = NSCache<NSString, CGImage>()
  private var inFlight: [String: Task<CGImage?, Never>] = [:]

  init(session: URLSession = .shared) {
    self.session = session
    self.cache.countLimit = 200
  }

  func loadImage(url: URL, headers: [String: String], maxPixelSize: Int = 640) async -> CGImage? {
    let key = url.absoluteString
    if let hit = cache.object(forKey: key as NSString) {
      return hit
    }
    if let existing = inFlight[key] {
      return await existing.value
    }

    let task = Task<CGImage?, Never> {
      var request = URLRequest(url: url)
      request.timeoutInterval = 10
      for (headerKey, value) in headers {
        request.setValue(value, forHTTPHeaderField: headerKey)
      }
      guard let (data, response) = try? await session.data(for: request),
            let http = response as? HTTPURLResponse,
            (200..<300).contains(http.statusCode),
            !data.isEmpty
      else {
        return nil
      }
      return Self.downsample(data: data, maxPixelSize: maxPixelSize)
    }

    inFlight[key] = task
    let image = await task.value
    inFlight.removeValue(forKey: key)
    if let image {
      cache.setObject(image, forKey: key as NSString)
    }
    return image
  }

  private static func downsample(data: Data, maxPixelSize: Int) -> CGImage? {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
      return nil
    }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}

struct SourceItemImageView: View {
  @Environment(AppContainer.self) private var container
  let url: URL?
  let headers: [String: String]
  var placeholderSymbol: String = "film"

  @State private var cgImage: CGImage?

  var body: some View {
    ZStack {
      TheaterTheme.surfacePlaceholder
      if let cgImage {
        Image(decorative: cgImage, scale: 1.0)
          .resizable()
          .aspectRatio(contentMode: .fill)
      } else {
        Image(systemName: placeholderSymbol)
          .font(.title2)
          .foregroundStyle(TheaterTheme.textTertiary)
      }
    }
    .clipped()
    .task(id: url?.absoluteString ?? "") {
      guard let url else {
        cgImage = nil
        return
      }
      cgImage = await container.sourceImageLoader.loadImage(url: url, headers: headers)
    }
  }
}
