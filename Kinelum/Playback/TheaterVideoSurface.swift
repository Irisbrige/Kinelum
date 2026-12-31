import KineCore
import SwiftUI

#if canImport(AppKit)
import AppKit

struct TheaterVideoSurface: NSViewRepresentable {
  let session: TheaterPlaybackSession
  var clickToTogglePlayPause: Bool = TheaterSettingsDefaults.clickToTogglePlayPause
  var onToggleFullScreen: (() -> Void)? = nil

  func makeNSView(context: Context) -> NSView {
    let view = session.engine.makeVideoHostView()
    Self.applyCallbacks(
      on: view,
      session: session,
      clickToTogglePlayPause: clickToTogglePlayPause,
      onToggleFullScreen: onToggleFullScreen
    )
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    Self.applyCallbacks(
      on: nsView,
      session: session,
      clickToTogglePlayPause: clickToTogglePlayPause,
      onToggleFullScreen: onToggleFullScreen
    )
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
    clearCallbacks(on: nsView)
  }

  static func clearCallbacks(on view: NSView) {
    guard let interactive = view as? any PlaybackInteractiveView else { return }
    interactive.onSingleClick = nil
    interactive.onDoubleClick = nil
    interactive.onMouseActivity = nil
    interactive.onMouseExited = nil
    interactive.onScrollVolume = nil
    interactive.onScrollSeek = nil
    interactive.onPinchFullScreen = nil
  }

  static func applyCallbacks(
    on view: NSView,
    session: TheaterPlaybackSession?,
    clickToTogglePlayPause: Bool,
    onToggleFullScreen: (() -> Void)?
  ) {
    guard let interactive = view as? any PlaybackInteractiveView else { return }
    interactive.isTrackpadGesturesEnabled = true
    if clickToTogglePlayPause {
      interactive.onSingleClick = { [weak session] in
        session?.togglePlayPause()
      }
    } else {
      interactive.onSingleClick = nil
    }
    interactive.onDoubleClick = {
      onToggleFullScreen?()
    }
    interactive.onMouseActivity = { [weak session] in
      session?.notifyUserActivity()
    }
    interactive.onMouseExited = { [weak session] in
      session?.handlePointerHoverChanged(false)
    }
    interactive.onScrollVolume = { [weak session] delta in
      guard let session else { return }
      session.setVolume(session.volume + delta, showHUD: true)
    }
    interactive.onScrollSeek = { [weak session] delta, isEnded in
      guard let session, isEnded else { return }
      Task { await session.skip(by: delta) }
    }
  }
}
#elseif canImport(UIKit)
import UIKit

struct TheaterVideoSurface: UIViewRepresentable {
  let session: TheaterPlaybackSession
  var isVerticalGestureEnabled: Bool = true
  var onVerticalGestureHUDChange: ((IOSVerticalGestureHUDState?) -> Void)?
  var onSeekGestureHUDChange: ((IOSSeekGestureHUDState?) -> Void)?

  func makeCoordinator() -> IOSPlayerVerticalGestureCoordinator {
    IOSPlayerVerticalGestureCoordinator()
  }

  func makeUIView(context: Context) -> UIView {
    let view = session.engine.makeVideoHostView()
    bindCallbacks(on: view, coordinator: context.coordinator)
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    bindCallbacks(on: uiView, coordinator: context.coordinator)
  }

  static func dismantleUIView(_ uiView: UIView, coordinator: IOSPlayerVerticalGestureCoordinator) {
    coordinator.detach()
    if let interactive = uiView as? any PlaybackInteractiveView {
      interactive.onSingleClick = nil
      interactive.onDoubleClick = nil
    }
  }

  private func bindCallbacks(on view: UIView, coordinator: IOSPlayerVerticalGestureCoordinator) {
    if let interactive = view as? any PlaybackInteractiveView {
      interactive.onSingleClick = { [weak session] in
        session?.toggleChromeVisibility()
      }
      interactive.onDoubleClick = { [weak session] in
        session?.togglePlayPause()
      }
    }
    coordinator.isEnabled = isVerticalGestureEnabled
    coordinator.onHUDUpdate = onVerticalGestureHUDChange
    coordinator.onSeekHUDUpdate = onSeekGestureHUDChange
    coordinator.currentTimeProvider = { [weak session] in
      session?.currentTime ?? 0
    }
    coordinator.currentDurationProvider = { [weak session] in
      session?.duration ?? 0
    }
    coordinator.onSeekCommit = { [weak session] targetTime in
      guard let session else { return }
      Task { await session.seek(to: targetTime, precise: true) }
    }
    coordinator.onVolumeRaised = { [weak session] in
      guard let session, session.isMuted else { return }
      session.toggleMute()
    }
    coordinator.attach(to: view)
  }
}
#endif
