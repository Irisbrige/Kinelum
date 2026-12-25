import CoreGraphics
import Foundation
import OlyPlaybackCore
import OlyPlaybackModel
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#elseif os(iOS)
import SwiftUI
import UIKit
#endif

#if os(iOS)
struct ScreenshotShareItem: Identifiable {
  let id = UUID()
  let image: UIImage
  let fileURL: URL?
}

struct ActivityShareSheet: UIViewControllerRepresentable {
  let item: ScreenshotShareItem
  let onComplete: () -> Void

  func makeUIViewController(context: Context) -> UIActivityViewController {
    var items: [Any] = [item.image]
    if let url = item.fileURL {
      items = [url]
    }
    let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
    controller.completionWithItemsHandler = { _, _, _, _ in
      if let url = item.fileURL {
        try? FileManager.default.removeItem(at: url)
      }
      onComplete()
    }
    return controller
  }

  func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif

enum ScreenshotExporter {
  /// 若开启水平镜像，则在后台线程补做水平翻转（OlyPlaybackCore 截帧仅应用旋转不含镜像）
  nonisolated static func renderMirroredIfNeeded(
    _ image: CGImage,
    isHorizontallyMirrored: Bool
  ) async -> CGImage {
    guard isHorizontallyMirrored else { return image }
    return await Task.detached(priority: .userInitiated) {
      ScreenshotService.mirrorHorizontally(image)
    }.value
  }

  nonisolated static func encodePNG(_ image: CGImage) async -> Data? {
    await Task.detached(priority: .userInitiated) {
      ScreenshotService.pngData(from: image)
    }.value
  }

  #if os(macOS)
  @MainActor
  static func copyToPasteboard(image: CGImage, pngData: Data) -> Bool {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    let wroteObject = pasteboard.writeObjects([nsImage])
    let wrotePNG = pasteboard.setData(pngData, forType: .png)
    return wroteObject || wrotePNG
  }

  @MainActor
  static func saveWithPanel(pngData: Data, suggestedFilename: String) async -> Bool {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.canCreateDirectories = true
    panel.isExtensionHidden = false
    panel.nameFieldStringValue = suggestedFilename
    panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first

    let response: NSApplication.ModalResponse
    if let window = NSApp.keyWindow {
      response = await panel.beginSheetModal(for: window)
    } else {
      response = panel.runModal()
    }
    guard response == .OK, let destination = panel.url else { return false }
    do {
      try pngData.write(to: destination, options: .atomic)
      return true
    } catch {
      return false
    }
  }
  #elseif os(iOS)
  @MainActor
  static func copyToPasteboard(image: CGImage) -> Bool {
    UIPasteboard.general.image = UIImage(cgImage: image)
    return true
  }

  @MainActor
  static func makeShareItem(image: CGImage, pngData: Data, suggestedFilename: String) -> ScreenshotShareItem {
    let uiImage = UIImage(cgImage: image)
    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedFilename)
    let savedURL: URL?
    if (try? pngData.write(to: tempURL, options: .atomic)) != nil {
      savedURL = tempURL
    } else {
      savedURL = nil
    }
    return ScreenshotShareItem(image: uiImage, fileURL: savedURL)
  }
  #endif
}
