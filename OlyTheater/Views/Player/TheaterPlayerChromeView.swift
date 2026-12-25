import OlyPlaybackModel
import SwiftUI

/// 播放器顶栏与底栏控制层（自适应 macOS / iOS 横竖屏布局，中下部留空给字幕）
struct TheaterPlayerChromeView: View {
  @Environment(\.theaterAccent) private var theaterAccent
  let session: TheaterPlaybackSession
  @Binding var isScrubbing: Bool
  @Binding var scrubTime: TimeInterval
  @Binding var showEpisodeSidebar: Bool
  @Binding var showVideoInfo: Bool
  let isNarrowPortrait: Bool
  let isLandscapePhone: Bool
  let isShowingCenterOverlay: Bool
  let chromeHorizontalPadding: CGFloat
  let chromeTopPadding: CGFloat
  let chromeBottomPadding: CGFloat
  let episodeSidebarWidth: CGFloat
  let skipIntervalSeconds: Double
  let onImportSubtitle: () -> Void
  let onDismiss: () -> Void
  #if os(macOS)
  let isMacFullScreen: Bool
  @Binding var isDraggingVolume: Bool
  @State private var isHoveringVolumeControl = false
  #endif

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

  #if os(macOS)
  private var volumeIconName: String {
    if session.isMuted || session.volume <= 0.001 { return "speaker.slash.fill" }
    if session.volume < 0.34 { return "speaker.wave.1.fill" }
    if session.volume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }
  #endif

  var body: some View {
    ZStack {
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
      TheaterTimelineScrubber(
        session: session,
        isScrubbing: $isScrubbing,
        scrubTime: $scrubTime
      )
    }
    .padding(.horizontal, chromeHorizontalPadding)
    .padding(.top, chromeTopPadding)
    .padding(.bottom, chromeBottomPadding)
    .padding(.trailing, showEpisodeSidebar ? episodeSidebarWidth + 10 : 0)

    #if os(macOS)
    stack.ignoresSafeArea(edges: .top)
    #else
    stack
    #endif
  }

  private var topBar: some View {
    HStack(alignment: .center, spacing: 8) {
      #if os(macOS)
      if !isMacFullScreen {
        Spacer()
          .frame(width: 68)
      }
      #else
      Button {
        onDismiss()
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
          .font(.system(size: isNarrowPortrait ? 13.5 : 14.5, weight: .bold, design: TheaterTheme.fontDesign))
          .foregroundStyle(.white)
          .shadow(color: .black.opacity(0.65), radius: 4, y: 1)
          .lineLimit(1)

        if let speed = session.networkDownloadBytesPerSecond {
          HStack(spacing: 3.5) {
            Image(systemName: "arrow.down")
              .font(.system(size: 9, weight: .bold))
            Text(MediaMetadata.formatTransferSpeed(speed))
              .font(.system(size: 11, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
          }
          .foregroundStyle(.white.opacity(0.78))
          .shadow(color: .black.opacity(0.8), radius: 3, y: 1)
        }
      }
      .layoutPriority(1)

      Spacer(minLength: 8)

      #if os(macOS)
      Color.clear
        .frame(width: 34, height: 34)
      #else
      if session.isPictureInPictureSupported {
        Button {
          session.togglePictureInPicture()
        } label: {
          Image(systemName: session.isPictureInPictureActive ? "pip.exit" : "pip.enter")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(session.isPictureInPictureActive ? theaterAccent : .white)
            .frame(width: 34, height: 34)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.t("Picture in Picture"))
      }

      iosTopRightMenu
      #endif
    }
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }
  }

  #if os(iOS)
  private var iosTopRightMenu: some View {
    Menu {
      if !session.seasonEpisodes.isEmpty || !session.availableSeasons.isEmpty {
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
        session.rotateClockwise()
      } label: {
        Label(
          session.rotation == .degrees0 ? L10n.t("Rotate Clockwise 90°") : session.rotation.localizedLabel,
          systemImage: "rotate.right"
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
        Task { await session.captureScreenshot(copyToClipboard: false) }
      } label: {
        Label(L10n.t("Capture Screenshot"), systemImage: "camera")
      }

      Button {
        Task { await session.captureScreenshot(copyToClipboard: true) }
      } label: {
        Label(L10n.t("Copy Screenshot"), systemImage: "doc.on.clipboard")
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

  /// 右下角紧凑胶囊：倍速、音轨、字幕（含本地导入与时间偏移）、PiP（macOS）、音量/静音
  private var bottomRightControls: some View {
    HStack(spacing: isNarrowPortrait ? 10 : 12) {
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
          .font(.system(size: 11.5, weight: .bold, design: TheaterTheme.fontDesign).monospacedDigit())
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Color.white.opacity(0.14), in: Capsule())
      }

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

      subtitleMenu

      #if os(macOS)
      if session.isPictureInPictureSupported {
        Button {
          session.togglePictureInPicture()
        } label: {
          Image(systemName: session.isPictureInPictureActive ? "pip.exit" : "pip.enter")
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(session.isPictureInPictureActive ? theaterAccent : .white)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
        }
        .help(L10n.t("Picture in Picture"))
      }
      #endif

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

  private var subtitleMenu: some View {
    Menu {
      Button {
        session.disableSubtitles(persistPreference: true)
      } label: {
        if !session.hasAnyActiveSubtitle {
          Label(L10n.t("Off"), systemImage: "checkmark")
        } else {
          Text(L10n.t("Off"))
        }
      }

      if !session.embeddedSubtitleTracks.isEmpty {
        Section(L10n.t("Embedded")) {
          ForEach(session.embeddedSubtitleTracks) { track in
            Button {
              session.selectEmbeddedSubtitle(id: track.id)
            } label: {
              if session.isSubtitleVisible && session.selectedEmbeddedSubtitleTrackID == track.id {
                Label(track.title, systemImage: "checkmark")
              } else {
                Text(track.title)
              }
            }
          }
        }
      }

      if !session.serverSubtitles.isEmpty {
        Section(L10n.t("Server Subtitles")) {
          ForEach(session.serverSubtitles) { sub in
            Button {
              Task { await session.selectExternalSubtitle(sub) }
            } label: {
              if session.isSubtitleVisible && session.selectedExternalSubtitleID == sub.id {
                Label(sub.title, systemImage: "checkmark")
              } else {
                Text(sub.title)
              }
            }
          }
        }
      }

      if !session.localSubtitles.isEmpty {
        Section(L10n.t("Local Subtitles")) {
          ForEach(session.localSubtitles) { sub in
            Button {
              Task { await session.selectExternalSubtitle(sub) }
            } label: {
              if session.isSubtitleVisible && session.selectedExternalSubtitleID == sub.id {
                Label(sub.title, systemImage: "checkmark")
              } else {
                Text(sub.title)
              }
            }
          }
        }
      }

      Divider()

      Button {
        onImportSubtitle()
      } label: {
        Label(L10n.t("Load External Subtitle…"), systemImage: "doc.badge.plus")
      }

      if session.isExternalSubtitleSelected {
        Section(L10n.t("Subtitle Timing")) {
          Button(L10n.t("Earlier (-0.1s)")) {
            session.adjustSubtitleOffset(by: -0.1)
          }
          Button(L10n.t("Later (+0.1s)")) {
            session.adjustSubtitleOffset(by: 0.1)
          }
          if abs(session.subtitleOffsetSeconds) >= 0.05 {
            Button(L10n.t("Reset Subtitle Offset")) {
              session.resetSubtitleOffset()
            }
          }
        }
      }
    } label: {
      Image(systemName: session.hasAnyActiveSubtitle ? "captions.bubble.fill" : "captions.bubble")
        .font(.system(size: 14.5, weight: .semibold))
        .foregroundStyle(session.hasAnyActiveSubtitle ? theaterAccent : .white)
        .frame(width: 26, height: 26)
        .contentShape(Rectangle())
    }
  }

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
        .font(.system(size: 10.5, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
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
}
