import OlyPlaybackModel
import SwiftUI

/// 沉浸式影院播放界面（含播放内无缝切源菜单、浮动播控栏与外挂字幕渲染）
struct TheaterPlayerView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var session: TheaterPlaybackSession
  @State private var isScrubbing = false
  @State private var scrubTime: TimeInterval = 0
  @State private var showEpisodeDrawer = false
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds

  init(launchRequest: PlaybackLaunchRequest, container: AppContainer) {
    _session = State(initialValue: TheaterPlaybackSession(launchRequest: launchRequest, container: container))
  }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      TheaterVideoSurface(session: session)
        .ignoresSafeArea()

      if !session.activeSubtitleCues.isEmpty {
        subtitleOverlay
      }

      if session.state == .loading || session.isSwitchingSource {
        ProgressView(session.isSwitchingSource ? "Switching source..." : "Loading stream...")
          .tint(.white)
          .foregroundStyle(.white)
          .padding(18)
          .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }

      if let errorMessage = session.errorMessage {
        errorOverlay(message: errorMessage)
      }

      if let upNext = session.upNextEpisode {
        upNextOverlay(episode: upNext)
      }

      if session.isChromeVisible || session.state != .playing {
        chromeOverlay
          .transition(.opacity)
      }
    }
    .animation(.easeInOut(duration: 0.2), value: session.isChromeVisible)
    .focusable()
    .onKeyPress { press in
      handleKeyPress(press)
    }
    .sheet(isPresented: $showEpisodeDrawer) {
      episodeDrawerSheet
    }
    .task {
      await session.start()
    }
    .onDisappear {
      session.close()
    }
    #if os(macOS)
    .frame(minWidth: 900, minHeight: 540)
    #endif
  }

  private var chromeOverlay: some View {
    VStack {
      topBar
      Spacer()
      bottomControlBar
    }
    .padding(20)
  }

  private var topBar: some View {
    HStack(spacing: 12) {
      Button {
        session.close()
        dismiss()
      } label: {
        Label("Close", systemImage: "xmark")
          .labelStyle(.iconOnly)
          .padding(8)
          .background(.black.opacity(0.55), in: Circle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(.white)

      VStack(alignment: .leading, spacing: 2) {
        Text(session.displayTitle)
          .font(.headline)
          .foregroundStyle(.white)
          .lineLimit(1)
        HStack(spacing: 6) {
          Text(session.activeStream.sourceName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.white.opacity(0.18), in: Capsule())
          if let res = session.activeStream.resolutionBadge {
            Text(res)
              .font(.caption2.weight(.medium))
          }
          if let hdr = session.activeStream.hdrFormat {
            Text(hdr)
              .font(.caption2.weight(.medium))
          }
        }
        .foregroundStyle(.white.opacity(0.85))
      }

      Spacer()

      // 剧集选集抽屉按钮
      if !session.seasonEpisodes.isEmpty {
        Button {
          showEpisodeDrawer = true
        } label: {
          Label("Episodes", systemImage: "list.bullet.rectangle")
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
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
          Label("Switch Source", systemImage: "server.rack")
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
      }
    }
  }

  private var bottomControlBar: some View {
    VStack(spacing: 10) {
      HStack(spacing: 10) {
        Text(MediaMetadata.formatTime(isScrubbing ? scrubTime : session.currentTime))
          .font(.caption.monospacedDigit())
          .foregroundStyle(.white.opacity(0.9))
          .frame(width: 58, alignment: .trailing)

        Slider(
          value: Binding(
            get: { isScrubbing ? scrubTime : session.currentTime },
            set: { newValue in
              isScrubbing = true
              scrubTime = newValue
            }
          ),
          in: 0...max(session.duration, 1),
          onEditingChanged: { editing in
            if !editing {
              isScrubbing = false
              let target = scrubTime
              Task { await session.seek(to: target, precise: true) }
            }
          }
        )
        .tint(.white)

        Text(MediaMetadata.formatTime(session.duration))
          .font(.caption.monospacedDigit())
          .foregroundStyle(.white.opacity(0.9))
          .frame(width: 58, alignment: .leading)
      }

      HStack(spacing: 18) {
        Button {
          Task { await session.skip(by: -skipIntervalSeconds) }
        } label: {
          Image(systemName: "gobackward.10")
        }

        Button {
          session.togglePlayPause()
        } label: {
          Image(systemName: session.state == .playing ? "pause.fill" : "play.fill")
            .font(.title2)
        }

        Button {
          Task { await session.skip(by: skipIntervalSeconds) }
        } label: {
          Image(systemName: "goforward.10")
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
            .font(.caption.weight(.semibold).monospacedDigit())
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
          }
        }

        // 字幕菜单（内嵌 + Emby 外挂）
        if !session.embeddedSubtitleTracks.isEmpty || !session.externalSubtitles.isEmpty {
          Menu {
            Button("Off") {
              session.selectEmbeddedSubtitle(id: nil)
              Task { await session.selectExternalSubtitle(nil) }
            }
            if !session.embeddedSubtitleTracks.isEmpty {
              Section("Embedded") {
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
              Section("Server Subtitles") {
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
          }
        }

        Button {
          session.rotateClockwise()
        } label: {
          Image(systemName: "rotate.right")
        }

        Button {
          session.toggleMute()
        } label: {
          Image(systemName: session.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        }
      }
      .buttonStyle(.plain)
      .foregroundStyle(.white)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 14)
    .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
      }
      .padding(.bottom, session.isChromeVisible ? 110 : 36)
    }
    .allowsHitTesting(false)
  }

  private func errorOverlay(message: String) -> some View {
    VStack(spacing: 14) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.system(size: 32))
        .foregroundStyle(.yellow)
      Text("Playback Error")
        .font(.headline)
        .foregroundStyle(.white)
      Text(message)
        .font(.callout)
        .foregroundStyle(.white.opacity(0.8))
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
        .frame(maxWidth: 400)

      HStack(spacing: 10) {
        Button("Retry") {
          Task { await session.start() }
        }
        .buttonStyle(.borderedProminent)

        if let backup = session.backupStreams.first {
          Button("Switch to \(backup.sourceName)") {
            Task { await session.switchStream(to: backup) }
          }
          .buttonStyle(.bordered)
          .tint(.white)
        }
      }
    }
    .padding(24)
    .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private func upNextOverlay(episode: EpisodeDetail) -> some View {
    VStack {
      Spacer()
      HStack {
        Spacer()
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("UP NEXT")
              .font(.caption2.weight(.bold))
              .foregroundStyle(.white.opacity(0.75))
            Spacer()
            if let seconds = session.upNextCountdownSeconds {
              Text("\(seconds)s")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
            }
          }
          Text("S\(episode.seasonNumber)·E\(episode.episodeNumber) \(episode.name)")
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
          HStack(spacing: 8) {
            Button("Play Now") {
              Task { await session.switchEpisode(to: episode) }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button("Cancel") {
              session.cancelUpNext()
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)
          }
        }
        .padding(14)
        .frame(width: 280, alignment: .leading)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
      .padding(.trailing, 20)
      .padding(.bottom, 120)
    }
  }

  private var episodeDrawerSheet: some View {
    NavigationStack {
      List(session.seasonEpisodes) { ep in
        let isCurrent = ep.seasonNumber == session.currentSeasonNumber && ep.episodeNumber == session.currentEpisodeNumber
        Button {
          showEpisodeDrawer = false
          guard !isCurrent else { return }
          Task { await session.switchEpisode(to: ep) }
        } label: {
          HStack(spacing: 12) {
            Text("E\(ep.episodeNumber)")
              .font(.headline.monospacedDigit())
              .frame(width: 38, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
              Text(ep.name)
                .font(.body.weight(isCurrent ? .semibold : .regular))
              if let overview = ep.overview {
                Text(overview)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(2)
              }
            }
            Spacer()
            if isCurrent {
              Image(systemName: "play.fill")
                .foregroundStyle(Color.accentColor)
            }
          }
        }
        .buttonStyle(.plain)
      }
      .navigationTitle("Episodes")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { showEpisodeDrawer = false }
        }
      }
    }
    #if os(macOS)
    .frame(minWidth: 420, minHeight: 460)
    #endif
  }

  private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
    switch press.key {
    case .space:
      session.togglePlayPause()
      return .handled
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
