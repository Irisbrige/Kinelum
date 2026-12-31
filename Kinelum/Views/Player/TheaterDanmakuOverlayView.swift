import QuartzCore
import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// 原生 Core Animation GPU 合成弹幕层控制器：
/// - 所有滚动位移交由 `CABasicAnimation(keyPath: "position.x")` 在 GPU 端线性合成
/// - 暂停时烘焙每条弹幕当前停驻坐标并移除动画（Model == Presentation，杜绝冻结动画残影）
/// - 恢复或倍速切换时按剩余媒体时长重新挂载线性动画，保持 `containerLayer` 标准时间线不变
/// - 主线程仅以 20Hz（50ms）低频发射新弹幕与回收过期 `CALayer`（暂停/关闭/空弹幕时 0% CPU）
@MainActor
final class DanmakuLayerHostController {
  private static let maxPooledLayers = 80
  private static let tickIntervalSeconds: TimeInterval = 0.05
  static let scrollAnimationKey = "danmaku-scroll"

  private struct ActiveLayerEntry {
    let layer: CALayer
    let isScroll: Bool
    var startCenterX: CGFloat
    let endCenterX: CGFloat
    var totalMediaDuration: TimeInterval
    var startedHostTime: CFTimeInterval
    var appliedRate: Float
    var isAnimating: Bool
  }

  let containerLayer = CALayer()
  private var activeEntries: [Int64: ActiveLayerEntry] = [:]
  private var layerPool: [CALayer] = []
  private var tickTimer: Timer?

  private weak var engine: DanmakuRenderEngine?
  private var isEnabled: Bool = false
  private var isPlaying: Bool = false
  private var hasComments: Bool = false
  private var playbackRate: Float = 1.0
  private var bottomClearance: CGFloat = 74
  private var topMargin: CGFloat = 18
  private var displayScale: CGFloat = 2.0
  private var isIOSPlatform: Bool = false
  private var isPhoneDevice: Bool = false
  private var lastTimelineVersion: Int = -1
  private var lastSize: CGSize = .zero

  var activeLayerCount: Int {
    activeEntries.count
  }

  func layer(for id: Int64) -> CALayer? {
    activeEntries[id]?.layer
  }

  init() {
    containerLayer.masksToBounds = true
    containerLayer.backgroundColor = nil
    containerLayer.actions = [
      "position": NSNull(),
      "bounds": NSNull(),
      "frame": NSNull(),
      "sublayers": NSNull(),
      "opacity": NSNull(),
    ]
  }

  func configure(
    engine: DanmakuRenderEngine,
    isEnabled: Bool,
    isPlaying: Bool,
    hasComments: Bool,
    playbackRate: Float,
    opacity: Double,
    timelineVersion: Int,
    bottomClearance: CGFloat,
    topMargin: CGFloat,
    displayScale: CGFloat,
    isIOS: Bool,
    isPhone: Bool
  ) {
    let wasActive = self.isEnabled && self.hasComments
    let wasPlaying = self.isPlaying
    let prevRate = self.playbackRate
    let versionChanged = lastTimelineVersion != timelineVersion
    let safeRate = min(max(playbackRate, 0.25), 4.0)
    let rateChanged = abs(prevRate - safeRate) > 0.001

    self.engine = engine
    self.isEnabled = isEnabled
    self.isPlaying = isPlaying
    self.hasComments = hasComments
    self.playbackRate = safeRate
    self.bottomClearance = bottomClearance
    self.topMargin = topMargin
    self.displayScale = max(min(displayScale, 3.0), 1.0)
    self.isIOSPlatform = isIOS
    self.isPhoneDevice = isPhone
    self.lastTimelineVersion = timelineVersion

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    containerLayer.opacity = Float(min(max(opacity, 0.0), 1.0))
    CATransaction.commit()

    guard isEnabled && hasComments else {
      stopTimer()
      if wasActive {
        removeAllActiveLayers()
      }
      return
    }

    let hostNow = CACurrentMediaTime()

    if versionChanged {
      tickNow(at: hostNow)
    } else if !isPlaying && wasPlaying {
      freezeActiveAnimations(at: hostNow)
    } else if isPlaying && !wasPlaying {
      resumeOrRetimeActiveAnimations(rate: safeRate, at: hostNow)
    } else if isPlaying && rateChanged {
      freezeActiveAnimations(at: hostNow)
      resumeOrRetimeActiveAnimations(rate: safeRate, at: hostNow)
    }

    if isPlaying {
      startTimerIfNeeded()
      if !wasPlaying && !versionChanged {
        tickNow(at: hostNow)
      }
    } else {
      stopTimer()
    }
  }

  func updateBounds(_ bounds: CGRect) {
    guard bounds.width > 0, bounds.height > 0 else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    containerLayer.frame = bounds
    CATransaction.commit()

    let sizeChanged = abs(bounds.width - lastSize.width) > 4 || abs(bounds.height - lastSize.height) > 4
    lastSize = bounds.size
    if sizeChanged, isEnabled, hasComments {
      tickNow(at: CACurrentMediaTime())
    }
  }

  func detach(removeContainerFromSuperlayer: Bool) {
    stopTimer()
    removeAllActiveLayers()
    layerPool.removeAll()
    if removeContainerFromSuperlayer {
      containerLayer.removeFromSuperlayer()
    }
  }

  isolated deinit {
    stopTimer()
  }

  // MARK: - Timer & Step

  private func startTimerIfNeeded() {
    guard tickTimer == nil else { return }
    let timer = Timer(timeInterval: Self.tickIntervalSeconds, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.tickNow(at: CACurrentMediaTime())
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    tickTimer = timer
  }

  private func stopTimer() {
    tickTimer?.invalidate()
    tickTimer = nil
  }

  func tickNow(at hostNow: CFTimeInterval = CACurrentMediaTime()) {
    guard isEnabled, hasComments, let engine, containerLayer.bounds.width > 10, containerLayer.bounds.height > 10 else {
      return
    }
    let result = engine.step(
      at: hostNow,
      canvasSize: containerLayer.bounds.size,
      displayScale: displayScale,
      bottomSubtitleClearance: bottomClearance,
      topSafeMargin: topMargin,
      isIOS: isIOSPlatform,
      isPhone: isPhoneDevice
    )
    if result.didReset {
      removeAllActiveLayers()
    }
    for id in result.removedIDs {
      recycleLayer(for: id)
    }
    guard !result.spawned.isEmpty else { return }

    let containerHeight = containerLayer.bounds.height
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for event in result.spawned {
      spawnLayer(for: event, containerHeight: containerHeight, hostNow: hostNow)
    }
    CATransaction.commit()
  }

  // MARK: - Layer Pool & GPU Animation

  private func spawnLayer(
    for event: DanmakuSpawnEvent,
    containerHeight: CGFloat,
    hostNow: CFTimeInterval
  ) {
    if activeEntries[event.id] != nil {
      recycleLayer(for: event.id)
    }
    let layer = dequeueLayer()
    let size = event.sprite.pointSize
    layer.bounds = CGRect(origin: .zero, size: size)
    layer.contents = event.sprite.image
    layer.contentsScale = event.sprite.scale
    layer.contentsGravity = .resize

    switch event.kind {
    case let .scroll(startX, endX, y, remainingDuration):
      let layerY = convertedCenterY(topY: y, height: size.height, containerHeight: containerHeight)
      let startCenterX = startX + size.width * 0.5
      let endCenterX = endX + size.width * 0.5
      let safeMediaDuration = max(remainingDuration, 0.05)

      if isPlaying {
        layer.position = CGPoint(x: endCenterX, y: layerY)
        containerLayer.addSublayer(layer)
        attachScrollAnimation(
          to: layer,
          fromX: startCenterX,
          toX: endCenterX,
          wallDuration: safeMediaDuration / Double(playbackRate)
        )
        activeEntries[event.id] = ActiveLayerEntry(
          layer: layer,
          isScroll: true,
          startCenterX: startCenterX,
          endCenterX: endCenterX,
          totalMediaDuration: safeMediaDuration,
          startedHostTime: hostNow,
          appliedRate: playbackRate,
          isAnimating: true
        )
      } else {
        layer.position = CGPoint(x: startCenterX, y: layerY)
        containerLayer.addSublayer(layer)
        activeEntries[event.id] = ActiveLayerEntry(
          layer: layer,
          isScroll: true,
          startCenterX: startCenterX,
          endCenterX: endCenterX,
          totalMediaDuration: safeMediaDuration,
          startedHostTime: hostNow,
          appliedRate: playbackRate,
          isAnimating: false
        )
      }

    case let .fixed(centerX, y, remainingDuration):
      let layerY = convertedCenterY(topY: y, height: size.height, containerHeight: containerHeight)
      layer.position = CGPoint(x: centerX, y: layerY)
      containerLayer.addSublayer(layer)
      activeEntries[event.id] = ActiveLayerEntry(
        layer: layer,
        isScroll: false,
        startCenterX: centerX,
        endCenterX: centerX,
        totalMediaDuration: max(remainingDuration, 0.05),
        startedHostTime: hostNow,
        appliedRate: playbackRate,
        isAnimating: false
      )
    }
  }

  private func attachScrollAnimation(
    to layer: CALayer,
    fromX: CGFloat,
    toX: CGFloat,
    wallDuration: TimeInterval
  ) {
    let anim = CABasicAnimation(keyPath: "position.x")
    anim.fromValue = fromX
    anim.toValue = toX
    anim.duration = max(wallDuration, 0.05)
    anim.timingFunction = CAMediaTimingFunction(name: .linear)
    anim.isRemovedOnCompletion = false
    anim.fillMode = .forwards
    layer.add(anim, forKey: Self.scrollAnimationKey)
  }

  /// 暂停时将每条正在动画的滚动弹幕精确烘焙回 Model Layer 并移除动画，彻底消除残影
  private func freezeActiveAnimations(at hostNow: CFTimeInterval) {
    guard !activeEntries.isEmpty else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for id in activeEntries.keys {
      guard var entry = activeEntries[id], entry.isScroll, entry.isAnimating else { continue }
      let elapsedMedia = max(hostNow - entry.startedHostTime, 0) * Double(entry.appliedRate)
      let progress = min(max(elapsedMedia / max(entry.totalMediaDuration, 0.05), 0), 1)
      let minX = min(entry.startCenterX, entry.endCenterX)
      let maxX = max(entry.startCenterX, entry.endCenterX)

      let computedX = entry.startCenterX + (entry.endCenterX - entry.startCenterX) * CGFloat(progress)
      let frozenX: CGFloat
      if let presentationX = entry.layer.presentation()?.position.x,
         presentationX.isFinite,
         presentationX >= minX,
         presentationX <= maxX
      {
        frozenX = presentationX
      } else {
        frozenX = computedX
      }

      let totalSpan = abs(entry.endCenterX - entry.startCenterX)
      let remainingFraction: Double
      if totalSpan > 0.001 {
        remainingFraction = Double(abs(entry.endCenterX - frozenX) / totalSpan)
      } else {
        remainingFraction = 1.0 - progress
      }

      entry.layer.position = CGPoint(x: frozenX, y: entry.layer.position.y)
      entry.layer.removeAnimation(forKey: Self.scrollAnimationKey)
      entry.startCenterX = frozenX
      entry.totalMediaDuration = max(entry.totalMediaDuration * remainingFraction, 0.05)
      entry.isAnimating = false
      activeEntries[id] = entry
    }
    CATransaction.commit()
  }

  private func resumeOrRetimeActiveAnimations(rate: Float, at hostNow: CFTimeInterval) {
    guard !activeEntries.isEmpty else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for id in activeEntries.keys {
      guard var entry = activeEntries[id], entry.isScroll, !entry.isAnimating else { continue }
      let remainingMedia = max(entry.totalMediaDuration, 0.05)
      entry.layer.position = CGPoint(x: entry.endCenterX, y: entry.layer.position.y)
      attachScrollAnimation(
        to: entry.layer,
        fromX: entry.startCenterX,
        toX: entry.endCenterX,
        wallDuration: remainingMedia / Double(rate)
      )
      entry.startedHostTime = hostNow
      entry.appliedRate = rate
      entry.isAnimating = true
      activeEntries[id] = entry
    }
    CATransaction.commit()
  }

  private func convertedCenterY(topY: CGFloat, height: CGFloat, containerHeight: CGFloat) -> CGFloat {
    #if os(macOS)
    // macOS 默认坐标系原点在左下角，转换后无需翻转 layer，避免文字倒置
    containerHeight - (topY + height * 0.5)
    #else
    topY + height * 0.5
    #endif
  }

  private func dequeueLayer() -> CALayer {
    if let reused = layerPool.popLast() {
      return reused
    }
    let layer = CALayer()
    layer.actions = [
      "position": NSNull(),
      "bounds": NSNull(),
      "contents": NSNull(),
      "opacity": NSNull(),
    ]
    return layer
  }

  private func recycleLayer(for id: Int64) {
    guard let entry = activeEntries.removeValue(forKey: id) else { return }
    entry.layer.removeAllAnimations()
    entry.layer.contents = nil
    entry.layer.removeFromSuperlayer()
    if layerPool.count < Self.maxPooledLayers {
      layerPool.append(entry.layer)
    }
  }

  private func removeAllActiveLayers() {
    guard !activeEntries.isEmpty else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (_, entry) in activeEntries {
      entry.layer.removeAllAnimations()
      entry.layer.contents = nil
      entry.layer.removeFromSuperlayer()
      if layerPool.count < Self.maxPooledLayers {
        layerPool.append(entry.layer)
      }
    }
    activeEntries.removeAll(keepingCapacity: true)
    CATransaction.commit()
  }
}

/// 高性能原生弹幕叠加层（视频之上、字幕之下，全量点击穿透）
struct TheaterDanmakuOverlayView: View {
  @Environment(\.displayScale) private var displayScale
  let engine: DanmakuRenderEngine
  let isEnabled: Bool
  let isPlaying: Bool
  let hasComments: Bool
  let playbackRate: Float
  let timelineVersion: Int
  let opacity: Double
  let shouldShowChrome: Bool
  let isLandscapePhone: Bool

  var body: some View {
    if isEnabled && hasComments {
      let bottomClearance: CGFloat = shouldShowChrome
        ? (isLandscapePhone ? 96 : 112)
        : (isLandscapePhone ? 58 : 74)
      let topMargin: CGFloat = isLandscapePhone ? 12 : 18

      #if os(macOS)
      DanmakuMacLayerRepresentable(
        engine: engine,
        isEnabled: isEnabled,
        isPlaying: isPlaying,
        hasComments: hasComments,
        playbackRate: playbackRate,
        timelineVersion: timelineVersion,
        opacity: opacity,
        bottomClearance: bottomClearance,
        topMargin: topMargin,
        displayScale: displayScale
      )
      .ignoresSafeArea()
      .allowsHitTesting(false)
      #elseif os(iOS)
      DanmakuIOSLayerRepresentable(
        engine: engine,
        isEnabled: isEnabled,
        isPlaying: isPlaying,
        hasComments: hasComments,
        playbackRate: playbackRate,
        timelineVersion: timelineVersion,
        opacity: opacity,
        bottomClearance: bottomClearance,
        topMargin: topMargin,
        displayScale: displayScale
      )
      .ignoresSafeArea()
      .allowsHitTesting(false)
      #endif
    }
  }
}

#if os(macOS)
/// 严格遵循 AppKit Layer-Hosting View 规范：先赋值 `self.layer`，再设 `self.wantsLayer = true`
private final class DanmakuMacHostView: NSView {
  let hostController = DanmakuLayerHostController()

  override var isOpaque: Bool { false }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    layer = hostController.containerLayer
    wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }

  override func layout() {
    super.layout()
    hostController.updateBounds(bounds)
  }
}

private struct DanmakuMacLayerRepresentable: NSViewRepresentable {
  let engine: DanmakuRenderEngine
  let isEnabled: Bool
  let isPlaying: Bool
  let hasComments: Bool
  let playbackRate: Float
  let timelineVersion: Int
  let opacity: Double
  let bottomClearance: CGFloat
  let topMargin: CGFloat
  let displayScale: CGFloat

  func makeNSView(context: Context) -> DanmakuMacHostView {
    let view = DanmakuMacHostView()
    apply(to: view)
    return view
  }

  func updateNSView(_ nsView: DanmakuMacHostView, context: Context) {
    apply(to: nsView)
  }

  static func dismantleNSView(_ nsView: DanmakuMacHostView, coordinator: ()) {
    // 根 layer 归属 NSView，卸载时仅清理子层与定时器
    nsView.hostController.detach(removeContainerFromSuperlayer: false)
  }

  private func apply(to view: DanmakuMacHostView) {
    view.hostController.updateBounds(view.bounds)
    view.hostController.configure(
      engine: engine,
      isEnabled: isEnabled,
      isPlaying: isPlaying,
      hasComments: hasComments,
      playbackRate: playbackRate,
      opacity: opacity,
      timelineVersion: timelineVersion,
      bottomClearance: bottomClearance,
      topMargin: topMargin,
      displayScale: displayScale,
      isIOS: false,
      isPhone: false
    )
  }
}
#elseif os(iOS)
private final class DanmakuIOSHostView: UIView {
  let hostController = DanmakuLayerHostController()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    layer.addSublayer(hostController.containerLayer)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    hostController.updateBounds(bounds)
  }
}

private struct DanmakuIOSLayerRepresentable: UIViewRepresentable {
  let engine: DanmakuRenderEngine
  let isEnabled: Bool
  let isPlaying: Bool
  let hasComments: Bool
  let playbackRate: Float
  let timelineVersion: Int
  let opacity: Double
  let bottomClearance: CGFloat
  let topMargin: CGFloat
  let displayScale: CGFloat

  func makeUIView(context: Context) -> DanmakuIOSHostView {
    let view = DanmakuIOSHostView()
    apply(to: view)
    return view
  }

  func updateUIView(_ uiView: DanmakuIOSHostView, context: Context) {
    apply(to: uiView)
  }

  static func dismantleUIView(_ uiView: DanmakuIOSHostView, coordinator: ()) {
    uiView.hostController.detach(removeContainerFromSuperlayer: true)
  }

  private func apply(to view: DanmakuIOSHostView) {
    view.hostController.updateBounds(view.bounds)
    view.hostController.configure(
      engine: engine,
      isEnabled: isEnabled,
      isPlaying: isPlaying,
      hasComments: hasComments,
      playbackRate: playbackRate,
      opacity: opacity,
      timelineVersion: timelineVersion,
      bottomClearance: bottomClearance,
      topMargin: topMargin,
      displayScale: displayScale,
      isIOS: true,
      isPhone: UIDevice.current.userInterfaceIdiom == .phone
    )
  }
}
#endif
