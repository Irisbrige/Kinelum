#if os(iOS)
import AVFoundation
import CoreGraphics
import Foundation
import OlyPlaybackCore
import OlyPlaybackModel
@testable import OlyTheater
import QuartzCore
import Testing
import UIKit

@Suite(.serialized)
@MainActor
struct IOSPlaybackRenderingTests {
  private let sampleURL = URL(fileURLWithPath: "/tmp/oly_ios_test.mkv")

  @Test func containerAndHostViewsResizeSublayersOnIOSLayoutAndRotation() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let rootVC = UIViewController()
    rootVC.view.frame = window.bounds
    window.rootViewController = rootVC
    window.makeKeyAndVisible()

    // DirectSampleBufferEngine host view layout
    let direct = DirectSampleBufferEngine()
    let directHost = direct.makeVideoHostView()
    directHost.frame = .zero
    rootVC.view.addSubview(directHost)
    directHost.frame = window.bounds
    directHost.setNeedsLayout()
    directHost.layoutIfNeeded()
    let displayLayer = try #require(directHost.layer.sublayers?.compactMap { $0 as? AVSampleBufferDisplayLayer }.first)
    #expect(displayLayer.bounds.size == window.bounds.size)
    #expect(displayLayer.contentsScale >= 2.0)
    #expect(displayLayer.transform.m11 > 0)
    direct.setHorizontalMirror(true)
    directHost.layoutIfNeeded()
    #expect(displayLayer.transform.m11 < 0)
    direct.setHorizontalMirror(false)
    directHost.layoutIfNeeded()
    #expect(displayLayer.transform.m11 > 0)
    directHost.removeFromSuperview()
    direct.stopAndUnload()

    // MPVPlaybackEngine host view layout & portrait -> landscape resize
    let mpv = MPVPlaybackEngine()
    let mpvHost = mpv.makeVideoHostView()
    mpvHost.frame = .zero
    rootVC.view.addSubview(mpvHost)
    mpvHost.frame = window.bounds
    mpvHost.setNeedsLayout()
    mpvHost.layoutIfNeeded()
    let metalLayer = try #require(mpvHost.layer.sublayers?.compactMap { $0 as? CAMetalLayer }.first)
    #expect(metalLayer.bounds.size == window.bounds.size)
    #expect(metalLayer.contentsScale >= 2.0)
    #expect(metalLayer.drawableSize.width >= window.bounds.width * 2.0 - 1)
    #expect(metalLayer.drawableSize.height >= window.bounds.height * 2.0 - 1)

    let landscape = CGRect(x: 0, y: 0, width: 844, height: 390)
    mpvHost.frame = landscape
    mpvHost.setNeedsLayout()
    mpvHost.layoutIfNeeded()
    #expect(metalLayer.bounds.size == landscape.size)
    #expect(metalLayer.drawableSize.width >= landscape.width * 2.0 - 1)
    #expect(metalLayer.drawableSize.height >= landscape.height * 2.0 - 1)

    // MPV 水平镜像改由 GPU MAIN 着色器仅翻转视频纹理，metalLayer 本身保持正向以免翻转内嵌字幕
    #expect(metalLayer.transform.m11 > 0)
    mpv.setHorizontalMirror(true)
    mpvHost.layoutIfNeeded()
    #expect(mpv.isHorizontallyMirrored)
    #expect(metalLayer.transform.m11 > 0)
    mpv.setHorizontalMirror(false)
    #expect(!mpv.isHorizontallyMirrored)

    mpvHost.removeFromSuperview()
    mpv.stopAndUnload()
  }

  @Test func orientationManagerUnlocksLandscapeOnlyDuringPlaybackOnPhone() {
    let manager = TheaterOrientationManager()
    #expect(manager.supportedOrientations(for: .phone) == .portrait)
    #expect(manager.supportedOrientations(for: .pad) == .all)

    manager.beginPlayback()
    #expect(manager.isPlaybackOrientationUnlocked)
    #expect(manager.supportedOrientations(for: .phone) == .allButUpsideDown)
    #expect(manager.supportedOrientations(for: .pad) == .all)

    manager.endPlayback()
    #expect(!manager.isPlaybackOrientationUnlocked)
    #expect(manager.supportedOrientations(for: .phone) == .portrait)
  }

  @Test func hybridPlaybackRendersFramesWithValidSwapchainOnIOS() async throws {
    guard FileManager.default.fileExists(atPath: sampleURL.path) else { return }

    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let rootVC = UIViewController()
    rootVC.view.frame = window.bounds
    window.rootViewController = rootVC
    window.makeKeyAndVisible()

    let hybrid = HybridPlaybackEngine()
    let container = hybrid.makeVideoHostView()
    container.frame = .zero
    rootVC.view.addSubview(container)

    let meta = try await hybrid.load(
      source: PlaybackSource(url: sampleURL),
      initialRotation: .degrees0,
      startTime: nil
    )
    #expect(meta.baseDisplaySize.width == 640)
    #expect(meta.baseDisplaySize.height == 360)

    // 模拟 SwiftUI 全屏呈现后容器从 .zero 变为屏幕尺寸
    container.frame = window.bounds
    container.setNeedsLayout()
    container.layoutIfNeeded()

    let hosted = try #require(container.subviews.first)
    #expect(hosted.frame == window.bounds)

    if hybrid.activeBackend == .mpv {
      let metalLayer = try #require(hosted.layer.sublayers?.compactMap { $0 as? CAMetalLayer }.first)
      #expect(metalLayer.bounds.size == window.bounds.size)
      #expect(metalLayer.contentsScale >= 2.0)
      #expect(metalLayer.drawableSize.width >= window.bounds.width * 2.0 - 1)
      #expect(metalLayer.drawableSize.height >= window.bounds.height * 2.0 - 1)
    } else if hybrid.activeBackend == .directSampleBuffer {
      let displayLayer = try #require(hosted.layer.sublayers?.compactMap { $0 as? AVSampleBufferDisplayLayer }.first)
      #expect(displayLayer.bounds.size == window.bounds.size)
      #expect(displayLayer.sampleBufferRenderer.status != .failed)
    }

    hybrid.play()
    try await Task.sleep(for: .milliseconds(500))
    #expect(hybrid.currentTime > 0.05)

    hybrid.stopAndUnload()
    container.removeFromSuperview()
  }
}
#endif
