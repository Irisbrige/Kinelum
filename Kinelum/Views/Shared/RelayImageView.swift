import CoreGraphics
import SwiftUI

struct RelayImageView: View {
  @Environment(AppContainer.self) private var container
  let path: String?
  let size: CatalogImageSize
  var contentMode: ContentMode = .fill
  var placeholderSymbol: String = "film"
  var showsPlaceholderBackground: Bool = true
  var alignment: Alignment = .center

  @State private var cgImage: CGImage?
  @State private var loadedKey: String?

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: alignment) {
        if let cgImage {
          Image(decorative: cgImage, scale: 1.0)
            .resizable()
            .aspectRatio(contentMode: contentMode)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
            .clipped()
        } else if showsPlaceholderBackground {
          Rectangle()
            .fill(TheaterTheme.surfacePlaceholder)
          Image(systemName: placeholderSymbol)
            .font(.system(size: min(proxy.size.width, proxy.size.height) * 0.24))
            .foregroundStyle(.secondary.opacity(0.45))
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
    }
    .task(id: "\(size.rawValue):\(path ?? "")") {
      guard let path, !path.isEmpty else {
        cgImage = nil
        loadedKey = nil
        return
      }
      let key = "\(size.rawValue):\(path)"
      if loadedKey == key, cgImage != nil { return }
      let loaded = await container.imageLoader.loadCGImage(path: path, size: size)
      guard !Task.isCancelled else { return }
      cgImage = loaded
      loadedKey = key
    }
  }
}
