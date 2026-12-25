import OlyPlaybackModel
import SwiftUI

/// 播放器通用浮层组件集合（字幕、OSD 反馈、加载、错误全量切源、跳过片头、自动连播下一集、iOS 手势 HUD）
enum TheaterPlayerOverlays {
  static func subtitleOverlay(
    cues: [SubtitleCue],
    fontSize: SubtitleFontSizeOption,
    backgroundOpacity: Double,
    shouldShowChrome: Bool,
    isLandscapePhone: Bool
  ) -> some View {
    VStack {
      Spacer()
      VStack(spacing: 4) {
        ForEach(cues) { cue in
          Text(cue.text)
            .font(.system(size: fontSize.pointSize, weight: .semibold, design: TheaterTheme.fontDesign))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(backgroundOpacity < 0.15 ? 0.95 : 0.45), radius: 3, y: 1)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(
              Color.black.opacity(backgroundOpacity),
              in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
      }
      .padding(.horizontal, 28)
      .padding(.bottom, shouldShowChrome ? (isLandscapePhone ? 42 : 48) : (isLandscapePhone ? 16 : 24))
      .animation(.easeOut(duration: 0.18), value: shouldShowChrome)
    }
    .allowsHitTesting(false)
  }

  static func osdOverlay(
    message: TheaterOSDMessage,
    isLandscapePhone: Bool,
    isNarrowPortrait: Bool
  ) -> some View {
    let topOffset: CGFloat = isLandscapePhone ? 54 : (isNarrowPortrait ? 96 : 66)
    return VStack {
      HStack(spacing: 8) {
        Image(systemName: message.systemImage)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(.white)
        Text(message.text)
          .font(.system(size: 13, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
          .foregroundStyle(.white.opacity(0.95))
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 9)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
      .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
      .padding(.top, topOffset)
      Spacer()
    }
    .allowsHitTesting(false)
  }

  static func loadingOverlay(isSwitchingSource: Bool) -> some View {
    VStack(spacing: 10) {
      ProgressView()
        .tint(.white)
        .controlSize(.regular)
      Text(isSwitchingSource ? L10n.t("Switching source...") : L10n.t("Preparing Direct Play..."))
        .font(.system(size: 13, weight: .semibold, design: TheaterTheme.fontDesign))
        .foregroundStyle(.white.opacity(0.9))
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 16)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8))
  }

  static func errorOverlay(
    message: String,
    session: TheaterPlaybackSession
  ) -> some View {
    let backups = Array(session.backupStreams.prefix(3))
    return VStack(spacing: 14) {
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
        .frame(maxWidth: 420)

      Button(L10n.t("Retry")) {
        Task { await session.start() }
      }
      .buttonStyle(CinemaPrimaryButtonStyle(compact: true, onBackdrop: true))

      if !backups.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text(L10n.t("Alternative Sources"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.65))

          ForEach(backups) { backup in
            let spec = [backup.resolutionBadge, backup.hdrFormat, backup.videoCodec]
              .compactMap { $0 }
              .joined(separator: " · ")
            Button {
              Task { await session.switchStream(to: backup) }
            } label: {
              HStack(spacing: 8) {
                Image(systemName: "server.rack")
                  .font(.caption.weight(.semibold))
                Text(backup.sourceName)
                  .font(.system(size: 12.5, weight: .semibold, design: TheaterTheme.fontDesign))
                if !spec.isEmpty {
                  Text(spec)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.right")
                  .font(.caption2.weight(.bold))
              }
              .foregroundStyle(.white)
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
              .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
              )
            }
            .buttonStyle(.plain)
          }
        }
        .frame(maxWidth: 340)
        .padding(.top, 2)
      }
    }
    .padding(24)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.9))
  }

  static func skipIntroOverlay(
    chromeHorizontalPadding: CGFloat,
    shouldShowChrome: Bool,
    isLandscapePhone: Bool,
    onSkip: @escaping () -> Void
  ) -> some View {
    VStack {
      Spacer()
      HStack {
        Spacer()
        Button(action: onSkip) {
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

  static func upNextOverlay(
    episode: EpisodeDetail,
    countdownSeconds: Int?,
    chromeHorizontalPadding: CGFloat,
    shouldShowChrome: Bool,
    isLandscapePhone: Bool,
    onPlayNow: @escaping () -> Void,
    onCancel: @escaping () -> Void
  ) -> some View {
    VStack {
      Spacer()
      HStack {
        Spacer()
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            CinemaSpecBadge(text: L10n.t("UP NEXT"), tint: Color(red: 0.45, green: 0.72, blue: 1.0))
            Spacer()
            if let seconds = countdownSeconds {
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
                .font(.system(size: 13.5, weight: .bold, design: TheaterTheme.fontDesign))
                .foregroundStyle(.white)
                .lineLimit(2)
            }
          }

          HStack(spacing: 8) {
            Button(L10n.t("Play Now"), action: onPlayNow)
              .buttonStyle(CinemaPrimaryButtonStyle(compact: true, onBackdrop: true))

            Button(L10n.t("Cancel"), action: onCancel)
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

  #if os(iOS)
  static func iosVerticalGestureHUDOverlay(
    _ hud: IOSVerticalGestureHUDState,
    isLandscapePhone: Bool,
    isNarrowPortrait: Bool
  ) -> some View {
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
          .font(.system(size: 12, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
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
}
