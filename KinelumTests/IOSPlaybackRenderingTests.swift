#if os(iOS)
import AVFoundation
import CoreGraphics
import Foundation
import KineCore
import KineModel
@testable import Kinelum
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

  @Test func mpvDefersDrawableSizeMutationAndPreservesVideoScaleDuringActiveIOSRotation() async throws {
    guard FileManager.default.fileExists(atPath: sampleURL.path) else { return }

    let portrait = CGRect(x: 0, y: 0, width: 390, height: 844)
    let landscape = CGRect(x: 0, y: 0, width: 844, height: 390)

    let window = UIWindow(frame: portrait)
    let rootVC = UIViewController()
    rootVC.view.frame = portrait
    window.rootViewController = rootVC
    window.makeKeyAndVisible()

    let mpv = MPVPlaybackEngine()
    let host = mpv.makeVideoHostView()
    host.frame = portrait
    rootVC.view.addSubview(host)
    host.setNeedsLayout()
    host.layoutIfNeeded()

    let metalLayer = try #require(host.layer.sublayers?.compactMap { $0 as? CAMetalLayer }.first)
    let portraitDrawable = metalLayer.drawableSize
    #expect(metalLayer.bounds.size == portrait.size)

    _ = try await mpv.load(
      source: PlaybackSource(url: sampleURL, preferredBackend: .mpv),
      initialRotation: .degrees0,
      startTime: nil
    )
    mpv.play()
    try await Task.sleep(for: .milliseconds(250))

    // 播放中从竖屏切到横屏：layoutSubviews 不得立即改写 drawableSize（防止与 MoltenVK 并发竞争崩溃），
    // 而应通过 transform 等比放大保持 16:9 画面充满新高度，等旋转动画稳定后再一次性提交交换链。
    window.frame = landscape
    rootVC.view.frame = landscape
    host.frame = landscape
    host.setNeedsLayout()
    host.layoutIfNeeded()

    #expect(metalLayer.bounds.size == portrait.size)
    #expect(abs(metalLayer.drawableSize.width - portraitDrawable.width) <= 1)
    #expect(abs(metalLayer.drawableSize.height - portraitDrawable.height) <= 1)
    #expect(metalLayer.transform.m11 > 1.5)

    // 等待尾沿防抖（280ms）与 vo_reconfig 原子提交完成
    var committedLandscape = false
    for _ in 0..<40 {
      try await Task.sleep(for: .milliseconds(50))
      if abs(metalLayer.bounds.width - landscape.width) <= 1,
         abs(metalLayer.bounds.height - landscape.height) <= 1
      {
        committedLandscape = true
        break
      }
    }
    #expect(committedLandscape)
    #expect(abs(metalLayer.transform.m11 - 1.0) < 0.05)

    mpv.stopAndUnload()
    host.removeFromSuperview()
  }

  @Test func sublayerCenterAndScaleAnimateInSyncWithUIKitRotation() throws {
    let portrait = CGRect(x: 0, y: 0, width: 390, height: 844)
    let landscape = CGRect(x: 0, y: 0, width: 844, height: 390)

    let window = UIWindow(frame: portrait)
    let rootVC = UIViewController()
    rootVC.view.frame = portrait
    window.rootViewController = rootVC
    window.makeKeyAndVisible()

    let avEngine = AVFoundationPlaybackEngine()
    let avHost = avEngine.makeVideoHostView()
    avHost.frame = portrait
    rootVC.view.addSubview(avHost)
    avHost.layoutIfNeeded()
    let playerLayer = try #require(avHost.layer.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)
    #expect(playerLayer.position == CGPoint(x: 195, y: 422))
    #expect(playerLayer.animation(forKey: "position") == nil)

    // 模拟 UIKit 横竖屏旋转动画块：子图层 position 与 bounds 必须挂载同步动画，
    // 防止 position 首帧跳到 (422, 195) 导致画面绕屏幕偏心甩动
    UIView.animate(withDuration: 0.35) {
      avHost.frame = landscape
      avHost.setNeedsLayout()
      avHost.layoutIfNeeded()
    }
    let avPosAnim = try #require(playerLayer.animation(forKey: "position") as? CABasicAnimation)
    #expect(abs(avPosAnim.duration - 0.35) < 0.01)
    #expect((avPosAnim.fromValue as? NSValue)?.cgPointValue == CGPoint(x: 195, y: 422))
    #expect((avPosAnim.toValue as? NSValue)?.cgPointValue == CGPoint(x: 422, y: 195))
    #expect(playerLayer.animation(forKey: "bounds") != nil)

    avHost.removeFromSuperview()
    avEngine.stopAndUnload()

    let directEngine = DirectSampleBufferEngine()
    let directHost = directEngine.makeVideoHostView()
    directHost.frame = portrait
    rootVC.view.addSubview(directHost)
    directHost.layoutIfNeeded()
    let displayLayer = try #require(directHost.layer.sublayers?.compactMap { $0 as? AVSampleBufferDisplayLayer }.first)
    UIView.animate(withDuration: 0.35) {
      directHost.frame = landscape
      directHost.setNeedsLayout()
      directHost.layoutIfNeeded()
    }
    let directPosAnim = try #require(displayLayer.animation(forKey: "position") as? CABasicAnimation)
    #expect(abs(directPosAnim.duration - 0.35) < 0.01)
    #expect((directPosAnim.fromValue as? NSValue)?.cgPointValue == CGPoint(x: 195, y: 422))
    #expect((directPosAnim.toValue as? NSValue)?.cgPointValue == CGPoint(x: 422, y: 195))

    directHost.removeFromSuperview()
    directEngine.stopAndUnload()
  }

  @Test func verticalGestureGeometryMatchesPortraitAndLandscapeOrientations() {
    let portrait = CGRect(x: 0, y: 0, width: 390, height: 844)
    let portraitSafe = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    let landscape = CGRect(x: 0, y: 0, width: 844, height: 390)
    let landscapeSafe = UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)

    // 竖屏：中线 195，左半屏亮度、右半屏音量
    #expect(IOSPlayerGestureGeometry.target(for: CGPoint(x: 120, y: 400), in: portrait) == .brightness)
    #expect(IOSPlayerGestureGeometry.target(for: CGPoint(x: 270, y: 400), in: portrait) == .volume)

    // 横屏：中线 422，同一 x=270 在竖屏属于右侧音量区，横屏翻转后应自动归属左侧亮度区
    #expect(IOSPlayerGestureGeometry.target(for: CGPoint(x: 270, y: 200), in: landscape) == .brightness)
    #expect(IOSPlayerGestureGeometry.target(for: CGPoint(x: 620, y: 200), in: landscape) == .volume)

    // 顶部控制中心/底部 Home Bar 保护区与横向滑动都应被拦截
    #expect(!IOSPlayerGestureGeometry.shouldBeginVerticalPan(
      startPoint: CGPoint(x: 200, y: 20),
      velocity: CGPoint(x: 0, y: 400),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    #expect(!IOSPlayerGestureGeometry.shouldBeginVerticalPan(
      startPoint: CGPoint(x: 400, y: 12),
      velocity: CGPoint(x: 0, y: 400),
      bounds: landscape,
      safeAreaInsets: landscapeSafe
    ))
    #expect(!IOSPlayerGestureGeometry.shouldBeginVerticalPan(
      startPoint: CGPoint(x: 400, y: 375),
      velocity: CGPoint(x: 0, y: -400),
      bounds: landscape,
      safeAreaInsets: landscapeSafe
    ))
    #expect(!IOSPlayerGestureGeometry.shouldBeginVerticalPan(
      startPoint: CGPoint(x: 200, y: 400),
      velocity: CGPoint(x: 420, y: 120),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    #expect(IOSPlayerGestureGeometry.shouldBeginVerticalPan(
      startPoint: CGPoint(x: 100, y: 400),
      velocity: CGPoint(x: 20, y: -320),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    #expect(IOSPlayerGestureGeometry.shouldBeginVerticalPan(
      startPoint: CGPoint(x: 700, y: 200),
      velocity: CGPoint(x: -10, y: 280),
      bounds: landscape,
      safeAreaInsets: landscapeSafe
    ))

    // 横屏满量程行程应按较矮高度自适应缩放，竖屏封顶 320pt
    #expect(IOSPlayerGestureGeometry.travelDistance(forHeight: portrait.height) == 320)
    #expect(abs(IOSPlayerGestureGeometry.travelDistance(forHeight: landscape.height) - 390 * 0.58) < 0.01)
  }

  @Test func verticalGestureCoordinatorAdjustsBrightnessVolumeAndHandlesMidDragRotation() {
    final class MockDriver: IOSSystemControlDriver {
      var onExternalVolumeChange: ((Double) -> Void)?
      var brightness: Double = 0.4
      var volume: Double = 0.5
      var beginVolumeCount = 0
      var endVolumeCount = 0
      var prepareCount = 0
      var teardownCount = 0

      func prepare(in hostView: UIView) { prepareCount += 1 }
      func currentBrightness(in view: UIView) -> Double { brightness }
      func setBrightness(_ value: Double, in view: UIView) { brightness = value }
      func currentVolume() -> Double { volume }
      func beginVolumeGesture(in hostView: UIView) { beginVolumeCount += 1 }
      func setVolume(_ value: Double) { volume = value }
      func endVolumeGesture() { endVolumeCount += 1 }
      func teardown() { teardownCount += 1 }
    }

    let driver = MockDriver()
    let coordinator = IOSPlayerVerticalGestureCoordinator(driver: driver)
    let view = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    coordinator.attach(to: view)
    #expect(driver.prepareCount == 1)

    var latestHUD: IOSVerticalGestureHUDState?
    var volumeRaisedCount = 0
    coordinator.onHUDUpdate = { latestHUD = $0 }
    coordinator.onVolumeRaised = { volumeRaisedCount += 1 }

    // 1. 竖屏左侧上滑调亮（行程 320pt，上滑 160pt -> +0.5 => 0.9）
    coordinator.processPan(state: .began, location: CGPoint(x: 90, y: 420), translation: .zero, in: view)
    #expect(latestHUD == IOSVerticalGestureHUDState(target: .brightness, value: 0.4))
    coordinator.processPan(state: .changed, location: CGPoint(x: 90, y: 260), translation: CGPoint(x: 0, y: -160), in: view)
    #expect(abs(driver.brightness - 0.9) < 0.001)
    #expect(latestHUD?.target == .brightness)

    // 2. 滑动中途设备翻转至横屏（844x390）：应平滑重设基准且不跳变
    var didResetTranslation = false
    view.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
    coordinator.processPan(
      state: .changed,
      location: CGPoint(x: 90, y: 200),
      translation: CGPoint(x: 0, y: -160),
      in: view,
      resetTranslation: { didResetTranslation = true }
    )
    #expect(didResetTranslation)
    #expect(abs(driver.brightness - 0.9) < 0.001)

    // 翻转后继续下滑 113.1pt（横屏半程 = 390 * 0.58 * 0.5 = 113.1）-> -0.5 => 0.4
    coordinator.processPan(state: .changed, location: CGPoint(x: 90, y: 313.1), translation: CGPoint(x: 0, y: 113.1), in: view)
    #expect(abs(driver.brightness - 0.4) < 0.005)
    coordinator.processPan(state: .ended, location: CGPoint(x: 90, y: 313.1), translation: CGPoint(x: 0, y: 113.1), in: view)

    // 3. 横屏右侧（x=650 > 422）上滑调大系统音量，应触发 begin/end 与解除静音回调
    coordinator.processPan(state: .began, location: CGPoint(x: 650, y: 240), translation: .zero, in: view)
    #expect(driver.beginVolumeCount == 1)
    #expect(latestHUD == IOSVerticalGestureHUDState(target: .volume, value: 0.5))

    coordinator.processPan(state: .changed, location: CGPoint(x: 650, y: 126.9), translation: CGPoint(x: 0, y: -113.1), in: view)
    #expect(abs(driver.volume - 1.0) < 0.005)
    #expect(volumeRaisedCount >= 1)
    coordinator.processPan(state: .ended, location: CGPoint(x: 650, y: 126.9), translation: CGPoint(x: 0, y: -113.1), in: view)
    #expect(driver.endVolumeCount == 1)

    // 4. 空闲时收到物理音量键外部回调，应更新音量 HUD
    driver.onExternalVolumeChange?(0.35)
    #expect(latestHUD == IOSVerticalGestureHUDState(target: .volume, value: 0.35))

    coordinator.detach()
    #expect(driver.teardownCount == 1)
  }

  @Test func horizontalSeekGestureGeometryCoversOrientationEdgesAndDurations() {
    let portrait = CGRect(x: 0, y: 0, width: 390, height: 844)
    let portraitSafe = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    let landscape = CGRect(x: 0, y: 0, width: 844, height: 390)
    let landscapeSafe = UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)

    // 正常横向滑动应通过；垂直滑动、斜向 45°、边缘保护区应拦截
    #expect(IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 200, y: 400),
      velocity: CGPoint(x: 360, y: 20),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    #expect(IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 420, y: 200),
      velocity: CGPoint(x: -320, y: 40),
      bounds: landscape,
      safeAreaInsets: landscapeSafe
    ))
    #expect(!IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 200, y: 400),
      velocity: CGPoint(x: 120, y: 360),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    #expect(!IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 200, y: 400),
      velocity: CGPoint(x: 200, y: 195),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    // 左右边缘保护区
    #expect(!IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 10, y: 400),
      velocity: CGPoint(x: 400, y: 0),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    #expect(!IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 834, y: 200),
      velocity: CGPoint(x: -400, y: 0),
      bounds: landscape,
      safeAreaInsets: landscapeSafe
    ))
    // 顶部与底部保护区
    #expect(!IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 200, y: 30),
      velocity: CGPoint(x: 300, y: 0),
      bounds: portrait,
      safeAreaInsets: portraitSafe
    ))
    #expect(!IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: CGPoint(x: 400, y: 375),
      velocity: CGPoint(x: 300, y: 0),
      bounds: landscape,
      safeAreaInsets: landscapeSafe
    ))

    // 长片跨方向保持 0.25 s/pt 一致阻尼感
    #expect(abs(IOSPlayerGestureGeometry.adjustedSeekTime(
      startingAt: 100,
      translationX: 120,
      containerWidth: portrait.width,
      duration: 3600
    ) - 130) < 0.001)
    #expect(abs(IOSPlayerGestureGeometry.adjustedSeekTime(
      startingAt: 100,
      translationX: 120,
      containerWidth: landscape.width,
      duration: 3600
    ) - 130) < 0.001)
    #expect(abs(IOSPlayerGestureGeometry.adjustedSeekTime(
      startingAt: 100,
      translationX: -200,
      containerWidth: landscape.width,
      duration: 3600
    ) - 50) < 0.001)

    // 短片满宽跨度封顶为总时长，并夹紧到 0...duration
    #expect(abs(IOSPlayerGestureGeometry.seekSpan(forDuration: 60, containerWidth: landscape.width) - 60) < 0.001)
    #expect(abs(IOSPlayerGestureGeometry.adjustedSeekTime(
      startingAt: 10,
      translationX: landscape.width * 0.5,
      containerWidth: landscape.width,
      duration: 60
    ) - 40) < 0.001)
    #expect(IOSPlayerGestureGeometry.adjustedSeekTime(
      startingAt: 10,
      translationX: -500,
      containerWidth: portrait.width,
      duration: 60
    ) == 0)
    #expect(IOSPlayerGestureGeometry.adjustedSeekTime(
      startingAt: 50,
      translationX: 500,
      containerWidth: portrait.width,
      duration: 60
    ) == 60)

    // delta 文案格式
    #expect(TheaterPlayerOverlays.formatSeekDelta(0) == "00:00")
    #expect(TheaterPlayerOverlays.formatSeekDelta(25.4) == "+00:25")
    #expect(TheaterPlayerOverlays.formatSeekDelta(-75.2) == "-01:15")
    #expect(TheaterPlayerOverlays.formatSeekDelta(3661) == "+1:01:01")
  }

  @Test func horizontalSeekGestureCoordinatorPreviewsCommitsCancelsAndHandlesRotation() {
    final class MockDriver: IOSSystemControlDriver {
      var onExternalVolumeChange: ((Double) -> Void)?
      func prepare(in hostView: UIView) {}
      func currentBrightness(in view: UIView) -> Double { 0.5 }
      func setBrightness(_ value: Double, in view: UIView) {}
      func currentVolume() -> Double { 0.5 }
      func beginVolumeGesture(in hostView: UIView) {}
      func setVolume(_ value: Double) {}
      func endVolumeGesture() {}
      func teardown() {}
    }

    let driver = MockDriver()
    let coordinator = IOSPlayerVerticalGestureCoordinator(driver: driver)
    let view = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    coordinator.attach(to: view)

    var playbackTime: TimeInterval = 120
    var duration: TimeInterval = 0
    var latestSeekHUD: IOSSeekGestureHUDState?
    var latestVerticalHUD: IOSVerticalGestureHUDState?
    var committedTargets: [TimeInterval] = []

    coordinator.currentTimeProvider = { playbackTime }
    coordinator.currentDurationProvider = { duration }
    coordinator.onSeekHUDUpdate = { latestSeekHUD = $0 }
    coordinator.onHUDUpdate = { latestVerticalHUD = $0 }
    coordinator.onSeekCommit = { committedTargets.append($0) }

    // 1. duration == 0 时横向手势不应启动或更新 HUD
    coordinator.processPan(
      state: .began,
      location: CGPoint(x: 180, y: 400),
      translation: CGPoint(x: 20, y: 0),
      in: view,
      mode: .horizontal
    )
    #expect(latestSeekHUD == nil)

    // 2. 竖屏向右拖动 80pt（+20s -> 140s）
    duration = 1800
    coordinator.processPan(
      state: .began,
      location: CGPoint(x: 180, y: 400),
      translation: .zero,
      in: view,
      mode: .horizontal
    )
    #expect(latestSeekHUD == IOSSeekGestureHUDState(targetTime: 120, startTime: 120, duration: 1800))

    coordinator.processPan(
      state: .changed,
      location: CGPoint(x: 260, y: 400),
      translation: CGPoint(x: 80, y: 0),
      in: view
    )
    #expect(abs((latestSeekHUD?.targetTime ?? 0) - 140) < 0.001)
    #expect(abs((latestSeekHUD?.deltaSeconds ?? 0) - 20) < 0.001)
    #expect(committedTargets.isEmpty)

    // 3. 拖动中触发外部物理音量回调不应覆盖当前横向进度 HUD
    driver.onExternalVolumeChange?(0.8)
    #expect(latestVerticalHUD == nil)
    #expect(abs((latestSeekHUD?.targetTime ?? 0) - 140) < 0.001)

    // 4. 拖动中途翻转至横屏（844x390）：锚点平滑重设为 140s，不跳变
    var didResetTranslation = false
    view.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
    coordinator.processPan(
      state: .changed,
      location: CGPoint(x: 420, y: 200),
      translation: CGPoint(x: 80, y: 0),
      in: view,
      resetTranslation: { didResetTranslation = true }
    )
    #expect(didResetTranslation)
    #expect(abs((latestSeekHUD?.targetTime ?? 0) - 140) < 0.001)
    #expect(abs((latestSeekHUD?.deltaSeconds ?? 0) - 20) < 0.001)

    // 横屏继续向左拖 40pt（-10s -> 130s，相对起点仍是 +10s），松手后一次性提交 seek
    coordinator.processPan(
      state: .changed,
      location: CGPoint(x: 380, y: 200),
      translation: CGPoint(x: -40, y: 0),
      in: view
    )
    #expect(abs((latestSeekHUD?.targetTime ?? 0) - 130) < 0.001)
    #expect(abs((latestSeekHUD?.deltaSeconds ?? 0) - 10) < 0.001)
    coordinator.processPan(
      state: .ended,
      location: CGPoint(x: 380, y: 200),
      translation: CGPoint(x: -40, y: 0),
      in: view
    )
    #expect(committedTargets.count == 1)
    #expect(abs(committedTargets[0] - 130) < 0.001)

    // 5. cancelled 手势不得提交 seek，并立即收起 HUD
    playbackTime = 300
    coordinator.processPan(
      state: .began,
      location: CGPoint(x: 420, y: 200),
      translation: .zero,
      in: view,
      mode: .horizontal
    )
    coordinator.processPan(
      state: .changed,
      location: CGPoint(x: 540, y: 200),
      translation: CGPoint(x: 120, y: 0),
      in: view
    )
    #expect(latestSeekHUD != nil)
    coordinator.processPan(
      state: .cancelled,
      location: CGPoint(x: 540, y: 200),
      translation: CGPoint(x: 120, y: 0),
      in: view
    )
    #expect(latestSeekHUD == nil)
    #expect(committedTargets.count == 1)

    coordinator.detach()
  }
}
#endif
