#if os(iOS)
import Foundation
import UIKit

/// 管理 iOS 播放期间的屏幕方向策略：
/// - iPhone 浏览目录时默认保持竖屏，进入播放页面后解锁竖屏 + 左右横屏以响应设备翻转，退出后恢复竖屏；
/// - iPad 始终支持全方向旋转。
@MainActor
final class TheaterOrientationManager {
  static let shared = TheaterOrientationManager()

  private(set) var activePlaybackCount = 0

  var isPlaybackOrientationUnlocked: Bool {
    activePlaybackCount > 0
  }

  func supportedOrientations(for idiom: UIUserInterfaceIdiom = UIDevice.current.userInterfaceIdiom) -> UIInterfaceOrientationMask {
    if idiom == .pad {
      return .all
    }
    return isPlaybackOrientationUnlocked ? .allButUpsideDown : .portrait
  }

  func beginPlayback() {
    activePlaybackCount += 1
    if activePlaybackCount == 1 {
      applyCurrentOrientationPolicy(restorePortraitIfLocked: false)
    }
  }

  func endPlayback() {
    activePlaybackCount = max(activePlaybackCount - 1, 0)
    if activePlaybackCount == 0 {
      applyCurrentOrientationPolicy(restorePortraitIfLocked: true)
    }
  }

  private func applyCurrentOrientationPolicy(restorePortraitIfLocked: Bool) {
    let idiom = UIDevice.current.userInterfaceIdiom
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows {
        var controller = window.rootViewController
        while let current = controller {
          current.setNeedsUpdateOfSupportedInterfaceOrientations()
          controller = current.presentedViewController
        }
      }
      if restorePortraitIfLocked, idiom == .phone, windowScene.effectiveGeometry.interfaceOrientation != .portrait {
        windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
      }
    }
  }
}

final class TheaterAppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    TheaterOrientationManager.shared.supportedOrientations()
  }
}
#endif
