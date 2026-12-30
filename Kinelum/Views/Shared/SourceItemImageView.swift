import CoreGraphics
import Foundation
import Kingfisher
import SwiftUI

/// 跨 Host 302 重定向时剥离敏感鉴权头，防止将 `X-Emby-Token` 等泄漏给第三方图床或 CDN。
nonisolated final class RedirectHeaderStrippingDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  private static let sensitiveHeaderNames = [
    "X-Emby-Token",
    "X-Emby-Authorization",
    "Authorization",
  ]

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard let originalHost = task.originalRequest?.url?.host?.lowercased(),
          let targetHost = request.url?.host?.lowercased(),
          originalHost != targetHost
    else {
      completionHandler(request)
      return
    }

    var sanitized = request
    for header in Self.sensitiveHeaderNames {
      if let existing = sanitized.allHTTPHeaderFields?.keys.first(where: {
        $0.caseInsensitiveCompare(header) == .orderedSame
      }) {
        sanitized.setValue(nil, forHTTPHeaderField: existing)
      }
    }
    completionHandler(sanitized)
  }
}

/// 协议无关的源端认证缩略图数据提供者（配合 memory-only 缓存，不与 Relay 签名缓存混用）
nonisolated struct SourceImageDataProvider: ImageDataProvider, Sendable {
  static let defaultSession: URLSession = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 10
    return URLSession(configuration: config, delegate: RedirectHeaderStrippingDelegate(), delegateQueue: nil)
  }()

  let url: URL
  let headers: [String: String]
  let session: URLSession

  init(url: URL, headers: [String: String], session: URLSession = Self.defaultSession) {
    self.url = url
    self.headers = headers
    self.session = session
  }

  var cacheKey: String {
    "source:\(url.absoluteString)"
  }

  var contentURL: URL? {
    url
  }

  func data() async throws -> Data {
    var request = URLRequest(url: url)
    request.timeoutInterval = 10
    for (headerKey, value) in headers {
      request.setValue(value, forHTTPHeaderField: headerKey)
    }
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse,
          (200..<300).contains(http.statusCode),
          !data.isEmpty
    else {
      throw URLError(.badServerResponse)
    }
    return data
  }
}

struct SourceItemImageView: View {
  @Environment(AppContainer.self) private var container
  let url: URL?
  let headers: [String: String]
  var placeholderSymbol: String = "film"

  private static let thumbnailProcessor = DownsamplingImageProcessor(size: CGSize(width: 640, height: 640))

  var body: some View {
    GeometryReader { proxy in
      ZStack {
        TheaterTheme.surfacePlaceholder
        if let url {
          let provider = SourceImageDataProvider(url: url, headers: headers)
          KFImage.dataProvider(provider)
            .placeholder {
              placeholderIcon
            }
            .onFailureView {
              placeholderIcon
            }
            .targetCache(container.sourceImageCache)
            .cacheMemoryOnly()
            .setProcessor(Self.thumbnailProcessor)
            .backgroundDecode()
            .fade(duration: 0.2)
            .cancelOnDisappear(true)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .id(provider.cacheKey)
        } else {
          placeholderIcon
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
      .clipped()
    }
  }

  private var placeholderIcon: some View {
    Image(systemName: placeholderSymbol)
      .font(.title2)
      .foregroundStyle(TheaterTheme.textTertiary)
  }
}
