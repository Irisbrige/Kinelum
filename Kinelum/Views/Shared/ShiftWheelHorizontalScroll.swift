#if os(macOS)
import AppKit
import SwiftUI

/// Shift + 滚轮在横向滚动容器内转为横向滚动的偏移计算（纯函数，便于单元测试）。
nonisolated enum ShiftWheelScrollMath {
  /// 普通滚轮单行增量对应的横向位移（pt）。
  static let lineScrollStep: CGFloat = 40

  /// 将纵向滚轮增量换算为横向滚动后的目标偏移（已钳制到 `[0, maxOffset]`）。
  /// 方向：滚轮向下（`deltaY < 0`）→ 向右滚动（偏移增大）；向上 → 向左滚动。
  static func targetOffset(
    currentOffset: CGFloat,
    deltaY: CGFloat,
    isPrecise: Bool,
    maxOffset: CGFloat
  ) -> CGFloat {
    let clampedMax = max(0, maxOffset)
    guard deltaY.isFinite, deltaY != 0 else {
      return min(max(0, currentOffset), clampedMax)
    }
    let delta = isPrecise ? deltaY : deltaY * lineScrollStep
    let candidate = currentOffset - delta
    return min(max(0, candidate), clampedMax)
  }
}

/// App 级本地事件监听：光标位于横向可滚动容器内且按住 Shift 滚动滚轮时，
/// 将纵向滚轮增量转换为横向滚动，并在滚动期间锁定外层祖先滚动容器的偏移，
/// 避免整个页面同时纵向滚动。
@MainActor
final class ShiftWheelHorizontalScrollController {
  static let shared = ShiftWheelHorizontalScrollController()

  private struct AncestorLock {
    let scrollView: NSScrollView
    let clipView: NSClipView
    let origin: NSPoint
    let observer: NSObjectProtocol
  }

  private var monitor: Any?
  private var ancestorLocks: [ObjectIdentifier: AncestorLock] = [:]
  private var unlockWorkItem: DispatchWorkItem?

  private init() {}

  func install() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      self?.handle(event) ?? event
    }
  }

  func uninstall() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    unlockAncestors()
  }

  /// 返回 `nil` 表示事件已处理；返回原事件表示交给系统继续分发。
  func handle(_ event: NSEvent) -> NSEvent? {
    guard event.modifierFlags.contains(.shift) else { return event }
    guard let window = resolveWindow(for: event) else { return event }

    let location: NSPoint
    if event.window != nil {
      location = event.locationInWindow
    } else {
      location = window.convertPoint(fromScreen: NSEvent.mouseLocation)
    }

    guard let contentView = window.contentView,
          let scrollView = Self.horizontalScrollView(at: location, in: contentView)
    else {
      return event
    }

    // 在事件分发前先锁定祖先纵向滚动容器，防止 SwiftUI 同时滚动外层页面
    lockAncestors(of: scrollView)
    enforceAncestorLocks()
    scheduleAncestorUnlock()

    let delta = horizontalDelta(from: event)
    if delta != 0 {
      let clipView = scrollView.contentView
      let documentWidth = scrollView.documentView?.frame.width ?? 0
      let maxOffset = max(0, documentWidth - clipView.bounds.width)
      let target = ShiftWheelScrollMath.targetOffset(
        currentOffset: clipView.bounds.origin.x,
        deltaY: delta,
        isPrecise: event.hasPreciseScrollingDeltas,
        maxOffset: maxOffset
      )

      if target != clipView.bounds.origin.x {
        clipView.scroll(to: NSPoint(x: target, y: clipView.bounds.origin.y))
        scrollView.reflectScrolledClipView(clipView)
      }
    }
    return nil
  }

  // MARK: - Ancestor scroll locking

  func lockAncestors(of view: NSView) {
    var current = view.superview
    while let candidate = current {
      if let scrollView = candidate as? NSScrollView {
        let clipView = scrollView.contentView
        let id = ObjectIdentifier(clipView)
        if ancestorLocks[id] == nil {
          clipView.postsBoundsChangedNotifications = true
          let origin = clipView.bounds.origin
          let observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: nil
          ) { [weak self] _ in
            MainActor.assumeIsolated {
              self?.enforceAncestorLocks()
            }
          }
          ancestorLocks[id] = AncestorLock(
            scrollView: scrollView,
            clipView: clipView,
            origin: origin,
            observer: observer
          )
        }
      }
      current = candidate.superview
    }
  }

  func enforceAncestorLocks() {
    for lock in ancestorLocks.values {
      guard lock.clipView.bounds.origin != lock.origin else { continue }
      lock.clipView.scroll(to: lock.origin)
      lock.scrollView.reflectScrolledClipView(lock.clipView)
    }
  }

  private func scheduleAncestorUnlock() {
    unlockWorkItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        self?.unlockAncestors()
      }
    }
    unlockWorkItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
  }

  func unlockAncestors() {
    unlockWorkItem?.cancel()
    unlockWorkItem = nil
    for lock in ancestorLocks.values {
      NotificationCenter.default.removeObserver(lock.observer)
    }
    ancestorLocks.removeAll()
  }

  // MARK: - Window & view lookup

  /// 本地事件监听中滚轮事件的 `window` 可能为 nil，优先按光标位置解析所属窗口。
  private func resolveWindow(for event: NSEvent) -> NSWindow? {
    if let window = event.window {
      return window
    }
    let screenPoint = NSEvent.mouseLocation
    let windowNumber = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
    if windowNumber > 0, let window = NSApp.window(withWindowNumber: windowNumber) {
      return window
    }
    if let keyWindow = NSApp.keyWindow ?? NSApp.mainWindow, keyWindow.frame.contains(screenPoint) {
      return keyWindow
    }
    return NSApp.orderedWindows.first { $0.isVisible && $0.frame.contains(screenPoint) }
  }

  /// 在窗口视图层级中按光标位置查找最内层的可横向滚动 `NSScrollView`。
  /// 按子视图从前到后（上层优先）遍历，避免命中路由切换后残留在底层的旧页面滚动容器；
  /// 不依赖 hitTest 响应链，避免轮播箭头、渐变遮罩等覆盖视图挡住查找。
  static func horizontalScrollView(at point: NSPoint, in root: NSView) -> NSScrollView? {
    for subview in root.subviews.reversed() {
      if let match = horizontalScrollView(at: point, in: subview) {
        return match
      }
    }

    guard let scrollView = root as? NSScrollView,
          !scrollView.isHiddenOrHasHiddenAncestor,
          scrollView.alphaValue > 0.01,
          scrollView.window != nil
    else {
      return nil
    }

    let frameInWindow = scrollView.convert(scrollView.bounds, to: nil)
    guard frameInWindow.contains(point) else { return nil }

    let documentWidth = scrollView.documentView?.frame.width ?? 0
    let visibleWidth = scrollView.contentView.bounds.width
    guard documentWidth > visibleWidth + 1 else { return nil }

    return scrollView
  }

  /// 按住 Shift 时部分设备/系统可能已把纵向增量映射到横向，取绝对值较大的轴。
  private func horizontalDelta(from event: NSEvent) -> CGFloat {
    let deltaY = event.scrollingDeltaY
    let deltaX = event.scrollingDeltaX
    return abs(deltaX) > abs(deltaY) ? deltaX : deltaY
  }
}
#endif
