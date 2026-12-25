import OlyPlaybackModel
import SwiftUI

/// 沉浸式影院播放界面（macOS 独立无边框影院窗 / iOS 全屏播放）
struct TheaterPlayerView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.theaterAccent) private var theaterAccent
  @State private var session: TheaterPlaybackSession
  @State private var isScrubbing = false
  @State private var scrubTime: TimeInterval = 0
  @State private var isTimelineHovering = false
  @State private var timelineHoverFraction: Double?
  @State private var showEpisodeSidebar = false
  @State private var showVolumePopover = false
  @State private var isHoveringVolumeControl = false
  @State private var isDraggingVolume = false
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  init(launchRequest: PlaybackLaunchRequest, container: AppContainer) {
    _session = State(initialValue: TheaterPlaybackSession(launchRequest: launchRequest, container: container))
  }

  private var shouldShowChrome: Bool {
    session.isChromeVisible || session.state != .playing || isScrubbing || isDraggingVolume || showVolumePopover
  }

  private var volumeIconName: String {
    if session.isMuted || session.volume <= 0.001 { return "speaker.slash.fill" }
    if session.volume < 0.34 { return "speaker.wave.1.fill" }
    if session.volume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }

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

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      Color.black.ignoresSafeArea()

      TheaterVideoSurface(session: session)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()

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
    }
    .animation(.spring(response: 0.28, dampingFraction: 0.86), value: showEpisodeSidebar)
    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.activeSkipIntroTarget != nil)
    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.upNextEpisode?.id)
    .onHover { hovering in
      session.handlePointerHoverChanged(hovering)
    }
    .onChange(of: showEpisodeSidebar) { _, isOpen in
      session.setEpisodeSidebarOpen(isOpen)
    }
    .onChange(of: showVolumePopover) { _, isOpen in
      session.setInteractingWithControls(isOpen || isScrubbing || isDraggingVolume)
    }
    .focusable()
    .focusEffectDisabled()
    .onKeyPress { press in
      handleKeyPress(press)
    }
    .task {
      await session.start()
    }
    .onDisappear {
      session.close()
    }
    #if os(macOS)
    .frame(minWidth: 880, minHeight: 500)
    #endif
  }

  // MARK: - Chrome Overlay

  private var chromeOverlay: some View {
    ZStack {
      // 顶部与底部柔和暗角遮罩，让玻璃控件更清晰
      VStack {
        LinearGradient(
          colors: [.black.opacity(0.72), .clear],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 120)
        Spacer()
        LinearGradient(
          colors: [.clear, .black.opacity(0.80)],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 170)
      }
      .ignoresSafeArea()
      .allowsHitTesting(false)

      VStack {
        topBar
        Spacer()
        bottomControlBar
      }
      .padding(.horizontal, 22)
      .padding(.vertical, 18)
      .padding(.trailing, showEpisodeSidebar ? episodeSidebarWidth + 12 : 0)
    }
  }

  private var topBar: some View {
    HStack(spacing: 12) {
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

      VStack(alignment: .leading, spacing: 3) {
        Text(session.displayTitle)
          .font(.system(size: 15, weight: .bold, design: .rounded))
          .foregroundStyle(.white)
          .lineLimit(1)

        HStack(spacing: 6) {
          CinemaSpecBadge(text: session.activeStream.sourceName, tint: TheaterTheme.accentBlue)
          if let res = session.activeStream.resolutionBadge {
            CinemaSpecBadge(text: res, tint: res == "4K" ? TheaterTheme.cinemaGold : .white)
          }
          if let hdr = session.activeStream.hdrFormat {
            CinemaSpecBadge(text: hdr, tint: hdr.contains("Dolby") ? TheaterTheme.dolbyPurple : TheaterTheme.hdrAmber)
          }
        }
      }

      Spacer()

      // 右侧选集侧边栏切换按钮
      if !session.seasonEpisodes.isEmpty {
        Button {
          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            showEpisodeSidebar.toggle()
          }
        } label: {
          Label(L10n.t("Episodes"), systemImage: showEpisodeSidebar ? "sidebar.right" : "list.bullet.rectangle")
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true, isActive: showEpisodeSidebar, onBackdrop: true))
      }

      // 播放内无缝切源菜单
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
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
      }
    }
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }
  }

  private var bottomControlBar: some View {
    VStack(spacing: 12) {
      // 纯 SwiftUI 自定义时间轴（彻底避免 macOS NSSlider 隐藏后残留焦点圆点/系统着色）
      HStack(spacing: 12) {
        Text(MediaMetadata.formatTime(displayedTime))
          .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(.white.opacity(0.92))
          .frame(width: 56, alignment: .trailing)

        timelineScrubber

        Text("-\(MediaMetadata.formatTime(max(session.duration - displayedTime, 0)))")
          .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(.white.opacity(0.78))
          .frame(width: 60, alignment: .leading)
      }

      HStack(spacing: 18) {
        Button {
          Task { await session.skip(by: -skipIntervalSeconds) }
        } label: {
          Image(systemName: "gobackward.10")
            .font(.system(size: 17, weight: .semibold))
        }

        Button {
          session.togglePlayPause()
        } label: {
          Image(systemName: session.state == .playing ? "pause.fill" : "play.fill")
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 44, height: 44)
            .background(Color.white.opacity(0.96), in: Circle())
        }

        Button {
          Task { await session.skip(by: skipIntervalSeconds) }
        } label: {
          Image(systemName: "goforward.10")
            .font(.system(size: 17, weight: .semibold))
        }

        Spacer()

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
            .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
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
              .font(.system(size: 15, weight: .semibold))
          }
        }

        // 字幕菜单（内嵌 + Emby 外挂）
        if !session.embeddedSubtitleTracks.isEmpty || !session.externalSubtitles.isEmpty {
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
            Image(systemName: "captions.bubble")
              .font(.system(size: 15, weight: .semibold))
          }
        }

        Button {
          session.toggleFillMode()
        } label: {
          Image(systemName: session.fillsContainer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 14.5, weight: .semibold))
        }

        Button {
          session.rotateClockwise()
        } label: {
          Image(systemName: "rotate.right")
            .font(.system(size: 15, weight: .semibold))
        }

        volumeControl
      }
      .buttonStyle(.plain)
      .foregroundStyle(.white)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 14)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.9))
    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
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

  // MARK: - Volume Control (Mute + Drag Slider)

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

      customVolumeSlider(width: 82)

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
    Button {
      showVolumePopover.toggle()
    } label: {
      Image(systemName: volumeIconName)
        .font(.system(size: 15, weight: .semibold))
        .frame(width: 26, height: 26)
    }
    .popover(isPresented: $showVolumePopover, arrowEdge: .bottom) {
      HStack(spacing: 12) {
        Button {
          session.toggleMute()
        } label: {
          Image(systemName: volumeIconName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)

        customVolumeSlider(width: 132)

        Text("\(Int(((session.isMuted ? 0 : session.volume) * 100).rounded()))%")
          .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(.white.opacity(0.85))
          .frame(width: 34, alignment: .trailing)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(TheaterTheme.surfaceElevated)
      .presentationCompactAdaptation(.popover)
    }
    #endif
  }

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

  // MARK: - Overlays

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
      .padding(.trailing, 24)
      .padding(.bottom, shouldShowChrome ? 136 : 36)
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
      .padding(.bottom, shouldShowChrome ? 132 : 40)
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
      .padding(.trailing, 24)
      .padding(.bottom, 136)
    }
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
      session.setVolume(session.volume + 0.05)
      return .handled
    case .downArrow:
      session.setVolume(session.volume - 0.05)
      return .handled
    case .escape:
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
      case "r":
        session.rotateClockwise()
        return .handled
      default:
        return .ignored
      }
    }
  }
}
