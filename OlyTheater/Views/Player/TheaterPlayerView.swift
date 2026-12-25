#if os(macOS)
import AppKit
#endif
import OlyPlaybackModel
import SwiftUI

/// 沉浸式影院播放界面（macOS 独立无边框影院窗 / iOS 全屏播放）
struct TheaterPlayerView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.theaterAccent) private var theaterAccent
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @State private var verticalGestureHUD: IOSVerticalGestureHUDState?
  #endif
  @State private var session: TheaterPlaybackSession
  @State private var isScrubbing = false
  @State private var scrubTime: TimeInterval = 0
  @State private var isTimelineHovering = false
  @State private var timelineHoverFraction: Double?
  @State private var showEpisodeSidebar = false
  @State private var showVideoInfo = false
  #if os(macOS)
  @State private var isMacFullScreen = false
  @State private var isHoveringVolumeControl = false
  @State private var isDraggingVolume = false
  @State private var isMacTopMenuExpanded = false
  @State private var isMacSourceListExpanded = false
  @State private var isHoveringMacTopMenuTrigger = false
  @State private var isHoveringMacTopMenuPanel = false
  @State private var macTopMenuCloseTask: Task<Void, Never>?
  #endif
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  init(launchRequest: PlaybackLaunchRequest, container: AppContainer) {
    _session = State(initialValue: TheaterPlaybackSession(launchRequest: launchRequest, container: container))
  }

  private var shouldShowChrome: Bool {
    #if os(macOS)
    session.isChromeVisible || session.state != .playing || isScrubbing || isDraggingVolume || isMacTopMenuExpanded
    #else
    session.isChromeVisible || session.state != .playing || isScrubbing
    #endif
  }

  #if os(macOS)
  private var volumeIconName: String {
    if session.isMuted || session.volume <= 0.001 { return "speaker.slash.fill" }
    if session.volume < 0.34 { return "speaker.wave.1.fill" }
    if session.volume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }
  #endif

  private var displayedTime: TimeInterval {
    isScrubbing ? scrubTime : session.currentTime
  }

  private var progressFraction: Double {
    guard session.duration > 0 else { return 0 }
    return min(max(displayedTime / session.duration, 0), 1)
  }

  private var bufferedFraction: Double {
    guard session.duration > 0 else { return 0 }
    return min(max(session.bufferedTime / session.duration, 0), 1)
  }

  /// iPhone 竖屏窄宽布局（横屏 iPhone 与 iPad / macOS 均视为宽屏）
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

  private var skipBackwardIconName: String {
    let sec = Int(skipIntervalSeconds.rounded())
    let supported: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
    return supported.contains(sec) ? "gobackward.\(sec)" : "gobackward"
  }

  private var skipForwardIconName: String {
    let sec = Int(skipIntervalSeconds.rounded())
    let supported: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
    return supported.contains(sec) ? "goforward.\(sec)" : "goforward"
  }

  private var hasSubtitleOptions: Bool {
    !session.embeddedSubtitleTracks.isEmpty || !session.externalSubtitles.isEmpty
  }

  private var isShowingCenterOverlay: Bool {
    session.state == .loading || session.isSwitchingSource || session.errorMessage != nil
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      Color.black.ignoresSafeArea()

      #if os(iOS)
      TheaterVideoSurface(
        session: session,
        isVerticalGestureEnabled: !showEpisodeSidebar && !showVideoInfo,
        onVerticalGestureHUDChange: { hud in
          withAnimation(.easeOut(duration: 0.14)) {
            verticalGestureHUD = hud
          }
        }
      )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
      #else
      TheaterVideoSurface(session: session)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
      #endif

      #if os(macOS)
      MacPlayerWindowObserver(
        isFullScreen: $isMacFullScreen,
        onApplicationWillTerminate: {
          session.close()
        }
      )
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
      #endif

      if !session.activeSubtitleCues.isEmpty {
        subtitleOverlay
      }

      if session.state == .loading || session.isSwitchingSource {
        VStack(spacing: 10) {
          ProgressView()
            .tint(.white)
            .controlSize(.regular)
          Text(session.isSwitchingSource ? L10n.t("Switching source...") : L10n.t("Preparing Direct Play..."))
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8))
      }

      if let errorMessage = session.errorMessage {
        errorOverlay(message: errorMessage)
      }

      // 跳过片头悬浮胶囊
      if session.activeSkipIntroTarget != nil, session.upNextEpisode == nil, !showEpisodeSidebar {
        skipIntroOverlay
          .transition(.move(edge: .trailing).combined(with: .opacity))
      }

      // 片尾自动连播下一集卡片
      if let upNext = session.upNextEpisode, !showEpisodeSidebar {
        upNextOverlay(episode: upNext)
          .transition(.move(edge: .trailing).combined(with: .opacity))
      }

      chromeOverlay
        .opacity(shouldShowChrome ? 1 : 0)
        .allowsHitTesting(shouldShowChrome)
        .animation(.easeOut(duration: 0.18), value: shouldShowChrome)

      // 右侧选集侧边栏（非模态）
      if showEpisodeSidebar {
        episodeSidebarOverlay
          .transition(.move(edge: .trailing).combined(with: .opacity))
      }

      // 视频信息浮层 HUD（独立于控制栏显隐，便于播放时实时查看解码与流媒体参数）
      if showVideoInfo {
        videoInfoOverlay
          .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
      }

      #if os(iOS)
      // 左侧亮度 / 右侧系统音量手势浮层指示器（适配横竖屏）
      if let hud = verticalGestureHUD {
        iosVerticalGestureHUDOverlay(hud)
          .transition(.scale(scale: 0.94).combined(with: .opacity))
      }
      #endif

      #if os(macOS)
      // macOS 右上角自定义悬停展开菜单（置于最顶层，悬停自动展开、移出平滑收起）
      macTopRightHoverMenuOverlay
        .opacity(shouldShowChrome ? 1 : 0)
        .allowsHitTesting(shouldShowChrome)
        .animation(.easeOut(duration: 0.18), value: shouldShowChrome)
      #endif
    }
    .animation(.spring(response: 0.28, dampingFraction: 0.86), value: showEpisodeSidebar)
    .animation(.spring(response: 0.26, dampingFraction: 0.86), value: showVideoInfo)
    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.activeSkipIntroTarget != nil)
    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.upNextEpisode?.id)
    .onHover { hovering in
      session.handlePointerHoverChanged(hovering)
    }
    .onChange(of: showEpisodeSidebar) { _, isOpen in
      session.setEpisodeSidebarOpen(isOpen)
    }
    .focusable()
    .focusEffectDisabled()
    .onKeyPress { press in
      handleKeyPress(press)
    }
    .task {
      await session.start()
    }
    #if os(iOS)
    .statusBarHidden(!shouldShowChrome)
    .persistentSystemOverlays(shouldShowChrome ? .automatic : .hidden)
    .onAppear {
      TheaterOrientationManager.shared.beginPlayback()
    }
    .onDisappear {
      session.close()
      TheaterOrientationManager.shared.endPlayback()
    }
    #else
    .onDisappear {
      macTopMenuCloseTask?.cancel()
      macTopMenuCloseTask = nil
      session.close()
    }
    .frame(minWidth: 880, minHeight: 500)
    #endif
  }

  // MARK: - Chrome Overlay

  private var chromeOverlay: some View {
    ZStack {
      // 轻量化顶部/底部渐变遮罩，避免遮暗视频与中下部字幕区域
      VStack {
        LinearGradient(
          colors: [.black.opacity(0.62), .clear],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 86)
        Spacer()
        LinearGradient(
          colors: [.clear, .black.opacity(0.66)],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 88)
      }
      .ignoresSafeArea()
      .allowsHitTesting(false)

      #if os(iOS)
      if !isShowingCenterOverlay, !(showEpisodeSidebar && isNarrowPortrait) {
        centerTransportControls
          .padding(.trailing, showEpisodeSidebar ? episodeSidebarWidth : 0)
      }
      #endif

      chromeContentStack
    }
  }

  @ViewBuilder
  private var chromeContentStack: some View {
    let stack = VStack(spacing: 0) {
      topBar
      Spacer(minLength: 0)
      bottomActionCorners
        .padding(.bottom, isLandscapePhone ? 6 : 8)
      bottomProgressBar
    }
    .padding(.horizontal, chromeHorizontalPadding)
    .padding(.top, chromeTopPadding)
    .padding(.bottom, chromeBottomPadding)
    .padding(.trailing, showEpisodeSidebar ? episodeSidebarWidth + 10 : 0)

    #if os(macOS)
    // macOS 顶栏直接贴合 hiddenTitleBar 区域，紧靠窗口顶部与边缘
    stack.ignoresSafeArea(edges: .top)
    #else
    stack
    #endif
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

  private var topBar: some View {
    HStack(alignment: .center, spacing: 8) {
      #if os(macOS)
      // 为原生窗口三色交通灯预留空间（全屏时自动贴齐左缘）
      if !isMacFullScreen {
        Spacer()
          .frame(width: 68)
      }
      #else
      Button {
        session.close()
        dismiss()
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(.white)
          .frame(width: 34, height: 34)
          .background(.ultraThinMaterial, in: Circle())
          .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
      }
      .buttonStyle(.plain)
      #endif

      VStack(alignment: .leading, spacing: 2) {
        Text(session.displayTitle)
          .font(.system(size: isNarrowPortrait ? 13.5 : 14.5, weight: .bold, design: .rounded))
          .foregroundStyle(.white)
          .shadow(color: .black.opacity(0.65), radius: 4, y: 1)
          .lineLimit(1)

        if let speed = session.networkDownloadBytesPerSecond {
          HStack(spacing: 3.5) {
            Image(systemName: "arrow.down")
              .font(.system(size: 9, weight: .bold))
            Text(MediaMetadata.formatTransferSpeed(speed))
              .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
          }
          .foregroundStyle(.white.opacity(0.78))
          .shadow(color: .black.opacity(0.8), radius: 3, y: 1)
        }
      }
      .layoutPriority(1)

      Spacer(minLength: 8)

      #if os(macOS)
      // 为最顶层自定义悬停菜单触发器预留同等占位，避免标题与右上角按钮重叠
      Color.clear
        .frame(width: 34, height: 34)
      #else
      topRightMenu
      #endif
    }
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }
  }

  #if os(macOS)
  /// macOS 右上角自定义玻璃态悬停菜单（非系统默认 NSMenu，光标移入自动展开，移出平滑收起）
  private var macTopRightHoverMenuOverlay: some View {
    VStack {
      HStack {
        Spacer(minLength: 0)
        VStack(alignment: .trailing, spacing: 0) {
          Button {
            if isMacTopMenuExpanded {
              collapseMacTopMenuImmediately()
            } else {
              expandMacTopMenu()
            }
          } label: {
            Image(systemName: "ellipsis")
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(isMacTopMenuExpanded ? theaterAccent : .white)
              .rotationEffect(.degrees(isMacTopMenuExpanded ? 90 : 0))
              .frame(width: 34, height: 34)
              .background {
                ZStack {
                  Circle().fill(.ultraThinMaterial)
                  if isMacTopMenuExpanded {
                    Circle().fill(Color.white.opacity(0.12))
                  }
                }
              }
              .overlay(
                Circle().strokeBorder(
                  isMacTopMenuExpanded ? theaterAccent.opacity(0.7) : Color.white.opacity(0.22),
                  lineWidth: 0.9
                )
              )
              .shadow(color: .black.opacity(isMacTopMenuExpanded ? 0.42 : 0.25), radius: 10, y: 4)
              .animation(.spring(response: 0.26, dampingFraction: 0.8), value: isMacTopMenuExpanded)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(L10n.t("More Options"))
          .onHover { hovering in
            isHoveringMacTopMenuTrigger = hovering
            updateMacTopMenuHoverState()
          }

          if isMacTopMenuExpanded {
            VStack(spacing: 0) {
              // 透明过渡桥接区，避免光标从按钮滑向菜单面板时意外断开悬停
              Color.clear
                .frame(width: 232, height: 8)
                .contentShape(Rectangle())

              macTopMenuPanel
            }
            .onHover { hovering in
              guard isMacTopMenuExpanded || !hovering else { return }
              isHoveringMacTopMenuPanel = hovering
              updateMacTopMenuHoverState()
            }
            .transition(
              .asymmetric(
                insertion: .scale(scale: 0.90, anchor: .topTrailing)
                  .combined(with: .opacity)
                  .combined(with: .offset(y: -6)),
                removal: .scale(scale: 0.93, anchor: .topTrailing)
                  .combined(with: .opacity)
                  .combined(with: .offset(y: -4))
              )
            )
          }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.top, chromeTopPadding)
    .padding(.trailing, chromeHorizontalPadding + (showEpisodeSidebar ? episodeSidebarWidth + 10 : 0))
    .ignoresSafeArea(edges: .top)
  }

  private var macTopMenuPanel: some View {
    VStack(alignment: .leading, spacing: 3) {
      if !session.seasonEpisodes.isEmpty {
        MacHoverMenuRow(
          title: L10n.t("Episodes"),
          systemImage: "list.bullet.rectangle",
          isActive: showEpisodeSidebar,
          accent: theaterAccent
        ) {
          collapseMacTopMenuImmediately()
          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            showVideoInfo = false
            showEpisodeSidebar.toggle()
          }
        }
      }

      if session.availableStreams.count > 1 {
        MacHoverMenuRow(
          title: L10n.t("Switch Source"),
          systemImage: "server.rack",
          isActive: isMacSourceListExpanded,
          trailingIcon: "chevron.right",
          trailingRotation: isMacSourceListExpanded ? 90 : 0,
          accent: theaterAccent
        ) {
          withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            isMacSourceListExpanded.toggle()
          }
        }

        if isMacSourceListExpanded {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(session.availableStreams) { stream in
              let isCurrent = stream.id == session.activeStream.id
              let spec = [stream.resolutionBadge, stream.hdrFormat, stream.videoCodec]
                .compactMap { $0 }
                .joined(separator: " · ")
              MacHoverSourceOptionRow(
                sourceName: stream.sourceName,
                specSummary: spec.isEmpty ? nil : spec,
                isSelected: isCurrent,
                accent: theaterAccent
              ) {
                collapseMacTopMenuImmediately()
                Task { await session.switchStream(to: stream) }
              }
            }
          }
          .padding(.leading, 10)
          .padding(.vertical, 2)
          .transition(.opacity.combined(with: .move(edge: .top)))
        }
      }

      if !session.seasonEpisodes.isEmpty || session.availableStreams.count > 1 {
        Divider()
          .overlay(Color.white.opacity(0.12))
          .padding(.vertical, 3)
          .padding(.horizontal, 6)
      }

      MacHoverMenuRow(
        title: session.fillsContainer ? L10n.t("Fit to Window") : L10n.t("Fill Screen"),
        systemImage: session.fillsContainer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
        isActive: session.fillsContainer,
        accent: theaterAccent
      ) {
        session.toggleFillMode()
      }

      MacHoverMenuRow(
        title: L10n.t("Horizontal Mirror"),
        systemImage: session.isHorizontallyMirrored
          ? "arrow.left.and.right.righttriangle.left.righttriangle.right.fill"
          : "arrow.left.and.right.righttriangle.left.righttriangle.right",
        isActive: session.isHorizontallyMirrored,
        accent: theaterAccent
      ) {
        session.toggleHorizontalMirror()
      }

      Divider()
        .overlay(Color.white.opacity(0.12))
        .padding(.vertical, 3)
        .padding(.horizontal, 6)

      MacHoverMenuRow(
        title: L10n.t("Video Info"),
        systemImage: "info.circle",
        isActive: showVideoInfo,
        accent: theaterAccent
      ) {
        session.refreshDecodingInfo()
        collapseMacTopMenuImmediately()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
          showEpisodeSidebar = false
          showVideoInfo.toggle()
        }
      }
    }
    .padding(6)
    .frame(width: 232, alignment: .leading)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.48))
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.85)
    )
    .shadow(color: .black.opacity(0.5), radius: 22, y: 10)
  }

  private func expandMacTopMenu() {
    macTopMenuCloseTask?.cancel()
    macTopMenuCloseTask = nil
    session.setControlsHovering(true)
    guard !isMacTopMenuExpanded else { return }
    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
      isMacTopMenuExpanded = true
    }
  }

  private func collapseMacTopMenuImmediately() {
    macTopMenuCloseTask?.cancel()
    macTopMenuCloseTask = nil
    isHoveringMacTopMenuTrigger = false
    isHoveringMacTopMenuPanel = false
    withAnimation(.spring(response: 0.22, dampingFraction: 0.92)) {
      isMacTopMenuExpanded = false
      isMacSourceListExpanded = false
    }
    session.setControlsHovering(false)
  }

  private func updateMacTopMenuHoverState() {
    if isHoveringMacTopMenuTrigger || isHoveringMacTopMenuPanel {
      expandMacTopMenu()
    } else {
      macTopMenuCloseTask?.cancel()
      macTopMenuCloseTask = Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        guard !isHoveringMacTopMenuTrigger, !isHoveringMacTopMenuPanel else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.92)) {
          isMacTopMenuExpanded = false
          isMacSourceListExpanded = false
        }
        session.setControlsHovering(false)
      }
    }
  }
  #else
  /// iOS 右上角统一展开菜单：收拢选集、切源、画面填充、水平镜像与视频信息
  private var topRightMenu: some View {
    Menu {
      if !session.seasonEpisodes.isEmpty {
        Button {
          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            showVideoInfo = false
            showEpisodeSidebar.toggle()
          }
        } label: {
          Label(
            L10n.t("Episodes"),
            systemImage: showEpisodeSidebar ? "checkmark" : "list.bullet.rectangle"
          )
        }
      }

      if session.availableStreams.count > 1 {
        Menu {
          ForEach(session.availableStreams) { stream in
            Button {
              Task { await session.switchStream(to: stream) }
            } label: {
              let spec = [stream.resolutionBadge, stream.hdrFormat, stream.videoCodec]
                .compactMap { $0 }
                .joined(separator: " · ")
              let suffix = spec.isEmpty ? "" : " (\(spec))"
              if stream.id == session.activeStream.id {
                Label("\(stream.sourceName)\(suffix)", systemImage: "checkmark")
              } else {
                Text("\(stream.sourceName)\(suffix)")
              }
            }
          }
        } label: {
          Label(L10n.t("Switch Source"), systemImage: "server.rack")
        }
      }

      if !session.seasonEpisodes.isEmpty || session.availableStreams.count > 1 {
        Divider()
      }

      Button {
        session.toggleFillMode()
      } label: {
        Label(
          session.fillsContainer ? L10n.t("Fit to Window") : L10n.t("Fill Screen"),
          systemImage: session.fillsContainer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        )
      }

      Button {
        session.toggleHorizontalMirror()
      } label: {
        Label(
          L10n.t("Horizontal Mirror"),
          systemImage: session.isHorizontallyMirrored
            ? "checkmark"
            : "arrow.left.and.right.righttriangle.left.righttriangle.right"
        )
      }

      Divider()

      Button {
        session.refreshDecodingInfo()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
          showEpisodeSidebar = false
          showVideoInfo.toggle()
        }
      } label: {
        Label(
          L10n.t("Video Info"),
          systemImage: showVideoInfo ? "checkmark" : "info.circle"
        )
      }
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: 14, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: 34, height: 34)
        .background(.ultraThinMaterial, in: Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(L10n.t("More Options"))
  }
  #endif

  #if os(iOS)
  /// iOS 居中播控区：快退 / 播放暂停 / 快进，避免与底部字幕区域重叠
  private var centerTransportControls: some View {
    HStack(spacing: isNarrowPortrait ? 32 : 42) {
      Button {
        Task { await session.skip(by: -skipIntervalSeconds) }
      } label: {
        Image(systemName: skipBackwardIconName)
          .font(.system(size: 22, weight: .semibold))
          .foregroundStyle(.white)
          .frame(width: 50, height: 50)
          .background(.ultraThinMaterial, in: Circle())
          .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.9))
          .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
      }

      Button {
        session.togglePlayPause()
      } label: {
        Image(systemName: session.state == .playing ? "pause.fill" : "play.fill")
          .font(.system(size: 26, weight: .bold))
          .foregroundStyle(.black)
          .offset(x: session.state == .playing ? 0 : 2)
          .frame(width: 66, height: 66)
          .background(Color.white.opacity(0.95), in: Circle())
          .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
      }

      Button {
        Task { await session.skip(by: skipIntervalSeconds) }
      } label: {
        Image(systemName: skipForwardIconName)
          .font(.system(size: 22, weight: .semibold))
          .foregroundStyle(.white)
          .frame(width: 50, height: 50)
          .background(.ultraThinMaterial, in: Circle())
          .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.9))
          .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
      }
    }
    .buttonStyle(.plain)
  }
  #endif

  /// 底部左右分置角标：中下部完全留空给字幕
  private var bottomActionCorners: some View {
    HStack(alignment: .bottom, spacing: 12) {
      #if os(macOS)
      bottomLeftTransportControls
      #endif

      Spacer(minLength: 0)

      bottomRightControls
    }
  }

  #if os(macOS)
  /// macOS 左下角紧凑播控胶囊
  private var bottomLeftTransportControls: some View {
    HStack(spacing: 10) {
      Button {
        Task { await session.skip(by: -skipIntervalSeconds) }
      } label: {
        Image(systemName: skipBackwardIconName)
          .font(.system(size: 15, weight: .semibold))
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
      }

      Button {
        session.togglePlayPause()
      } label: {
        Image(systemName: session.state == .playing ? "pause.fill" : "play.fill")
          .font(.system(size: 15, weight: .bold))
          .foregroundStyle(.black)
          .offset(x: session.state == .playing ? 0 : 1)
          .frame(width: 34, height: 34)
          .background(Color.white.opacity(0.96), in: Circle())
      }

      Button {
        Task { await session.skip(by: skipIntervalSeconds) }
      } label: {
        Image(systemName: skipForwardIconName)
          .font(.system(size: 15, weight: .semibold))
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
      }
    }
    .buttonStyle(.plain)
    .foregroundStyle(.white)
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
    .shadow(color: .black.opacity(0.38), radius: 12, y: 4)
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }
  }
  #endif

  /// 右下角紧凑胶囊：倍速、音轨、字幕、音量/静音
  private var bottomRightControls: some View {
    HStack(spacing: isNarrowPortrait ? 10 : 12) {
      // 倍速菜单
      Menu {
        ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
          Button {
            session.setRate(rate)
          } label: {
            let label = String(format: "%.2gx", rate)
            if abs(session.playbackRate - rate) < 0.01 {
              Label(label, systemImage: "checkmark")
            } else {
              Text(label)
            }
          }
        }
      } label: {
        Text(String(format: "%.2gx", session.playbackRate))
          .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Color.white.opacity(0.14), in: Capsule())
      }

      // 音轨菜单
      if !session.audioTracks.isEmpty {
        Menu {
          ForEach(session.audioTracks) { track in
            Button {
              session.selectAudioTrack(id: track.id)
            } label: {
              if session.selectedAudioTrackID == track.id {
                Label(track.title, systemImage: "checkmark")
              } else {
                Text(track.title)
              }
            }
          }
        } label: {
          Image(systemName: "waveform")
            .font(.system(size: 14.5, weight: .semibold))
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
        }
      }

      // 字幕菜单（内嵌 + Emby 外挂）
      if hasSubtitleOptions {
        Menu {
          Button(L10n.t("Off")) {
            session.selectEmbeddedSubtitle(id: nil)
            Task { await session.selectExternalSubtitle(nil) }
          }
          if !session.embeddedSubtitleTracks.isEmpty {
            Section(L10n.t("Embedded")) {
              ForEach(session.embeddedSubtitleTracks) { track in
                Button {
                  session.selectEmbeddedSubtitle(id: track.id)
                } label: {
                  if session.selectedEmbeddedSubtitleTrackID == track.id {
                    Label(track.title, systemImage: "checkmark")
                  } else {
                    Text(track.title)
                  }
                }
              }
            }
          }
          if !session.externalSubtitles.isEmpty {
            Section(L10n.t("Server Subtitles")) {
              ForEach(session.externalSubtitles) { sub in
                Button {
                  Task { await session.selectExternalSubtitle(sub) }
                } label: {
                  if session.selectedExternalSubtitleID == sub.id {
                    Label(sub.title, systemImage: "checkmark")
                  } else {
                    Text(sub.title)
                  }
                }
              }
            }
          }
        } label: {
          let isSubActive = session.selectedEmbeddedSubtitleTrackID != nil || session.selectedExternalSubtitleID != nil
          Image(systemName: isSubActive ? "captions.bubble.fill" : "captions.bubble")
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(isSubActive ? theaterAccent : .white)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
        }
      }

      volumeControl
    }
    .buttonStyle(.plain)
    .foregroundStyle(.white)
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
    .shadow(color: .black.opacity(0.38), radius: 12, y: 4)
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }
  }

  /// 底部极简进度条（无厚重卡片背景，最小化垂直遮挡）
  private var bottomProgressBar: some View {
    HStack(spacing: 10) {
      Text(MediaMetadata.formatTime(displayedTime))
        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(.white.opacity(0.95))
        .shadow(color: .black.opacity(0.85), radius: 3, y: 1)
        .frame(width: 50, alignment: .trailing)

      timelineScrubber

      Text("-\(MediaMetadata.formatTime(max(session.duration - displayedTime, 0)))")
        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(.white.opacity(0.84))
        .shadow(color: .black.opacity(0.85), radius: 3, y: 1)
        .frame(width: 54, alignment: .leading)
    }
    .padding(.vertical, 2)
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }
  }

  // MARK: - Custom Timeline Scrubber (Pure SwiftUI)

  private var timelineScrubber: some View {
    GeometryReader { geo in
      let width = max(geo.size.width, 1)
      let isActive = isScrubbing || isTimelineHovering
      let trackHeight: CGFloat = isActive ? 6 : 4
      let knobSize: CGFloat = isActive ? 13 : 9
      let knobOffset = min(max(width * progressFraction - knobSize * 0.5, 0), max(width - knobSize, 0))

      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.white.opacity(0.22))
          .frame(height: trackHeight)

        Capsule()
          .fill(Color.white.opacity(0.36))
          .frame(width: width * bufferedFraction, height: trackHeight)

        Capsule()
          .fill(Color.white)
          .frame(width: width * progressFraction, height: trackHeight)

        if let hoverFrac = timelineHoverFraction, !isScrubbing {
          Rectangle()
            .fill(Color.white.opacity(0.75))
            .frame(width: 1.5, height: 10)
            .offset(x: min(max(width * hoverFrac - 0.75, 0), max(width - 1.5, 0)))
        }

        Circle()
          .fill(Color.white)
          .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
          .frame(width: knobSize, height: knobSize)
          .offset(x: knobOffset)

        if let bubbleFrac = isScrubbing ? progressFraction : timelineHoverFraction, session.duration > 0 {
          let bubbleTime = bubbleFrac * session.duration
          Text(MediaMetadata.formatTime(bubbleTime))
            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.black.opacity(0.82), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
            .fixedSize()
            .position(
              x: min(max(width * bubbleFrac, 30), max(width - 30, 30)),
              y: -12
            )
            .allowsHitTesting(false)
        }
      }
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        switch phase {
        case let .active(location):
          isTimelineHovering = true
          timelineHoverFraction = min(max(location.x / width, 0), 1)
          session.notifyUserActivity()
        case .ended:
          isTimelineHovering = false
          timelineHoverFraction = nil
        }
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard session.duration > 0 else { return }
            if !isScrubbing {
              isScrubbing = true
              session.setInteractingWithControls(true)
            }
            let frac = min(max(value.location.x / width, 0), 1)
            scrubTime = frac * session.duration
          }
          .onEnded { value in
            guard session.duration > 0 else {
              isScrubbing = false
              session.setInteractingWithControls(false)
              return
            }
            let frac = min(max(value.location.x / width, 0), 1)
            let target = frac * session.duration
            scrubTime = target
            isScrubbing = false
            session.setInteractingWithControls(false)
            Task { await session.seek(to: target, precise: true) }
          }
      )
      .animation(.easeOut(duration: 0.12), value: isActive)
    }
    .frame(height: 22)
  }

  // MARK: - Volume / Mute Control

  @ViewBuilder
  private var volumeControl: some View {
    #if os(macOS)
    HStack(spacing: 8) {
      Button {
        session.toggleMute()
      } label: {
        Image(systemName: volumeIconName)
          .font(.system(size: 15, weight: .semibold))
          .frame(width: 22, height: 22)
      }
      .help(session.isMuted ? L10n.t("Unmute (M)") : L10n.t("Mute (M)"))

      customVolumeSlider(width: 72)

      Text("\(Int(((session.isMuted ? 0 : session.volume) * 100).rounded()))%")
        .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(.white.opacity(0.75))
        .frame(width: 32, alignment: .leading)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(
      Capsule()
        .fill(isHoveringVolumeControl || isDraggingVolume ? Color.white.opacity(0.14) : Color.white.opacity(0.08))
    )
    .onHover { hovering in
      isHoveringVolumeControl = hovering
      session.setControlsHovering(hovering)
    }
    #else
    // iOS 音量交由系统硬件键与右侧上下滑手势控制，页面内仅提供静音开关
    Button {
      session.toggleMute()
    } label: {
      Image(systemName: session.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        .font(.system(size: 14.5, weight: .semibold))
        .foregroundStyle(session.isMuted ? TheaterTheme.hdrAmber : .white)
        .frame(width: 26, height: 26)
        .contentShape(Rectangle())
    }
    .accessibilityLabel(session.isMuted ? L10n.t("Unmute") : L10n.t("Mute"))
    #endif
  }

  #if os(macOS)
  private func customVolumeSlider(width: CGFloat) -> some View {
    let effectiveVolume = Double(session.isMuted ? 0 : session.volume)
    return GeometryReader { geo in
      let trackW = max(geo.size.width, 1)
      let knobSize: CGFloat = (isDraggingVolume || isHoveringVolumeControl) ? 11 : 8
      let knobOffset = min(max(trackW * effectiveVolume - knobSize * 0.5, 0), max(trackW - knobSize, 0))

      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.white.opacity(0.24))
          .frame(height: 4)

        Capsule()
          .fill(Color.white)
          .frame(width: trackW * effectiveVolume, height: 4)

        Circle()
          .fill(Color.white)
          .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
          .frame(width: knobSize, height: knobSize)
          .offset(x: knobOffset)
      }
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            if !isDraggingVolume {
              isDraggingVolume = true
              session.setInteractingWithControls(true)
            }
            let frac = Float(min(max(value.location.x / trackW, 0), 1))
            session.setVolume(frac)
          }
          .onEnded { value in
            let frac = Float(min(max(value.location.x / trackW, 0), 1))
            session.setVolume(frac)
            isDraggingVolume = false
            session.setInteractingWithControls(false)
          }
      )
    }
    .frame(width: width, height: 20)
  }
  #endif

  // MARK: - Overlays

  #if os(iOS)
  private func iosVerticalGestureHUDOverlay(_ hud: IOSVerticalGestureHUDState) -> some View {
    let percentage = Int((hud.value * 100).rounded())
    let iconName: String = switch hud.target {
    case .brightness:
      hud.value < 0.35 ? "sun.min.fill" : "sun.max.fill"
    case .volume:
      if hud.value <= 0.001 {
        "speaker.slash.fill"
      } else if hud.value < 0.34 {
        "speaker.wave.1.fill"
      } else if hud.value < 0.67 {
        "speaker.wave.2.fill"
      } else {
        "speaker.wave.3.fill"
      }
    }
    let topOffset: CGFloat = isLandscapePhone ? 54 : (isNarrowPortrait ? 96 : 72)

    return VStack {
      HStack(spacing: 11) {
        Image(systemName: iconName)
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(.white)
          .frame(width: 22, height: 22)

        GeometryReader { geo in
          let trackWidth = max(geo.size.width, 1)
          ZStack(alignment: .leading) {
            Capsule()
              .fill(Color.white.opacity(0.22))
              .frame(height: 5)
            Capsule()
              .fill(Color.white)
              .frame(width: trackWidth * min(max(hud.value, 0), 1), height: 5)
          }
          .frame(maxHeight: .infinity)
        }
        .frame(width: isNarrowPortrait ? 118 : 132, height: 14)

        Text("\(percentage)%")
          .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(.white.opacity(0.9))
          .frame(width: 38, alignment: .trailing)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 11)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
      .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
      .padding(.top, topOffset)

      Spacer()
    }
    .allowsHitTesting(false)
  }
  #endif

  private var skipIntroOverlay: some View {
    VStack {
      Spacer()
      HStack {
        Spacer()
        Button {
          Task { await session.skipIntro() }
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "forward.end.fill")
            Text(L10n.t("Skip Intro"))
          }
        }
        .buttonStyle(CinemaPrimaryButtonStyle(onBackdrop: true))
      }
      .padding(.trailing, chromeHorizontalPadding)
      .padding(.bottom, shouldShowChrome ? (isLandscapePhone ? 84 : 92) : (isLandscapePhone ? 18 : 26))
    }
  }

  private var subtitleOverlay: some View {
    VStack {
      Spacer()
      VStack(spacing: 4) {
        ForEach(session.activeSubtitleCues) { cue in
          Text(cue.text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
      }
      .padding(.horizontal, 28)
      .padding(.bottom, shouldShowChrome ? (isLandscapePhone ? 42 : 48) : (isLandscapePhone ? 16 : 24))
      .animation(.easeOut(duration: 0.18), value: shouldShowChrome)
    }
    .allowsHitTesting(false)
  }

  private func errorOverlay(message: String) -> some View {
    VStack(spacing: 14) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.system(size: 32))
        .foregroundStyle(TheaterTheme.hdrAmber)
      Text(L10n.t("Playback Error"))
        .font(.headline)
        .foregroundStyle(.white)
      Text(message)
        .font(.callout)
        .foregroundStyle(.white.opacity(0.8))
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
        .frame(maxWidth: 400)

      HStack(spacing: 10) {
        Button(L10n.t("Retry")) {
          Task { await session.start() }
        }
        .buttonStyle(CinemaPrimaryButtonStyle(compact: true, onBackdrop: true))

        if let backup = session.backupStreams.first {
          Button(L10n.format("Switch to %@", backup.sourceName)) {
            Task { await session.switchStream(to: backup) }
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true, onBackdrop: true))
        }
      }
    }
    .padding(24)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.9))
  }

  private func upNextOverlay(episode: EpisodeDetail) -> some View {
    VStack {
      Spacer()
      HStack {
        Spacer()
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            CinemaSpecBadge(text: L10n.t("UP NEXT"), tint: Color(red: 0.45, green: 0.72, blue: 1.0))
            Spacer()
            if let seconds = session.upNextCountdownSeconds {
              Text("\(seconds)s")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.9))
            }
          }

          HStack(spacing: 10) {
            RelayImageView(path: episode.stillPath, size: .w780, placeholderSymbol: "play.rectangle")
              .frame(width: 88, height: 50)
              .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
              Text("S\(episode.seasonNumber) · E\(episode.episodeNumber)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(TheaterTheme.accentBlue)
              Text(episode.name)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
            }
          }

          HStack(spacing: 8) {
            Button(L10n.t("Play Now")) {
              Task { await session.switchEpisode(to: episode) }
            }
            .buttonStyle(CinemaPrimaryButtonStyle(compact: true, onBackdrop: true))

            Button(L10n.t("Cancel")) {
              session.cancelUpNext()
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true, onBackdrop: true))
          }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.9))
        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
      }
      .padding(.trailing, chromeHorizontalPadding)
      .padding(.bottom, shouldShowChrome ? (isLandscapePhone ? 84 : 92) : (isLandscapePhone ? 18 : 26))
    }
  }

  // MARK: - Floating Video Info HUD

  private var videoInfoOverlay: some View {
    let card = VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "info.circle.fill")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(theaterAccent)

        Text(L10n.t("Video Info"))
          .font(.system(size: 13.5, weight: .bold, design: .rounded))
          .foregroundStyle(.white)

        Spacer(minLength: 8)

        Button {
          withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            showVideoInfo = false
          }
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 24, height: 24)
            .background(Color.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
      }

      Divider()
        .overlay(Color.white.opacity(0.14))

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 7) {
          videoInfoRow(label: L10n.t("Source"), value: resolvedSourceValue)
          videoInfoRow(label: L10n.t("Resolution"), value: resolvedResolutionValue)
          videoInfoRow(label: L10n.t("Video Codec"), value: resolvedVideoCodecValue)
          videoInfoRow(label: L10n.t("Dynamic Range"), value: resolvedDynamicRangeValue)
          if let audio = resolvedAudioValue {
            videoInfoRow(label: L10n.t("Audio"), value: audio)
          }
          videoInfoRow(
            label: L10n.t("Decoding Mode"),
            value: session.activeDecodingInfo.localizedModeLabel,
            accent: session.activeDecodingInfo.isHardwareAccelerated ? theaterAccent : TheaterTheme.hdrAmber
          )
          if let container = resolvedContainerValue {
            videoInfoRow(label: L10n.t("Container"), value: container)
          }
          if let fps = session.metadata?.frameRate, fps > 0 {
            videoInfoRow(label: L10n.t("Frame Rate"), value: MediaMetadata.formatFrameRate(fps))
          }
          if let bitRate = resolvedBitRateValue {
            videoInfoRow(label: L10n.t("Bitrate"), value: MediaMetadata.formatBitRate(bitRate))
          }
          if let speed = session.networkDownloadBytesPerSecond {
            videoInfoRow(label: L10n.t("Download Speed"), value: MediaMetadata.formatTransferSpeed(speed))
          }
        }
      }
      .frame(maxHeight: isLandscapePhone ? 220 : 340)
    }
    .padding(14)
    .frame(width: isNarrowPortrait ? 286 : 316, alignment: .leading)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.46))
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.85)
    )
    .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }

    let container = VStack {
      HStack {
        Spacer(minLength: 0)
        card
      }
      Spacer(minLength: 0)
    }
    .padding(.trailing, chromeHorizontalPadding)
    .padding(.top, chromeTopPadding + 44)
    .padding(.bottom, chromeBottomPadding + 36)

    #if os(macOS)
    return container.ignoresSafeArea(edges: .top)
    #else
    return container
    #endif
  }

  private func videoInfoRow(label: String, value: String, accent: Color? = nil) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(label)
        .font(.system(size: 11.5, weight: .medium, design: .rounded))
        .foregroundStyle(.white.opacity(0.58))
        .lineLimit(1)

      Spacer(minLength: 8)

      Text(value)
        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(accent ?? .white.opacity(0.95))
        .multilineTextAlignment(.trailing)
        .lineLimit(2)
    }
  }

  private var resolvedSourceValue: String {
    let sourceName = session.activeStream.sourceName
    let label = session.activeStream.displayLabel
    if !label.isEmpty, label != session.launchRequest.media.title, label != sourceName {
      return "\(sourceName) · \(label)"
    }
    return sourceName
  }

  private var resolvedResolutionValue: String {
    if let formatted = session.metadata?.formattedResolution {
      if let badge = session.metadata?.resolutionBadge ?? session.activeStream.resolutionBadge {
        return "\(formatted) (\(badge))"
      }
      return formatted
    }
    if let w = session.activeStream.width, let h = session.activeStream.height, w > 0, h > 0 {
      if let badge = session.activeStream.resolutionBadge {
        return "\(w)×\(h) (\(badge))"
      }
      return "\(w)×\(h)"
    }
    return session.activeStream.resolutionBadge ?? "—"
  }

  private var resolvedVideoCodecValue: String {
    session.metadata?.videoCodec ?? session.activeStream.videoCodec ?? "—"
  }

  private var resolvedDynamicRangeValue: String {
    let info = session.activeDecodingInfo
    let rangeLabel: String
    if info.isDolbyVisionPassthrough {
      rangeLabel = "Dolby Vision"
    } else if let hdr = session.activeStream.hdrFormat {
      rangeLabel = hdr
    } else if session.metadata?.isHDR == true {
      rangeLabel = "HDR"
    } else {
      rangeLabel = "SDR"
    }
    if let colorSpace = session.metadata?.colorSpaceName,
       !colorSpace.isEmpty,
       colorSpace.caseInsensitiveCompare(rangeLabel) != .orderedSame
    {
      return "\(rangeLabel) · \(colorSpace)"
    }
    return rangeLabel
  }

  private var resolvedAudioValue: String? {
    if let summary = session.activeStream.audioSummary, !summary.isEmpty {
      return summary
    }
    return session.metadata?.audioCodec
  }

  private var resolvedContainerValue: String? {
    let raw = session.metadata?.containerFormat ?? session.activeStream.container
    guard let raw, !raw.isEmpty else { return nil }
    return raw.uppercased()
  }

  private var resolvedBitRateValue: Double? {
    if let bitRate = session.metadata?.bitRate, bitRate > 0 {
      return bitRate
    }
    if let bitRate = session.activeStream.bitRate, bitRate > 0 {
      return Double(bitRate)
    }
    return nil
  }

  // MARK: - Right Episode Sidebar (Non-Modal)

  private var episodeSidebarWidth: CGFloat {
    #if os(iOS)
    300
    #else
    340
    #endif
  }

  private var episodeSidebarOverlay: some View {
    HStack(spacing: 0) {
      #if os(iOS)
      Color.black.opacity(0.001)
        .contentShape(Rectangle())
        .onTapGesture {
          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            showEpisodeSidebar = false
          }
        }
      #else
      Spacer(minLength: 0)
      #endif

      VStack(spacing: 0) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(L10n.t("Episodes"))
              .font(.system(size: 16, weight: .bold, design: .rounded))
              .foregroundStyle(.white)
            if let s = session.currentSeasonNumber {
              Text(L10n.format("Season %lld · %lld episodes", s, session.seasonEpisodes.count))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            }
          }
          Spacer()
          Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
              showEpisodeSidebar = false
            }
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(.white.opacity(0.9))
              .frame(width: 28, height: 28)
              .background(Color.white.opacity(0.12), in: Circle())
          }
          .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)

        Divider()
          .overlay(Color.white.opacity(0.12))

        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 10) {
              ForEach(session.seasonEpisodes) { ep in
                let isCurrent = ep.seasonNumber == session.currentSeasonNumber && ep.episodeNumber == session.currentEpisodeNumber
                Button {
                  guard !isCurrent else { return }
                  Task { await session.switchEpisode(to: ep) }
                } label: {
                  HStack(spacing: 10) {
                    ZStack(alignment: .bottomTrailing) {
                      RelayImageView(path: ep.stillPath, size: .w780, placeholderSymbol: "play.rectangle")
                        .frame(width: 96, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                      if isCurrent {
                        Image(systemName: "waveform")
                          .font(.system(size: 10, weight: .bold))
                          .foregroundStyle(.white)
                          .padding(4)
                          .background(theaterAccent, in: Circle())
                          .padding(4)
                      }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                      HStack(spacing: 6) {
                        Text("E\(ep.episodeNumber)")
                          .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                          .foregroundStyle(isCurrent ? theaterAccent : .white.opacity(0.65))
                        if let runtime = ep.runtimeMinutes, runtime > 0 {
                          Text("· \(runtime)m")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.45))
                        }
                      }
                      Text(ep.name)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                      if let overview = ep.overview, !overview.isEmpty {
                        Text(overview)
                          .font(.caption2)
                          .foregroundStyle(.white.opacity(0.55))
                          .lineLimit(2)
                          .multilineTextAlignment(.leading)
                      }
                    }
                    Spacer(minLength: 0)
                  }
                  .padding(9)
                  .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                      .fill(isCurrent ? theaterAccent.opacity(0.18) : Color.white.opacity(0.06))
                      .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                          .strokeBorder(isCurrent ? theaterAccent.opacity(0.6) : Color.white.opacity(0.1), lineWidth: 0.9)
                      )
                  )
                }
                .buttonStyle(.plain)
                .id(ep.id)
              }
            }
            .padding(14)
          }
          .onAppear {
            if let current = session.seasonEpisodes.first(where: {
              $0.seasonNumber == session.currentSeasonNumber && $0.episodeNumber == session.currentEpisodeNumber
            }) {
              proxy.scrollTo(current.id, anchor: .center)
            }
          }
        }
      }
      .frame(width: episodeSidebarWidth)
      .frame(maxHeight: .infinity)
      .background {
        ZStack {
          Rectangle().fill(.ultraThinMaterial)
          Color.black.opacity(0.55)
        }
        .ignoresSafeArea(edges: .vertical)
      }
      .overlay(alignment: .leading) {
        Rectangle()
          .fill(Color.white.opacity(0.14))
          .frame(width: 0.8)
          .ignoresSafeArea(edges: .vertical)
      }
      .shadow(color: .black.opacity(0.55), radius: 24, x: -8)
      .onHover { hovering in
        session.setControlsHovering(hovering)
      }
    }
  }

  private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
    switch press.key {
    case .space:
      session.togglePlayPause()
      return .handled
    case .return:
      if session.activeSkipIntroTarget != nil {
        Task { await session.skipIntro() }
        return .handled
      }
      return .ignored
    case .leftArrow:
      Task { await session.skip(by: -skipIntervalSeconds) }
      return .handled
    case .rightArrow:
      Task { await session.skip(by: skipIntervalSeconds) }
      return .handled
    case .upArrow:
      #if os(macOS)
      session.setVolume(session.volume + 0.05)
      return .handled
      #else
      return .ignored
      #endif
    case .downArrow:
      #if os(macOS)
      session.setVolume(session.volume - 0.05)
      return .handled
      #else
      return .ignored
      #endif
    case .escape:
      #if os(macOS)
      if isMacTopMenuExpanded {
        collapseMacTopMenuImmediately()
        return .handled
      }
      #endif
      if showVideoInfo {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
          showVideoInfo = false
        }
        return .handled
      }
      if showEpisodeSidebar {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
          showEpisodeSidebar = false
        }
        return .handled
      }
      session.close()
      dismiss()
      return .handled
    default:
      switch press.characters.lowercased() {
      case "m":
        session.toggleMute()
        return .handled
      default:
        return .ignored
      }
    }
  }
}

#if os(macOS)
/// macOS 悬停展开菜单单行操作项
private struct MacHoverMenuRow: View {
  let title: String
  let systemImage: String
  var isActive: Bool = false
  var trailingIcon: String? = nil
  var trailingRotation: Double = 0
  let accent: Color
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        Image(systemName: systemImage)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(isActive ? accent : .white.opacity(0.88))
          .frame(width: 18, alignment: .center)

        Text(title)
          .font(.system(size: 12.5, weight: .medium, design: .rounded))
          .foregroundStyle(.white.opacity(0.95))
          .lineLimit(1)

        Spacer(minLength: 8)

        if let trailingIcon {
          Image(systemName: trailingIcon)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white.opacity(0.6))
            .rotationEffect(.degrees(trailingRotation))
        } else if isActive {
          Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(accent)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(isHovered ? Color.white.opacity(0.14) : Color.clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
  }
}

/// macOS 悬停展开菜单内嵌切源选项行
private struct MacHoverSourceOptionRow: View {
  let sourceName: String
  let specSummary: String?
  let isSelected: Bool
  let accent: Color
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 1.5) {
          Text(sourceName)
            .font(.system(size: 12, weight: isSelected ? .semibold : .medium, design: .rounded))
            .foregroundStyle(isSelected ? accent : .white.opacity(0.92))
            .lineLimit(1)

          if let specSummary {
            Text(specSummary)
              .font(.system(size: 10, weight: .medium, design: .rounded))
              .foregroundStyle(.white.opacity(0.55))
              .lineLimit(1)
          }
        }

        Spacer(minLength: 6)

        if isSelected {
          Image(systemName: "checkmark")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(accent)
        }
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 5.5)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(isHovered ? Color.white.opacity(0.12) : (isSelected ? accent.opacity(0.12) : Color.clear))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
  }
}

/// 监听 macOS 影院播放窗口全屏与退出状态，并禁用 AppKit 窗口恢复以避免退出或崩溃重开后出现空白播放窗
struct MacPlayerWindowObserver: NSViewRepresentable {
  @Binding var isFullScreen: Bool
  var onApplicationWillTerminate: (() -> Void)?

  func makeNSView(context: Context) -> ObserverView {
    let view = ObserverView()
    view.onFullScreenChange = { fullScreen in
      if isFullScreen != fullScreen {
        isFullScreen = fullScreen
      }
    }
    view.onApplicationWillTerminate = onApplicationWillTerminate
    return view
  }

  func updateNSView(_ nsView: ObserverView, context: Context) {
    nsView.onFullScreenChange = { fullScreen in
      if isFullScreen != fullScreen {
        isFullScreen = fullScreen
      }
    }
    nsView.onApplicationWillTerminate = onApplicationWillTerminate
  }

  final class ObserverView: NSView {
    var onFullScreenChange: ((Bool) -> Void)?
    var onApplicationWillTerminate: (() -> Void)?
    private var tokens: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      clearObservers()
      guard let window else { return }
      // 播放窗为临时会话，禁止系统写入或恢复窗口快照（正常退出与崩溃重启均适用）
      window.isRestorable = false
      window.invalidateRestorableState()
      onFullScreenChange?(window.styleMask.contains(.fullScreen))

      let center = NotificationCenter.default
      tokens.append(
        center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(true) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(true) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(false) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(false) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onApplicationWillTerminate?() }
        }
      )
    }

    private func clearObservers() {
      for token in tokens {
        NotificationCenter.default.removeObserver(token)
      }
      tokens.removeAll()
    }

    isolated deinit {
      clearObservers()
    }
  }
}
#endif
