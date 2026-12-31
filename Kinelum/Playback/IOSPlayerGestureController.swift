#if os(iOS)
import AVFAudio
import CoreGraphics
import Foundation
import MediaPlayer
import QuartzCore
import UIKit

/// iOS 播放页面垂直滑动手势控制目标
nonisolated enum IOSVerticalGestureTarget: Equatable, Sendable {
  /// 左侧半屏：调整系统屏幕亮度
  case brightness
  /// 右侧半屏：调整系统媒体音量
  case volume
}

/// iOS 垂直滑动手势即时 HUD 状态
nonisolated struct IOSVerticalGestureHUDState: Equatable, Sendable {
  let target: IOSVerticalGestureTarget
  let value: Double
}

/// iOS 横向滑动进度手势即时 HUD 状态
nonisolated struct IOSSeekGestureHUDState: Equatable, Sendable {
  let targetTime: TimeInterval
  let startTime: TimeInterval
  let duration: TimeInterval

  var deltaSeconds: TimeInterval {
    targetTime - startTime
  }

  var progress: Double {
    guard duration.isFinite, duration > 0 else { return 0 }
    return min(max(targetTime / duration, 0), 1)
  }

  var startProgress: Double {
    guard duration.isFinite, duration > 0 else { return 0 }
    return min(max(startTime / duration, 0), 1)
  }
}

/// iOS 播放手势识别方向模式
nonisolated enum IOSPlayerPanGestureMode: Equatable, Sendable {
  case vertical
  case horizontal
}

/// iOS 播放手势纯几何计算，统一适配竖屏、左右横屏与 iPad 分屏/全屏尺寸
nonisolated enum IOSPlayerGestureGeometry {
  /// 系统顶部/底部手势保护区最小高度（防止与控制中心/通知中心下拉、底部 Home Indicator 上滑冲突）
  static let minimumVerticalEdgeGuard: CGFloat = 28
  /// 屏幕左右边缘保护区宽度（避免与边缘返回手势冲突）
  static let horizontalEdgeGuard: CGFloat = 14
  /// 横向拖动进度时左右边缘保护区宽度（预留略宽防误触系统边缘手势）
  static let horizontalSeekEdgeGuard: CGFloat = 20
  /// 判定为垂直滑动所需的 |vy| / |vx| 最小比例
  static let verticalVelocityDominanceRatio: CGFloat = 1.15
  /// 判定为横向滑动所需的 |vx| / |vy| 最小比例
  static let horizontalVelocityDominanceRatio: CGFloat = 1.15
  /// 横向拖动灵敏度上限（秒/pt）：40pt ≈ 10s，100pt ≈ 25s
  static let maxSeekSecondsPerPoint: Double = 0.25

  private static func isInsideGestureArea(
    _ startPoint: CGPoint,
    bounds: CGRect,
    safeAreaInsets: UIEdgeInsets,
    sideGuardMinimum: CGFloat
  ) -> Bool {
    guard bounds.width > 1, bounds.height > 1 else { return false }
    let topGuard = min(max(safeAreaInsets.top, minimumVerticalEdgeGuard), bounds.height * 0.35)
    let bottomGuard = min(max(safeAreaInsets.bottom, minimumVerticalEdgeGuard), bounds.height * 0.35)
    let sideGuard = min(sideGuardMinimum, bounds.width * 0.25)

    let insideHorizontal = startPoint.x >= bounds.minX + sideGuard
      && startPoint.x <= bounds.maxX - sideGuard
    let insideVertical = startPoint.y >= bounds.minY + topGuard
      && startPoint.y <= bounds.maxY - bottomGuard
    return insideHorizontal && insideVertical
  }

  static func shouldBeginVerticalPan(
    startPoint: CGPoint,
    velocity: CGPoint,
    bounds: CGRect,
    safeAreaInsets: UIEdgeInsets
  ) -> Bool {
    guard abs(velocity.y) > 1, abs(velocity.y) > abs(velocity.x) * verticalVelocityDominanceRatio else {
      return false
    }
    return isInsideGestureArea(
      startPoint,
      bounds: bounds,
      safeAreaInsets: safeAreaInsets,
      sideGuardMinimum: horizontalEdgeGuard
    )
  }

  static func shouldBeginHorizontalPan(
    startPoint: CGPoint,
    velocity: CGPoint,
    bounds: CGRect,
    safeAreaInsets: UIEdgeInsets
  ) -> Bool {
    guard abs(velocity.x) > 1, abs(velocity.x) > abs(velocity.y) * horizontalVelocityDominanceRatio else {
      return false
    }
    return isInsideGestureArea(
      startPoint,
      bounds: bounds,
      safeAreaInsets: safeAreaInsets,
      sideGuardMinimum: horizontalSeekEdgeGuard
    )
  }

  /// 按当前朝向下视图可视宽度的中线区分左右半屏：左亮度、右音量
  static func target(for startPoint: CGPoint, in bounds: CGRect) -> IOSVerticalGestureTarget {
    startPoint.x < bounds.midX ? .brightness : .volume
  }

  /// 竖屏与横屏自适应的满量程滑动距离（pt）：
  /// 横屏高度较矮时按高度比例收敛，避免单手划不满；竖屏与 iPad 封顶 320pt 保证顺手灵敏度
  static func travelDistance(forHeight height: CGFloat) -> CGFloat {
    min(max(height * 0.58, 180), 320)
  }

  /// 上滑（translationY < 0）增大数值、下滑减小数值，并夹紧到 0...1
  static func adjustedValue(
    startingAt initial: Double,
    translationY: CGFloat,
    containerHeight: CGFloat
  ) -> Double {
    let distance = travelDistance(forHeight: containerHeight)
    let delta = Double(-translationY / distance)
    return min(max(initial + delta, 0.0), 1.0)
  }

  /// 计算当前视图宽度对应的横向满屏拖动跨度（秒）：
  /// 长片按 `0.25 s/pt` 换算以保持跨方向一致的手指阻尼感；短片封顶为总时长以免一划即跳至片头/片尾
  static func seekSpan(forDuration duration: TimeInterval, containerWidth: CGFloat) -> TimeInterval {
    guard duration.isFinite, duration > 0, containerWidth > 0 else { return 0 }
    return min(duration, Double(containerWidth) * maxSeekSecondsPerPoint)
  }

  /// 右滑（translationX > 0）快进、左滑（translationX < 0）快退，并夹紧到 0...duration
  static func adjustedSeekTime(
    startingAt initial: TimeInterval,
    translationX: CGFloat,
    containerWidth: CGFloat,
    duration: TimeInterval
  ) -> TimeInterval {
    guard duration.isFinite, duration > 0, containerWidth > 0 else { return max(initial, 0) }
    let span = seekSpan(forDuration: duration, containerWidth: containerWidth)
    let delta = Double(translationX / containerWidth) * span
    return min(max(initial + delta, 0), duration)
  }
}

/// 抽象 iOS 系统亮度与系统音量驱动，便于真机控制与单元测试隔离
@MainActor
protocol IOSSystemControlDriver: AnyObject {
  var onExternalVolumeChange: ((Double) -> Void)? { get set }
  func prepare(in hostView: UIView)
  func currentBrightness(in view: UIView) -> Double
  func setBrightness(_ value: Double, in view: UIView)
  func currentVolume() -> Double
  func beginVolumeGesture(in hostView: UIView)
  func setVolume(_ value: Double)
  func endVolumeGesture()
  func teardown()
}

/// 真机系统亮度与系统音量控制器：
/// - 亮度通过当前窗口所在 `UIWindowScene.screen.brightness` 实时调节；
/// - 音量通过挂载在屏外且保持可见态（`alpha = 0.01`, `!isHidden`）的 `MPVolumeView` 内部 `UISlider` 调节，
///   确保 iOS 17+/26 下 MediaRemote 音频路由保持激活；同时监听 `AVAudioSession.outputVolume` KVO，
///   使物理音量键也能同步展示播放器玻璃音量指示条。
@MainActor
final class DefaultIOSSystemControlDriver: IOSSystemControlDriver {
  var onExternalVolumeChange: ((Double) -> Void)?

  private var volumeView: MPVolumeView?
  private var outputVolumeObservation: NSKeyValueObservation?
  private var suppressExternalVolumeUntil: CFTimeInterval = 0

  func prepare(in hostView: UIView) {
    _ = ensureVolumeViewAttached(to: hostView)
    startObservingSystemVolumeIfNeeded()
  }

  func currentBrightness(in view: UIView) -> Double {
    guard let screen = resolveScreen(for: view) else { return 0.5 }
    return min(max(Double(screen.brightness), 0.0), 1.0)
  }

  func setBrightness(_ value: Double, in view: UIView) {
    guard let screen = resolveScreen(for: view) else { return }
    screen.brightness = CGFloat(min(max(value, 0.0), 1.0))
  }

  func currentVolume() -> Double {
    let output = AVAudioSession.sharedInstance().outputVolume
    if output.isFinite {
      return min(max(Double(output), 0.0), 1.0)
    }
    if let slider = volumeSlider() {
      return min(max(Double(slider.value), 0.0), 1.0)
    }
    return 0.5
  }

  func beginVolumeGesture(in hostView: UIView) {
    _ = ensureVolumeViewAttached(to: hostView)
    suppressExternalVolumeUntil = CACurrentMediaTime() + 0.5
  }

  func setVolume(_ value: Double) {
    suppressExternalVolumeUntil = CACurrentMediaTime() + 0.5
    guard let slider = volumeSlider() else { return }
    let clamped = Float(min(max(value, 0.0), 1.0))
    DispatchQueue.main.async { [weak slider] in
      guard let slider else { return }
      slider.setValue(clamped, animated: false)
      slider.sendActions(for: .valueChanged)
    }
  }

  func endVolumeGesture() {
    suppressExternalVolumeUntil = CACurrentMediaTime() + 0.45
    guard let slider = volumeSlider() else { return }
    DispatchQueue.main.async { [weak slider] in
      guard let slider else { return }
      slider.sendActions(for: [.valueChanged, .touchUpInside])
    }
  }

  func teardown() {
    outputVolumeObservation?.invalidate()
    outputVolumeObservation = nil
    volumeView?.removeFromSuperview()
    volumeView = nil
  }

  private func startObservingSystemVolumeIfNeeded() {
    guard outputVolumeObservation == nil else { return }
    let session = AVAudioSession.sharedInstance()
    outputVolumeObservation = session.observe(\.outputVolume, options: [.new]) { @Sendable [weak self] _, change in
      guard let volume = change.newValue, volume.isFinite else { return }
      let clamped = min(max(Double(volume), 0.0), 1.0)
      Task { @MainActor [weak self] in
        guard let self else { return }
        guard CACurrentMediaTime() >= self.suppressExternalVolumeUntil else { return }
        self.onExternalVolumeChange?(clamped)
      }
    }
  }

  private func resolveScreen(for view: UIView) -> UIScreen? {
    if let screen = view.window?.windowScene?.screen {
      return screen
    }
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene {
        return windowScene.screen
      }
    }
    return nil
  }

  private func ensureVolumeViewAttached(to hostView: UIView) -> MPVolumeView {
    let targetContainer: UIView = hostView.window ?? hostView
    if let existing = volumeView {
      if existing.superview !== targetContainer {
        existing.removeFromSuperview()
        targetContainer.addSubview(existing)
        existing.layoutIfNeeded()
      }
      return existing
    }

    let created = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 100, height: 40))
    created.showsVolumeSlider = true
    created.alpha = 0.01
    created.isUserInteractionEnabled = false
    created.isHidden = false
    targetContainer.addSubview(created)
    created.layoutIfNeeded()
    volumeView = created
    return created
  }

  private func volumeSlider() -> UISlider? {
    guard let volumeView else { return nil }
    return Self.findSlider(in: volumeView)
  }

  private static func findSlider(in root: UIView) -> UISlider? {
    for subview in root.subviews {
      if let slider = subview as? UISlider {
        return slider
      }
      if let nested = findSlider(in: subview) {
        return nested
      }
    }
    return nil
  }
}

/// 管理 iOS 播放画面上的单指滑动手势（垂直左亮右音、横向拖动播放进度），自动适配横竖屏尺寸与旋转切换
@MainActor
final class IOSPlayerVerticalGestureCoordinator: NSObject, UIGestureRecognizerDelegate {
  var isEnabled: Bool = true
  var onHUDUpdate: ((IOSVerticalGestureHUDState?) -> Void)?
  var onVolumeRaised: (() -> Void)?
  var onSeekHUDUpdate: ((IOSSeekGestureHUDState?) -> Void)?
  var onSeekCommit: ((TimeInterval) -> Void)?
  var currentTimeProvider: (() -> TimeInterval)?
  var currentDurationProvider: (() -> TimeInterval)?

  private let driver: any IOSSystemControlDriver
  private weak var attachedView: UIView?
  private var panRecognizer: UIPanGestureRecognizer?

  private var pendingMode: IOSPlayerPanGestureMode?
  private var activeMode: IOSPlayerPanGestureMode?
  private var activeTarget: IOSVerticalGestureTarget?
  private var initialValue: Double = 0
  private var lastAppliedValue: Double = 0
  private var seekStartTime: TimeInterval = 0
  private var seekAnchorTime: TimeInterval = 0
  private var lastSeekTargetTime: TimeInterval = 0
  private var seekDuration: TimeInterval = 0
  private var gestureBoundsSize: CGSize = .zero
  private var hudDismissTask: Task<Void, Never>?

  init(driver: any IOSSystemControlDriver = DefaultIOSSystemControlDriver()) {
    self.driver = driver
    super.init()
    self.driver.onExternalVolumeChange = { [weak self] volume in
      guard let self, self.activeMode == nil, self.activeTarget == nil else { return }
      self.onSeekHUDUpdate?(nil)
      self.onHUDUpdate?(IOSVerticalGestureHUDState(target: .volume, value: volume))
      self.scheduleHUDDismiss()
    }
  }

  func attach(to view: UIView) {
    if attachedView === view {
      if view.window != nil {
        driver.prepare(in: view)
      }
      return
    }
    if attachedView != nil {
      detach()
    }
    let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
    pan.maximumNumberOfTouches = 1
    pan.cancelsTouchesInView = true
    pan.delaysTouchesBegan = false
    pan.delegate = self
    view.addGestureRecognizer(pan)
    attachedView = view
    panRecognizer = pan
    driver.prepare(in: view)
  }

  func detach() {
    hudDismissTask?.cancel()
    hudDismissTask = nil
    if activeMode == .vertical, activeTarget == .volume {
      driver.endVolumeGesture()
    }
    pendingMode = nil
    activeMode = nil
    activeTarget = nil
    onHUDUpdate?(nil)
    onSeekHUDUpdate?(nil)
    onHUDUpdate = nil
    onVolumeRaised = nil
    onSeekHUDUpdate = nil
    onSeekCommit = nil
    currentTimeProvider = nil
    currentDurationProvider = nil
    driver.onExternalVolumeChange = nil
    if let panRecognizer, let attachedView {
      attachedView.removeGestureRecognizer(panRecognizer)
    }
    panRecognizer = nil
    attachedView = nil
    driver.teardown()
  }

  // MARK: - UIGestureRecognizerDelegate

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard isEnabled,
          let pan = gestureRecognizer as? UIPanGestureRecognizer,
          let view = pan.view
    else {
      pendingMode = nil
      return false
    }
    let startPoint = pan.location(in: view)
    let velocity = pan.velocity(in: view)
    if IOSPlayerGestureGeometry.shouldBeginVerticalPan(
      startPoint: startPoint,
      velocity: velocity,
      bounds: view.bounds,
      safeAreaInsets: view.safeAreaInsets
    ) {
      pendingMode = .vertical
      return true
    }
    if IOSPlayerGestureGeometry.shouldBeginHorizontalPan(
      startPoint: startPoint,
      velocity: velocity,
      bounds: view.bounds,
      safeAreaInsets: view.safeAreaInsets
    ),
       let duration = currentDurationProvider?(),
       duration.isFinite,
       duration > 0
    {
      pendingMode = .horizontal
      return true
    }
    pendingMode = nil
    return false
  }

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    false
  }

  // MARK: - Gesture Handling

  @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
    guard let view = pan.view else { return }
    processPan(
      state: pan.state,
      location: pan.location(in: view),
      translation: pan.translation(in: view),
      in: view,
      resetTranslation: {
        pan.setTranslation(.zero, in: view)
      }
    )
  }

  /// 核心状态机（抽离以便在单元测试中直接驱动并验证横竖屏与中途旋转行为）
  func processPan(
    state: UIGestureRecognizer.State,
    location: CGPoint,
    translation: CGPoint,
    in view: UIView,
    mode overrideMode: IOSPlayerPanGestureMode? = nil,
    resetTranslation: () -> Void = {}
  ) {
    switch state {
    case .began:
      hudDismissTask?.cancel()
      hudDismissTask = nil
      let resolvedMode = overrideMode ?? pendingMode ?? (abs(translation.x) > abs(translation.y) ? .horizontal : .vertical)
      pendingMode = nil
      gestureBoundsSize = view.bounds.size

      switch resolvedMode {
      case .vertical:
        onSeekHUDUpdate?(nil)
        activeMode = .vertical
        let target = IOSPlayerGestureGeometry.target(for: location, in: view.bounds)
        activeTarget = target
        switch target {
        case .brightness:
          initialValue = driver.currentBrightness(in: view)
        case .volume:
          driver.beginVolumeGesture(in: view)
          initialValue = driver.currentVolume()
        }
        lastAppliedValue = initialValue
        onHUDUpdate?(IOSVerticalGestureHUDState(target: target, value: initialValue))

      case .horizontal:
        let duration = currentDurationProvider?() ?? 0
        guard duration.isFinite, duration > 0 else {
          activeMode = nil
          activeTarget = nil
          return
        }
        onHUDUpdate?(nil)
        activeMode = .horizontal
        activeTarget = nil
        let rawCurrent = currentTimeProvider?() ?? 0
        let clampedStart = rawCurrent.isFinite ? min(max(rawCurrent, 0), duration) : 0
        seekDuration = duration
        seekStartTime = clampedStart
        seekAnchorTime = clampedStart
        lastSeekTargetTime = clampedStart
        onSeekHUDUpdate?(IOSSeekGestureHUDState(
          targetTime: clampedStart,
          startTime: clampedStart,
          duration: duration
        ))
      }

    case .changed:
      switch activeMode {
      case .vertical:
        guard let target = activeTarget else { return }
        var effectiveTranslationY = translation.y
        // 滑动过程中如果发生横竖屏翻转，按当前进度重设基准点，防止亮度/音量突然跳变
        if abs(view.bounds.width - gestureBoundsSize.width) > 40
          || abs(view.bounds.height - gestureBoundsSize.height) > 40
        {
          gestureBoundsSize = view.bounds.size
          initialValue = lastAppliedValue
          resetTranslation()
          effectiveTranslationY = 0
        }

        let nextValue = IOSPlayerGestureGeometry.adjustedValue(
          startingAt: initialValue,
          translationY: effectiveTranslationY,
          containerHeight: view.bounds.height
        )
        switch target {
        case .brightness:
          driver.setBrightness(nextValue, in: view)
        case .volume:
          driver.setVolume(nextValue)
          if nextValue > lastAppliedValue + 0.005 {
            onVolumeRaised?()
          }
        }
        lastAppliedValue = nextValue
        onHUDUpdate?(IOSVerticalGestureHUDState(target: target, value: nextValue))

      case .horizontal:
        var effectiveTranslationX = translation.x
        // 滑动过程中如果发生横竖屏翻转，按当前目标时间重设锚点，防止进度突然跳变
        if abs(view.bounds.width - gestureBoundsSize.width) > 40
          || abs(view.bounds.height - gestureBoundsSize.height) > 40
        {
          gestureBoundsSize = view.bounds.size
          seekAnchorTime = lastSeekTargetTime
          resetTranslation()
          effectiveTranslationX = 0
        }

        let nextTarget = IOSPlayerGestureGeometry.adjustedSeekTime(
          startingAt: seekAnchorTime,
          translationX: effectiveTranslationX,
          containerWidth: view.bounds.width,
          duration: seekDuration
        )
        lastSeekTargetTime = nextTarget
        onSeekHUDUpdate?(IOSSeekGestureHUDState(
          targetTime: nextTarget,
          startTime: seekStartTime,
          duration: seekDuration
        ))

      case nil:
        return
      }

    case .ended:
      switch activeMode {
      case .vertical:
        if activeTarget == .volume {
          driver.endVolumeGesture()
        }
        activeTarget = nil
        activeMode = nil
        pendingMode = nil
        scheduleHUDDismiss()

      case .horizontal:
        let target = lastSeekTargetTime
        let start = seekStartTime
        activeMode = nil
        pendingMode = nil
        if abs(target - start) >= 0.1 {
          onSeekCommit?(target)
        }
        scheduleHUDDismiss()

      case nil:
        pendingMode = nil
      }

    case .cancelled, .failed:
      if activeMode == .vertical, activeTarget == .volume {
        driver.endVolumeGesture()
      }
      let wasHorizontal = activeMode == .horizontal
      activeTarget = nil
      activeMode = nil
      pendingMode = nil
      if wasHorizontal {
        hudDismissTask?.cancel()
        hudDismissTask = nil
        onSeekHUDUpdate?(nil)
      } else {
        scheduleHUDDismiss()
      }

    default:
      break
    }
  }

  private func scheduleHUDDismiss() {
    hudDismissTask?.cancel()
    hudDismissTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(650))
      guard let self, !Task.isCancelled else { return }
      self.onHUDUpdate?(nil)
      self.onSeekHUDUpdate?(nil)
      self.hudDismissTask = nil
    }
  }
}
#endif
