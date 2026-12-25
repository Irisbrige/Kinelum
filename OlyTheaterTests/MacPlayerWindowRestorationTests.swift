#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import OlyTheater

@Suite(.serialized)
@MainActor
struct MacPlayerWindowRestorationTests {
  @Test func playerWindowObserverDisablesWindowRestorationAndHandlesTermination() async {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.isRestorable = true
    defer { window.close() }

    var didTerminate = false
    let host = NSHostingView(
      rootView: MacPlayerWindowObserver(
        isFullScreen: .constant(false),
        onApplicationWillTerminate: {
          didTerminate = true
        }
      )
    )
    window.contentView = host
    window.layoutIfNeeded()

    #expect(window.isRestorable == false)

    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
    #expect(didTerminate)
  }

  @Test func orphanedPlayerWindowCloserHidesClosesWindowAndEnsuresMainWindowOnce() async {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.isRestorable = true
    defer { window.close() }

    var ensureMainCount = 0
    let host = NSHostingView(
      rootView: OrphanedPlayerWindowCloser(onEnsureMainWindow: {
        ensureMainCount += 1
      })
    )
    window.contentView = host
    window.orderFront(nil)
    window.layoutIfNeeded()

    // 挂载至窗口后应立即禁用恢复并隐身
    #expect(window.isRestorable == false)
    #expect(window.alphaValue == 0)

    // 等待主线程异步清理执行完成
    try? await Task.sleep(for: .milliseconds(80))

    #expect(ensureMainCount == 1)
    #expect(window.isVisible == false)
  }
}
#endif
