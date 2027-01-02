#if os(macOS)
import AppKit
#endif
import KineModel
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
/// 弱引用持有播放窗口，避免 SwiftUI @State 与 NSWindow 形成强引用环
@MainActor
private final class WeakNSWindowBox {
  weak var window: NSWindow?
}
#endif

/// 沉浸式影院播放界面（macOS 独立无边框影院窗 / iOS 全屏播放）
struct TheaterPlayerView: View {
  @Environment(\.dismiss) private var dismiss
  #if os(macOS)
  @Environment(\.dismissWindow) private var dismissWindow
  #endif
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @State private var verticalGestureHUD: IOSVerticalGestureHUDState?
  @State private var seekGestureHUD: IOSSeekGestureHUDState?
  #endif
  private let container: AppContainer
  @Bindable private var session: TheaterPlaybackSession
  @State private var isScrubbing = false
  @State private var scrubTime: TimeInterval = 0
  @State private var popupState = TheaterPlayerPopupState()
  @State private var isDanmakuTextInputFocused = false
  @State private var showSubtitleImporter = false
  @State private var hasRequestedDismiss = false
  @State private var subtitleStore = SubtitleAppearanceStore.shared
  @State private var danmakuStore = DanmakuAppearanceStore.shared
  #if os(macOS)
  @State private var isMacFullScreen = false
  @State private var isDraggingVolume = false
  @State private var windowBox = WeakNSWindowBox()
  @AppStorage(TheaterSettingsKey.clickToTogglePlayPause) private var clickToTogglePlayPause = TheaterSettingsDefaults.clickToTogglePlayPause
  #endif
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  init(launchRequest: PlaybackLaunchRequest, container: AppContainer) {
    self.container = container
    self.session = container.playbackSession(for: launchRequest)
  }

  private var subtitleAllowedTypes: [UTType] {
    var types: [UTType] = [.plainText]
    for ext in ["srt", "vtt", "ass", "ssa"] {
      if let ut = UTType(filenameExtension: ext) {
        types.append(ut)
      }
    }
    return types
  }

  private var shouldShowChrome: Bool {
    #if os(macOS)
    session.isChromeVisible || session.state != .playing || isScrubbing || isDraggingVolume || popupState.isMacTopMenuExpanded
    #else
    session.isChromeVisible || session.state != .playing || isScrubbing
    #endif
  }

  private var isNarrowPortrait: Bool {
    #if os(iOS)
    horizontalSizeClass == .compact && verticalSizeClass != .compact
    #else
    false
    #endif
  }

  private var isLandscapePhone: Bool {
    #if os(iOS)
    verticalSizeClass == .compact
    #else
    false
    #endif
  }

  private var isShowingCenterOverlay: Bool {
    session.state == .loading || session.isSwitchingSource || session.errorMessage != nil
  }

  private var chromeHorizontalPadding: CGFloat {
    #if os(macOS)
    12
    #else
    isNarrowPortrait ? 14 : 16
    #endif
  }

  private var chromeTopPadding: CGFloat {
    #if os(macOS)
    6
    #else
    isLandscapePhone ? 8 : 10
    #endif
  }

  private var chromeBottomPadding: CGFloat {
    #if os(macOS)
    8
    #else
    isLandscapePhone ? 6 : 8
    #endif
  }

  private var episodeSidebarWidth: CGFloat {
    #if os(iOS)
    300
    #else
    340
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      Color.black.ignoresSafeArea()

      #if os(iOS)
      TheaterVideoSurface(
        session: session,
        isVerticalGestureEnabled: !popupState.blocksVideoSurfaceGestures,
        onVerticalGestureHUDChange: { hud in
          withAnimation(.easeOut(duration: 0.14)) {
            verticalGestureHUD = hud
          }
        },
        onSeekGestureHUDChange: { hud in
          withAnimation(.easeOut(duration: 0.12)) {
            seekGestureHUD = hud
          }
        }
      )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
      #else
      let box = windowBox
      TheaterVideoSurface(
        session: session,
        clickToTogglePlayPause: clickToTogglePlayPause,
        onToggleFullScreen: { [weak box] in
          (box?.window ?? NSApp.keyWindow)?.toggleFullScreen(nil)
        }
      )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
      #endif

      #if os(macOS)
      let weakSession = session
      let observerWindowBox = windowBox
      MacPlayerWindowObserver(
        isFullScreen: $isMacFullScreen,
        onApplicationWillTerminate: { [weak weakSession] in
          weakSession?.close()
        },
        onWindowAttached: { [weak observerWindowBox] window in
          observerWindowBox?.window = window
        },
        onBecomeKeyWindow: { [weak weakSession] in
          weakSession?.onBecomeKeyWindow?()
        }
      )
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
      #endif

      TheaterDanmakuOverlayView(
        engine: session.danmaku.renderEngine,
        isEnabled: session.danmaku.isEnabled,
        isPlaying: session.state == .playing,
        hasComments: session.danmaku.hasComments,
        playbackRate: session.playbackRate,
        timelineVersion: session.danmaku.timelineVersion,
        opacity: danmakuStore.configuration.opacity,
        shouldShowChrome: shouldShowChrome,
        isLandscapePhone: isLandscapePhone
      )

      if !session.activeSubtitleCues.isEmpty || !session.activeSecondarySubtitleCues.isEmpty {
        TheaterPlayerOverlays.subtitleOverlay(
          cues: session.activeSubtitleCues,
          secondaryCues: session.activeSecondarySubtitleCues,
          style: subtitleStore.configuration,
          shouldShowChrome: shouldShowChrome,
          isLandscapePhone: isLandscapePhone
        )
      }

      if session.state == .loading || session.isSwitchingSource {
        TheaterPlayerOverlays.loadingOverlay(isSwitchingSource: session.isSwitchingSource)
      }

      TheaterPopupDismissBackdrop(
        isActive: popupState.hasAnyOpen,
        onDismiss: dismissOpenPopups,
        onPointerActivity: {
          session.notifyUserActivity()
        }
      )

      if let errorMessage = session.errorMessage {
        TheaterPlayerOverlays.errorOverlay(message: errorMessage, session: session)
      }

      if session.activeSkipIntroTarget != nil, session.upNextEpisode == nil, !popupState.showEpisodeSidebar {
        TheaterPlayerOverlays.skipIntroOverlay(
          chromeHorizontalPadding: chromeHorizontalPadding,
          shouldShowChrome: shouldShowChrome,
          isLandscapePhone: isLandscapePhone,
          onSkip: { Task { await session.skipIntro() } }
        )
        .transition(.move(edge: .trailing).combined(with: .opacity))
      }

      if let upNext = session.upNextEpisode, !popupState.showEpisodeSidebar {
        TheaterPlayerOverlays.upNextOverlay(
          episode: upNext,
          countdownSeconds: session.upNextCountdownSeconds,
          chromeHorizontalPadding: chromeHorizontalPadding,
          shouldShowChrome: shouldShowChrome,
          isLandscapePhone: isLandscapePhone,
          onPlayNow: { Task { await session.switchEpisode(to: upNext) } },
          onCancel: { session.cancelUpNext() }
        )
        .transition(.move(edge: .trailing).combined(with: .opacity))
      }

      chromeOverlay
        .opacity(shouldShowChrome ? 1 : 0)
        .allowsHitTesting(shouldShowChrome)
        .animation(.easeOut(duration: 0.18), value: shouldShowChrome)

      if popupState.showEpisodeSidebar {
        TheaterEpisodeSidebar(
          session: session,
          width: episodeSidebarWidth,
          onClose: {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
              popupState.showEpisodeSidebar = false
            }
          }
        )
        .transition(.move(edge: .trailing).combined(with: .opacity))
      }

      if popupState.showVideoInfo {
        TheaterVideoInfoHUD(
          session: session,
          isNarrowPortrait: isNarrowPortrait,
          isLandscapePhone: isLandscapePhone,
          chromeHorizontalPadding: chromeHorizontalPadding,
          chromeTopPadding: chromeTopPadding,
          chromeBottomPadding: chromeBottomPadding,
          onClose: {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
              popupState.showVideoInfo = false
            }
          }
        )
        .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
      }

      if popupState.showDanmakuMenu {
        TheaterDanmakuMenuPanel(
          session: session,
          store: danmakuStore,
          isTextInputFocused: $isDanmakuTextInputFocused,
          isNarrowPortrait: isNarrowPortrait,
          isLandscapePhone: isLandscapePhone,
          chromeHorizontalPadding: chromeHorizontalPadding,
          chromeTopPadding: chromeTopPadding,
          chromeBottomPadding: chromeBottomPadding,
          onClose: {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
              popupState.showDanmakuMenu = false
            }
          }
        )
        .transition(.scale(scale: 0.96, anchor: .bottomTrailing).combined(with: .opacity))
      }

      if popupState.showSubtitleMenu {
        TheaterSubtitleMenuPanel(
          session: session,
          isNarrowPortrait: isNarrowPortrait,
          isLandscapePhone: isLandscapePhone,
          chromeHorizontalPadding: chromeHorizontalPadding,
          chromeTopPadding: chromeTopPadding,
          chromeBottomPadding: chromeBottomPadding,
          onImportSubtitle: {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
              popupState.showSubtitleMenu = false
            }
            showSubtitleImporter = true
          },
          onOpenAppearance: {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
              popupState.showSubtitleMenu = false
              popupState.showEpisodeSidebar = false
              popupState.showVideoInfo = false
              popupState.showSubtitleSettings = true
            }
          },
          onClose: {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
              popupState.showSubtitleMenu = false
            }
          }
        )
        .transition(.scale(scale: 0.96, anchor: .bottomTrailing).combined(with: .opacity))
      }

      if popupState.showSubtitleSettings {
        TheaterSubtitleSettingsPanel(
          store: subtitleStore,
          session: session,
          isNarrowPortrait: isNarrowPortrait,
          isLandscapePhone: isLandscapePhone,
          chromeHorizontalPadding: chromeHorizontalPadding,
          chromeTopPadding: chromeTopPadding,
          chromeBottomPadding: chromeBottomPadding,
          onClose: {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
              popupState.showSubtitleSettings = false
            }
          }
        )
        .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
      }

      if let osd = session.osdMessage {
        TheaterPlayerOverlays.osdOverlay(
          message: osd,
          isLandscapePhone: isLandscapePhone,
          isNarrowPortrait: isNarrowPortrait
        )
        .transition(.scale(scale: 0.94).combined(with: .opacity))
      }

      #if os(iOS)
      if let hud = verticalGestureHUD {
        TheaterPlayerOverlays.iosVerticalGestureHUDOverlay(
          hud,
          isLandscapePhone: isLandscapePhone,
          isNarrowPortrait: isNarrowPortrait
        )
        .transition(.scale(scale: 0.94).combined(with: .opacity))
      } else if let seekHUD = seekGestureHUD {
        TheaterPlayerOverlays.iosSeekGestureHUDOverlay(
          seekHUD,
          isLandscapePhone: isLandscapePhone,
          isNarrowPortrait: isNarrowPortrait
        )
        .transition(.scale(scale: 0.94).combined(with: .opacity))
      }
      #endif

      #if os(macOS)
      MacPlayerHoverMenu(
        session: session,
        isExpanded: $popupState.isMacTopMenuExpanded,
        showEpisodeSidebar: $popupState.showEpisodeSidebar,
        showVideoInfo: $popupState.showVideoInfo,
        showSubtitleSettings: $popupState.showSubtitleSettings,
        chromeTopPadding: chromeTopPadding,
        chromeHorizontalPadding: chromeHorizontalPadding,
        episodeSidebarWidth: episodeSidebarWidth
      )
      .opacity(shouldShowChrome ? 1 : 0)
      .allowsHitTesting(shouldShowChrome)
      .animation(.easeOut(duration: 0.18), value: shouldShowChrome)
      #endif
    }
    .animation(.spring(response: 0.28, dampingFraction: 0.86), value: popupState.showEpisodeSidebar)
    .animation(.spring(response: 0.26, dampingFraction: 0.86), value: popupState.showVideoInfo)
    .animation(.spring(response: 0.26, dampingFraction: 0.86), value: popupState.showSubtitleMenu)
    .animation(.spring(response: 0.26, dampingFraction: 0.86), value: popupState.showSubtitleSettings)
    .animation(.spring(response: 0.26, dampingFraction: 0.86), value: popupState.showDanmakuMenu)
    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.activeSkipIntroTarget != nil)
    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.upNextEpisode?.id)
    .animation(.easeOut(duration: 0.16), value: session.osdMessage?.id)
    .onHover { hovering in
      session.handlePointerHoverChanged(hovering)
    }
    .onChange(of: popupState.showEpisodeSidebar) { _, isOpen in
      session.setEpisodeSidebarOpen(isOpen)
      if isOpen {
        popupState.showSubtitleMenu = false
        popupState.showDanmakuMenu = false
      }
    }
    .onChange(of: popupState.showVideoInfo) { _, isOpen in
      if isOpen {
        popupState.showSubtitleMenu = false
        popupState.showDanmakuMenu = false
      }
    }
    .onChange(of: popupState.showSubtitleSettings) { _, isOpen in
      session.setSubtitleSettingsOpen(isOpen)
      if isOpen {
        popupState.showSubtitleMenu = false
        popupState.showDanmakuMenu = false
      }
    }
    .onChange(of: popupState.showSubtitleMenu) { _, isOpen in
      session.setSubtitleMenuOpen(isOpen)
      if isOpen { popupState.showDanmakuMenu = false }
    }
    .onChange(of: popupState.showDanmakuMenu) { _, isOpen in
      session.setDanmakuMenuOpen(isOpen)
      if isOpen {
        popupState.showSubtitleMenu = false
        popupState.showSubtitleSettings = false
        popupState.showVideoInfo = false
        popupState.showEpisodeSidebar = false
      } else {
        isDanmakuTextInputFocused = false
      }
    }
    .onChange(of: danmakuStore.configuration) { _, newConfig in
      session.danmaku.applyAppearanceConfiguration(newConfig)
    }
    .onChange(of: danmakuStore.isEnabled) { _, newValue in
      if session.danmaku.isEnabled != newValue {
        session.danmaku.setEnabled(newValue)
      }
    }
    .onChange(of: subtitleStore.configuration) { _, newConfig in
      session.applySubtitleStyle(newConfig.engineStyle)
    }
    .onChange(of: session.shouldDismissAfterPlaybackEnd, initial: true) { _, shouldDismiss in
      if shouldDismiss {
        dismissPlayer()
      }
    }
    .fileImporter(
      isPresented: $showSubtitleImporter,
      allowedContentTypes: subtitleAllowedTypes,
      allowsMultipleSelection: false
    ) { result in
      if case let .success(urls) = result, let first = urls.first {
        Task { await session.importLocalSubtitle(from: first) }
      }
    }
    .focusable()
    .focusEffectDisabled()
    .onKeyPress { press in
      handleKeyPress(press)
    }
    .task {
      await session.start()
    }
    #if os(macOS)
    .onChange(of: isMacFullScreen, initial: true) { _, fullScreen in
      session.isWindowFullScreen = fullScreen
    }
    .onChange(of: session.toggleVideoInfoTrigger) { _, _ in
      session.refreshDecodingInfo()
      withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
        popupState.showEpisodeSidebar = false
        popupState.showSubtitleMenu = false
        popupState.showSubtitleSettings = false
        popupState.showVideoInfo.toggle()
      }
    }
    .onChange(of: session.toggleEpisodeSidebarTrigger) { _, _ in
      guard !session.seasonEpisodes.isEmpty || !session.availableSeasons.isEmpty else { return }
      withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
        popupState.showVideoInfo = false
        popupState.showSubtitleMenu = false
        popupState.showSubtitleSettings = false
        popupState.showEpisodeSidebar.toggle()
      }
    }
    .onChange(of: session.toggleSubtitleSettingsTrigger) { _, _ in
      withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
        popupState.showVideoInfo = false
        popupState.showEpisodeSidebar = false
        popupState.showSubtitleMenu = false
        popupState.showSubtitleSettings.toggle()
      }
    }
    .onChange(of: session.presentSubtitleImporterTrigger) { _, _ in
      showSubtitleImporter = true
    }
    .onAppear {
      let targetContainer = container
      let requestID = session.launchRequest.id
      let box = windowBox
      session.onBecomeKeyWindow = { [weak targetContainer] in
        targetContainer?.setActivePlaybackRequest(id: requestID)
      }
      session.onRequestToggleFullScreen = { [weak box] in
        (box?.window ?? NSApp.keyWindow)?.toggleFullScreen(nil)
      }
    }
    .onDisappear {
      windowBox.window = nil
      container.releasePlaybackSession(for: session.launchRequest.id)
    }
    .frame(minWidth: 880, minHeight: 500)
    #elseif os(iOS)
    .sheet(item: $session.pendingScreenshotShareItem) { item in
      ActivityShareSheet(item: item) {
        session.pendingScreenshotShareItem = nil
      }
    }
    .statusBarHidden(!shouldShowChrome)
    .persistentSystemOverlays(shouldShowChrome ? .automatic : .hidden)
    .onAppear {
      TheaterOrientationManager.shared.beginPlayback()
    }
    .onDisappear {
      container.releasePlaybackSession(for: session.launchRequest.id)
      TheaterOrientationManager.shared.endPlayback()
    }
    #endif
  }

  private var chromeOverlay: some View {
    #if os(macOS)
    TheaterPlayerChromeView(
      session: session,
      isScrubbing: $isScrubbing,
      scrubTime: $scrubTime,
      showEpisodeSidebar: $popupState.showEpisodeSidebar,
      showVideoInfo: $popupState.showVideoInfo,
      showSubtitleMenu: $popupState.showSubtitleMenu,
      showSubtitleSettings: $popupState.showSubtitleSettings,
      showDanmakuMenu: $popupState.showDanmakuMenu,
      isNarrowPortrait: isNarrowPortrait,
      isLandscapePhone: isLandscapePhone,
      isShowingCenterOverlay: isShowingCenterOverlay,
      chromeHorizontalPadding: chromeHorizontalPadding,
      chromeTopPadding: chromeTopPadding,
      chromeBottomPadding: chromeBottomPadding,
      episodeSidebarWidth: episodeSidebarWidth,
      skipIntervalSeconds: skipIntervalSeconds,
      onImportSubtitle: { showSubtitleImporter = true },
      onDismiss: {
        dismissPlayer()
      },
      isMacFullScreen: isMacFullScreen,
      isDraggingVolume: $isDraggingVolume
    )
    #else
    TheaterPlayerChromeView(
      session: session,
      isScrubbing: $isScrubbing,
      scrubTime: $scrubTime,
      showEpisodeSidebar: $popupState.showEpisodeSidebar,
      showVideoInfo: $popupState.showVideoInfo,
      showSubtitleMenu: $popupState.showSubtitleMenu,
      showSubtitleSettings: $popupState.showSubtitleSettings,
      showDanmakuMenu: $popupState.showDanmakuMenu,
      isNarrowPortrait: isNarrowPortrait,
      isLandscapePhone: isLandscapePhone,
      isShowingCenterOverlay: isShowingCenterOverlay,
      chromeHorizontalPadding: chromeHorizontalPadding,
      chromeTopPadding: chromeTopPadding,
      chromeBottomPadding: chromeBottomPadding,
      episodeSidebarWidth: episodeSidebarWidth,
      skipIntervalSeconds: skipIntervalSeconds,
      onImportSubtitle: { showSubtitleImporter = true },
      onDismiss: {
        dismissPlayer()
      },
      externalScrubTime: seekGestureHUD?.targetTime
    )
    #endif
  }

  private func dismissPlayer() {
    guard !hasRequestedDismiss else { return }
    hasRequestedDismiss = true
    isDanmakuTextInputFocused = false
    showSubtitleImporter = false
    #if os(iOS)
    session.pendingScreenshotShareItem = nil
    #endif
    container.releasePlaybackSession(for: session.launchRequest.id)
    #if os(macOS)
    windowBox.window = nil
    dismissWindow(id: TheaterWindowID.player, value: session.launchRequest.id)
    #endif
    dismiss()
  }

  #if os(macOS)
  private func toggleMacFullScreen() {
    (windowBox.window ?? NSApp.keyWindow)?.toggleFullScreen(nil)
  }
  #endif

  private func dismissOpenPopups() {
    let hadMacTopMenu = popupState.isMacTopMenuExpanded
    isDanmakuTextInputFocused = false
    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
      _ = popupState.dismissAll()
    }
    if hadMacTopMenu {
      session.setControlsHovering(false)
    }
  }

  private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
    let hasCommand = press.modifiers.contains(.command)
    let hasShift = press.modifiers.contains(.shift)

    // 弹幕搜索框/屏蔽词输入框聚焦时，仅保留 Escape 关闭面板，避免触发播放器热键
    if isDanmakuTextInputFocused {
      if press.key == .escape {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
          popupState.showDanmakuMenu = false
        }
        return .handled
      }
      return .ignored
    }

    switch press.key {
    case .space:
      guard !hasCommand else { return .ignored }
      session.togglePlayPause()
      return .handled
    case .return:
      if session.activeSkipIntroTarget != nil {
        Task { await session.skipIntro() }
        return .handled
      }
      return .ignored
    case .leftArrow:
      guard !hasCommand else { return .ignored }
      let step = hasShift ? max(skipIntervalSeconds * 3, 30) : skipIntervalSeconds
      Task { await session.skip(by: -step) }
      return .handled
    case .rightArrow:
      guard !hasCommand else { return .ignored }
      let step = hasShift ? max(skipIntervalSeconds * 3, 30) : skipIntervalSeconds
      Task { await session.skip(by: step) }
      return .handled
    case .upArrow:
      #if os(macOS)
      guard !hasCommand else { return .ignored }
      session.adjustVolume(by: 0.05)
      return .handled
      #else
      return .ignored
      #endif
    case .downArrow:
      #if os(macOS)
      guard !hasCommand else { return .ignored }
      session.adjustVolume(by: -0.05)
      return .handled
      #else
      return .ignored
      #endif
    case .escape:
      #if os(macOS)
      if popupState.isMacTopMenuExpanded {
        withAnimation(.spring(response: 0.22, dampingFraction: 0.92)) {
          popupState.isMacTopMenuExpanded = false
        }
        session.setControlsHovering(false)
        return .handled
      }
      #endif
      if popupState.showDanmakuMenu {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
          popupState.showDanmakuMenu = false
        }
        return .handled
      }
      if popupState.showSubtitleMenu {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
          popupState.showSubtitleMenu = false
        }
        return .handled
      }
      if popupState.showSubtitleSettings {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
          popupState.showSubtitleSettings = false
        }
        return .handled
      }
      if popupState.showVideoInfo {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
          popupState.showVideoInfo = false
        }
        return .handled
      }
      if popupState.showEpisodeSidebar {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
          popupState.showEpisodeSidebar = false
        }
        return .handled
      }
      #if os(macOS)
      if isMacFullScreen {
        toggleMacFullScreen()
        return .handled
      }
      #endif
      dismissPlayer()
      return .handled
    default:
      guard !hasCommand else { return .ignored }
      switch press.characters.lowercased() {
      case "m":
        session.toggleMute()
        return .handled
      case ",":
        session.stepFrame(forward: false)
        return .handled
      case ".":
        session.stepFrame(forward: true)
        return .handled
      case "[":
        session.adjustRate(by: -0.25)
        return .handled
      case "]":
        session.adjustRate(by: 0.25)
        return .handled
      case "\\":
        session.resetRate()
        return .handled
      case "c":
        session.toggleSubtitles()
        return .handled
      case "d":
        session.toggleDanmaku()
        return .handled
      case "z":
        if session.isExternalSubtitleSelected {
          session.adjustSubtitleOffset(by: -0.1)
          return .handled
        }
        return .ignored
      case "x":
        if session.isExternalSubtitleSelected {
          session.adjustSubtitleOffset(by: 0.1)
          return .handled
        }
        return .ignored
      default:
        return .ignored
      }
    }
  }
}
