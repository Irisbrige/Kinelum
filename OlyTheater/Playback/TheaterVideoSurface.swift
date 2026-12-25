import OlyPlaybackCore
import SwiftUI

#if canImport(AppKit)
import AppKit

struct TheaterVideoSurface: NSViewRepresentable {
  let session: TheaterPlaybackSession

  func makeNSView(context: Context) -> NSView {
    let view = session.engine.makeVideoHostView()
    bindCallbacks(on: view)
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    bindCallbacks(on: nsView)
  }

  private func bindCallbacks(on view: NSView) {
    guard let interactive = view as? any PlaybackInteractiveView else { return }
    interactive.isTrackpadGesturesEnabled = true
    interactive.onSingleClick = { [weak session] in
      session?.togglePlayPause()
    }
    interactive.onMouseActivity = { [weak session] in
      session?.notifyUserActivity()
    }
    interactive.onMouseExited = { [weak session] in
      session?.handlePointerHoverChanged(false)
    }
    interactive.onScrollVolume = { [weak session] delta in
      guard let session else { return }
      session.setVolume(session.volume + delta)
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

  func makeUIView(context: Context) -> UIView {
    let view = session.engine.makeVideoHostView()
    bindCallbacks(on: view)
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    bindCallbacks(on: uiView)
  }

  private func bindCallbacks(on view: UIView) {
    guard let interactive = view as? any PlaybackInteractiveView else { return }
    interactive.onSingleClick = { [weak session] in
      session?.toggleChromeVisibility()
    }
    interactive.onDoubleClick = { [weak session] in
      session?.togglePlayPause()
    }
  }
}
#endif
