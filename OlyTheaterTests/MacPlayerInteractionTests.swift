#if os(macOS)
import AppKit
import Foundation
import OlyPlaybackCore
@testable import OlyTheater
import Testing

@MainActor
private final class MockInteractiveVideoView: NSView, PlaybackInteractiveView {
  var isTrackpadGesturesEnabled: Bool = false
  var onSingleClick: (() -> Void)?
  var onDoubleClick: (() -> Void)?
  var onMouseActivity: (() -> Void)?
  var onMouseExited: (() -> Void)?
  var onScrollVolume: ((Float) -> Void)?
  var onScrollSeek: ((TimeInterval, Bool) -> Void)?
  var onPinchFullScreen: ((Bool) -> Void)?
}

@Suite(.serialized)
@MainActor
struct MacPlayerInteractionTests {
  @Test func clickToTogglePlayPauseDefaultsToDisabled() {
    #expect(TheaterSettingsDefaults.clickToTogglePlayPause == false)
    #expect(TheaterSettingsKey.clickToTogglePlayPause == "OlyTheater.clickToTogglePlayPause")
  }

  @Test func applyCallbacksRespectsClickToTogglePlayPauseSetting() {
    let view = MockInteractiveVideoView()
    var fullScreenToggleCount = 0

    // 默认关闭：不绑定单击回调，但保留双击全屏与手势
    TheaterVideoSurface.applyCallbacks(
      on: view,
      session: nil,
      clickToTogglePlayPause: false,
      onToggleFullScreen: { fullScreenToggleCount += 1 }
    )
    #expect(view.isTrackpadGesturesEnabled == true)
    #expect(view.onSingleClick == nil)
    #expect(view.onDoubleClick != nil)
    view.onDoubleClick?()
    #expect(fullScreenToggleCount == 1)

    // 开启后：绑定单击回调；再次关闭：清除单击回调
    TheaterVideoSurface.applyCallbacks(
      on: view,
      session: nil,
      clickToTogglePlayPause: true,
      onToggleFullScreen: { fullScreenToggleCount += 1 }
    )
    #expect(view.onSingleClick != nil)

    TheaterVideoSurface.applyCallbacks(
      on: view,
      session: nil,
      clickToTogglePlayPause: false,
      onToggleFullScreen: { fullScreenToggleCount += 1 }
    )
    #expect(view.onSingleClick == nil)
  }
}
#endif
