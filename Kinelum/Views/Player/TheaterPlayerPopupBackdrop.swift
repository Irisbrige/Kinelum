import SwiftUI

/// 播放器内所有浮动弹窗与菜单的集中显隐状态
nonisolated struct TheaterPlayerPopupState: Equatable, Sendable {
  var showEpisodeSidebar = false
  var showVideoInfo = false
  var showSubtitleMenu = false
  var showSubtitleSettings = false
  var showDanmakuMenu = false
  var isMacTopMenuExpanded = false

  var hasAnyOpen: Bool {
    showEpisodeSidebar
      || showVideoInfo
      || showSubtitleMenu
      || showSubtitleSettings
      || showDanmakuMenu
      || isMacTopMenuExpanded
  }

  /// 是否屏蔽视频宿主面上的竖向/横向滑动手势（仅 5 个浮动面板开启时屏蔽）
  var blocksVideoSurfaceGestures: Bool {
    showEpisodeSidebar
      || showVideoInfo
      || showSubtitleMenu
      || showSubtitleSettings
      || showDanmakuMenu
  }

  @discardableResult
  mutating func dismissAll() -> Bool {
    guard hasAnyOpen else { return false }
    showEpisodeSidebar = false
    showVideoInfo = false
    showSubtitleMenu = false
    showSubtitleSettings = false
    showDanmakuMenu = false
    isMacTopMenuExpanded = false
    return true
  }
}

/// 播放器弹窗空白区域点击关闭遮罩层（置于视频层之上、控制栏与弹窗之下）
struct TheaterPopupDismissBackdrop: View {
  let isActive: Bool
  let onDismiss: () -> Void
  var onPointerActivity: (() -> Void)? = nil

  var body: some View {
    Group {
      if isActive {
        Color.black.opacity(0.001)
          .contentShape(Rectangle())
          .ignoresSafeArea()
          .onTapGesture {
            onDismiss()
          }
          #if os(macOS)
          .onContinuousHover { phase in
            if case .active = phase {
              onPointerActivity?()
            }
          }
          #endif
      }
    }
    .allowsHitTesting(isActive)
    .transaction { $0.animation = nil }
  }
}
