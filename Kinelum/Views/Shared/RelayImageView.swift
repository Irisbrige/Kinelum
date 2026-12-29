import Foundation
import Kingfisher
import SwiftUI

nonisolated struct RelayImageDataProvider: ImageDataProvider, Sendable {
  let loader: PosterImageLoader
  let path: String
  let size: CatalogImageSize
  let cacheKey: String

  init(loader: PosterImageLoader, path: String, size: CatalogImageSize) {
    let cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
    self.loader = loader
    self.path = cleanPath
    self.size = size
    self.cacheKey = "relay:\(size.rawValue)/\(cleanPath)"
  }

  func data() async throws -> Data {
    try await loader.fetchSignedImageData(path: path, size: size)
  }
}

struct RelayImageView: View {
  @Environment(AppContainer.self) private var container
  let path: String?
  let size: CatalogImageSize
  var contentMode: SwiftUI.ContentMode = .fill
  var placeholderSymbol: String = "film"
  var showsPlaceholderBackground: Bool = true
  var alignment: Alignment = .center

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: alignment) {
        if showsPlaceholderBackground {
          Rectangle()
            .fill(TheaterTheme.surfacePlaceholder)
        }
        if let path, !path.isEmpty {
          let provider = RelayImageDataProvider(
            loader: container.imageLoader,
            path: path,
            size: size
          )
          KFImage.dataProvider(provider)
            .placeholder {
              placeholderIcon(for: proxy.size)
            }
            .onFailureView {
              placeholderIcon(for: proxy.size)
            }
            .targetCache(container.relayImageCache)
            .backgroundDecode()
            .fade(duration: 0.2)
            .cancelOnDisappear(true)
            .resizable()
            .aspectRatio(contentMode: contentMode)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
            .clipped()
            .id(provider.cacheKey)
        } else {
          placeholderIcon(for: proxy.size)
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
    }
  }

  @ViewBuilder
  private func placeholderIcon(for viewSize: CGSize) -> some View {
    if showsPlaceholderBackground {
      Image(systemName: placeholderSymbol)
        .font(.system(size: min(viewSize.width, viewSize.height) * 0.24))
        .foregroundStyle(.secondary.opacity(0.45))
    }
  }
}
