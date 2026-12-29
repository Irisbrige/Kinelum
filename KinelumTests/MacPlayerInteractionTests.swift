#if os(macOS)
import AppKit
import Foundation
import KineCore
@testable import Kinelum
import SwiftUI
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
    #expect(TheaterSettingsKey.clickToTogglePlayPause == "Kinelum.clickToTogglePlayPause")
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

  @Test func popupStateTracksEachFlagAndDismissesAll() {
    var state = TheaterPlayerPopupState()
    #expect(state.hasAnyOpen == false)
    #expect(state.blocksVideoSurfaceGestures == false)
    #expect(state.dismissAll() == false)

    let cases: [(WritableKeyPath<TheaterPlayerPopupState, Bool>, Bool)] = [
      (\.showDanmakuMenu, true),
      (\.showSubtitleMenu, true),
      (\.showSubtitleSettings, true),
      (\.showVideoInfo, true),
      (\.showEpisodeSidebar, true),
      (\.isMacTopMenuExpanded, false),
    ]

    for (keyPath, blocksGestures) in cases {
      var single = TheaterPlayerPopupState()
      single[keyPath: keyPath] = true
      #expect(single.hasAnyOpen == true)
      #expect(single.blocksVideoSurfaceGestures == blocksGestures)
      #expect(single.dismissAll() == true)
      #expect(single == TheaterPlayerPopupState())
    }

    state.showDanmakuMenu = true
    state.showVideoInfo = true
    state.isMacTopMenuExpanded = true
    #expect(state.hasAnyOpen == true)
    #expect(state.blocksVideoSurfaceGestures == true)
    #expect(state.dismissAll() == true)
    #expect(state == TheaterPlayerPopupState())
  }

  @Test func dismissBackdropInterceptsBlankAreaClicksAboveVideoView() async {
    let videoView = MockInteractiveVideoView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }

    struct VideoViewBox: NSViewRepresentable {
      let view: MockInteractiveVideoView
      func makeNSView(context: Context) -> MockInteractiveVideoView { view }
      func updateNSView(_ nsView: MockInteractiveVideoView, context: Context) {}
    }

    struct Harness: View {
      let videoView: MockInteractiveVideoView
      let isActive: Bool
      var body: some View {
        ZStack {
          VideoViewBox(view: videoView)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

          TheaterPopupDismissBackdrop(isActive: isActive, onDismiss: {})

          VStack {
            Spacer()
            HStack {
              Spacer()
              Text("Popup")
                .frame(width: 220, height: 180)
                .background {
                  RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.6))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .onTapGesture {}
                }
            }
          }
          .padding(16)
        }
        .frame(width: 640, height: 360)
      }
    }

    let hostingView = NSHostingView(rootView: Harness(videoView: videoView, isActive: false))
    window.contentView = hostingView
    window.orderFront(nil)
    hostingView.frame = NSRect(x: 0, y: 0, width: 640, height: 360)
    hostingView.layoutSubtreeIfNeeded()
    await Task.yield()

    let blankPoint = NSPoint(x: 120, y: 180)
    let hitInactive = hostingView.hitTest(blankPoint)
    #expect(hitInactive === videoView)

    hostingView.rootView = Harness(videoView: videoView, isActive: true)
    hostingView.layoutSubtreeIfNeeded()
    await Task.yield()

    let hitActive = hostingView.hitTest(blankPoint)
    #expect(hitActive !== videoView)

    hostingView.rootView = Harness(videoView: videoView, isActive: false)
    hostingView.layoutSubtreeIfNeeded()
    await Task.yield()

    let hitRestored = hostingView.hitTest(blankPoint)
    #expect(hitRestored === videoView)
  }
}
#endif
