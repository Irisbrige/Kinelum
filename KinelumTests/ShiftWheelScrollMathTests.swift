import CoreGraphics
#if os(macOS)
import AppKit
#endif
@testable import Kinelum
import Testing

#if os(macOS)
@Suite("ShiftWheelScrollMath")
struct ShiftWheelScrollMathTests {
  @Test func wheelDownScrollsRight() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 0,
      deltaY: -1,
      isPrecise: false,
      maxOffset: 500
    )
    #expect(target == ShiftWheelScrollMath.lineScrollStep)
  }

  @Test func wheelUpScrollsLeft() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 200,
      deltaY: 1,
      isPrecise: false,
      maxOffset: 500
    )
    #expect(target == 200 - ShiftWheelScrollMath.lineScrollStep)
  }

  @Test func preciseDeltaAppliesOneToOne() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 100,
      deltaY: -12.5,
      isPrecise: true,
      maxOffset: 500
    )
    #expect(target == 112.5)
  }

  @Test func clampsToLeadingEdge() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 10,
      deltaY: 10,
      isPrecise: true,
      maxOffset: 500
    )
    #expect(target == 0)
  }

  @Test func clampsToTrailingEdge() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 480,
      deltaY: -20,
      isPrecise: true,
      maxOffset: 500
    )
    #expect(target == 500)
  }

  @Test func zeroDeltaKeepsCurrentOffsetWithinBounds() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 120,
      deltaY: 0,
      isPrecise: true,
      maxOffset: 500
    )
    #expect(target == 120)
  }

  @Test func nonPositiveMaxOffsetLocksToZero() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 40,
      deltaY: -5,
      isPrecise: true,
      maxOffset: -10
    )
    #expect(target == 0)
  }

  @Test func ignoresNonFiniteDelta() {
    let target = ShiftWheelScrollMath.targetOffset(
      currentOffset: 80,
      deltaY: .nan,
      isPrecise: true,
      maxOffset: 500
    )
    #expect(target == 80)
  }
}

@MainActor
@Suite("ShiftWheelHorizontalScrollController")
struct ShiftWheelHorizontalScrollControllerTests {
  private func makeWindow(
    scrollFrame: NSRect,
    documentSize: NSSize,
    withOverlay: Bool
  ) -> (NSWindow, NSScrollView, NSView) {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let scrollView = NSScrollView(frame: scrollFrame)
    scrollView.documentView = NSView(frame: NSRect(origin: .zero, size: documentSize))
    container.addSubview(scrollView)
    if withOverlay {
      // 模拟轮播箭头 / 渐变遮罩：覆盖在横向容器之上的兄弟视图
      let overlay = NSView(frame: scrollFrame)
      container.addSubview(overlay)
    }
    window.contentView = container
    return (window, scrollView, container)
  }

  @Test func findsHorizontalScrollViewUnderOverlaySibling() {
    let (_, scrollView, container) = makeWindow(
      scrollFrame: NSRect(x: 20, y: 100, width: 300, height: 120),
      documentSize: NSSize(width: 900, height: 120),
      withOverlay: true
    )

    let found = ShiftWheelHorizontalScrollController.horizontalScrollView(
      at: NSPoint(x: 100, y: 150),
      in: container
    )
    #expect(found === scrollView)
  }

  @Test func ignoresContainerWithoutHorizontalOverflow() {
    let (_, _, container) = makeWindow(
      scrollFrame: NSRect(x: 20, y: 100, width: 300, height: 120),
      documentSize: NSSize(width: 200, height: 120),
      withOverlay: false
    )

    let found = ShiftWheelHorizontalScrollController.horizontalScrollView(
      at: NSPoint(x: 100, y: 150),
      in: container
    )
    #expect(found == nil)
  }

  @Test func ignoresPointOutsideHorizontalContainer() {
    let (_, _, container) = makeWindow(
      scrollFrame: NSRect(x: 20, y: 100, width: 300, height: 120),
      documentSize: NSSize(width: 900, height: 120),
      withOverlay: false
    )

    let found = ShiftWheelHorizontalScrollController.horizontalScrollView(
      at: NSPoint(x: 360, y: 150),
      in: container
    )
    #expect(found == nil)
  }

  @Test func prefersTopmostOverlappingHorizontalScrollView() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let frame = NSRect(x: 20, y: 100, width: 300, height: 120)
    let stale = NSScrollView(frame: frame)
    stale.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 120))
    container.addSubview(stale)
    let active = NSScrollView(frame: frame)
    active.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 120))
    container.addSubview(active)
    window.contentView = container

    let found = ShiftWheelHorizontalScrollController.horizontalScrollView(
      at: NSPoint(x: 100, y: 150),
      in: container
    )
    #expect(found === active)
  }

  @Test func lockAncestorsRevertsOuterVerticalScroll() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let outerDocument = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 1200))
    outer.documentView = outerDocument
    let inner = NSScrollView(frame: NSRect(x: 20, y: 100, width: 300, height: 120))
    inner.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 120))
    outerDocument.addSubview(inner)
    container.addSubview(outer)
    window.contentView = container

    let controller = ShiftWheelHorizontalScrollController.shared
    controller.unlockAncestors()
    controller.lockAncestors(of: inner)
    defer { controller.unlockAncestors() }

    // 模拟 SwiftUI 在外层纵向页面同时滚动
    outer.contentView.scroll(to: NSPoint(x: 0, y: 200))
    #expect(outer.contentView.bounds.origin == .zero)

    // 解锁后外层恢复可滚动
    controller.unlockAncestors()
    outer.contentView.scroll(to: NSPoint(x: 0, y: 200))
    #expect(outer.contentView.bounds.origin.y == 200)
  }
}

private final class FlippedView: NSView {
  override var isFlipped: Bool { true }
}
#endif
