import KineModel
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 播放器通用浮层组件集合（字幕、OSD 反馈、加载、错误全量切源、跳过片头、自动连播下一集、iOS 手势 HUD）
enum TheaterPlayerOverlays {
  @ViewBuilder
  static func subtitleTextRun(
    text: String,
    style: SubtitleStyleConfiguration,
    scaleFactor: CGFloat = 1.0,
    opacityMultiplier: Double = 1.0
  ) -> some View {
    let scaledFont = style.fontFamily.swiftUIFont(
      size: max(style.fontSizePoints * Double(scaleFactor), 6),
      weight: style.fontWeight.swiftUIWeight
    )
    let scaledTracking = CGFloat(style.letterSpacing) * scaleFactor
    let scaledLineSpacing = CGFloat(style.lineSpacing) * scaleFactor
    let textFill = style.textColor.opacity(style.textOpacity * opacityMultiplier)

    Group {
      switch style.edgeStyle {
      case .none:
        Text(text)
          .font(scaledFont)
          .tracking(scaledTracking)
          .lineSpacing(scaledLineSpacing)
          .foregroundStyle(textFill)
          .multilineTextAlignment(style.horizontalAlignment.textAlignment)
      case .shadow:
        Text(text)
          .font(scaledFont)
          .tracking(scaledTracking)
          .lineSpacing(scaledLineSpacing)
          .foregroundStyle(textFill)
          .multilineTextAlignment(style.horizontalAlignment.textAlignment)
          .shadow(
            color: .black.opacity(style.backgroundOpacity < 0.15 ? 0.92 : 0.55),
            radius: (style.backgroundOpacity < 0.15 ? 4.0 : 2.5) * scaleFactor,
            y: 1.5 * scaleFactor
          )
      case .outline:
        let offset = max(1.0 * scaleFactor, 0.5)
        let outlineColor = Color.black.opacity(0.92)
        Text(text)
          .font(scaledFont)
          .tracking(scaledTracking)
          .lineSpacing(scaledLineSpacing)
          .foregroundStyle(textFill)
          .multilineTextAlignment(style.horizontalAlignment.textAlignment)
          .shadow(color: outlineColor, radius: 0.6 * scaleFactor, x: -offset, y: -offset)
          .shadow(color: outlineColor, radius: 0.6 * scaleFactor, x: offset, y: -offset)
          .shadow(color: outlineColor, radius: 0.6 * scaleFactor, x: -offset, y: offset)
          .shadow(color: outlineColor, radius: 0.6 * scaleFactor, x: offset, y: offset)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder
  static func subtitleCueView(
    text: String,
    style: SubtitleStyleConfiguration,
    scaleFactor: CGFloat = 1.0,
    opacityMultiplier: Double = 1.0
  ) -> some View {
    let scaledPadH = CGFloat(style.paddingHorizontal) * scaleFactor
    let scaledPadV = CGFloat(style.paddingVertical) * scaleFactor
    let scaledCorner = CGFloat(style.backgroundCornerRadius) * scaleFactor

    subtitleTextRun(
      text: text,
      style: style,
      scaleFactor: scaleFactor,
      opacityMultiplier: opacityMultiplier
    )
    .padding(.horizontal, scaledPadH)
    .padding(.vertical, scaledPadV)
    .background {
      if style.backgroundOpacity > 0.005 {
        RoundedRectangle(cornerRadius: scaledCorner, style: .continuous)
          .fill(style.backgroundColor.opacity(style.backgroundOpacity))
      }
    }
  }

  /// 将主、副字幕作为同一个整体排版容器渲染（单一背景框 + 统一垂直流式堆叠），
  /// 无论某一语言是否换行、换多少行，都会整体自适应增高，彻底杜绝重叠。
  @ViewBuilder
  static func unifiedSubtitleGroupView(
    primaryCues: [SubtitleCue],
    secondaryCues: [SubtitleCue],
    style: SubtitleStyleConfiguration,
    scaleFactor: CGFloat = 1.0
  ) -> some View {
    let scaledPadH = CGFloat(style.paddingHorizontal) * scaleFactor
    let scaledPadV = CGFloat(style.paddingVertical) * scaleFactor
    let scaledCorner = CGFloat(style.backgroundCornerRadius) * scaleFactor
    let scaledCueSpacing = max(CGFloat(style.cueSpacing), 2) * scaleFactor

    VStack(
      alignment: style.horizontalAlignment.stackAlignment,
      spacing: scaledCueSpacing
    ) {
      ForEach(primaryCues) { cue in
        subtitleTextRun(
          text: cue.text,
          style: style,
          scaleFactor: scaleFactor
        )
      }
      ForEach(secondaryCues) { cue in
        subtitleTextRun(
          text: cue.text,
          style: style,
          scaleFactor: scaleFactor * 0.80,
          opacityMultiplier: 0.90
        )
      }
    }
    .padding(.horizontal, scaledPadH)
    .padding(.vertical, scaledPadV)
    .background {
      if style.backgroundOpacity > 0.005 {
        RoundedRectangle(cornerRadius: scaledCorner, style: .continuous)
          .fill(style.backgroundColor.opacity(style.backgroundOpacity))
      }
    }
  }

  nonisolated struct SubtitleOverlayMetrics: Equatable, Sendable {
    let effectiveBottomPadding: CGFloat
    let verticalOffset: CGFloat
    let contentScale: CGFloat
  }

  /// 不同平台的字幕渲染缩放系数：
  /// - macOS: 1.0（逻辑字号 20pt 即为标准中号）
  /// - iPhone: 0.60（20pt 中号 ≈ 12pt，与小屏观影比例匹配，不再整体偏大）
  /// - iPad: 0.85
  nonisolated static func platformContentScale(isIOS: Bool, isPhone: Bool) -> CGFloat {
    guard isIOS else { return 1.0 }
    return isPhone ? 0.60 : 0.85
  }

  /// 计算字幕底部布局与缩放：
  /// - iOS 横屏忽略底部安全区（直接贴合屏幕底边计算百分比位置与留白，显示控制栏时仍避让进度条）
  /// - iOS 竖屏保留底部安全区
  /// - iOS（尤其是 iPhone）按屏幕尺寸比例缩放字幕与间距
  nonisolated static func subtitleOverlayMetrics(
    containerSize: CGSize,
    bottomSafeAreaInset: CGFloat,
    bottomOffsetPercent: Double,
    shouldShowChrome: Bool,
    isLandscapePhone: Bool,
    isIOS: Bool,
    isPhone: Bool = false
  ) -> SubtitleOverlayMetrics {
    let isLandscape = containerSize.width > containerSize.height
    let ignoredBottomInset: CGFloat = (isIOS && isLandscape) ? max(bottomSafeAreaInset, 0) : 0
    let referenceHeight = containerSize.height + ignoredBottomInset
    let userBottomPadding = referenceHeight * (bottomOffsetPercent / 100.0)
    let chromeClearance: CGFloat = shouldShowChrome
      ? (isLandscapePhone ? 46 : 56) + ignoredBottomInset
      : (isLandscapePhone ? 12 : 18)
    return SubtitleOverlayMetrics(
      effectiveBottomPadding: max(userBottomPadding, chromeClearance),
      verticalOffset: ignoredBottomInset,
      contentScale: platformContentScale(isIOS: isIOS, isPhone: isPhone)
    )
  }

  static func subtitleOverlay(
    cues: [SubtitleCue],
    secondaryCues: [SubtitleCue] = [],
    style: SubtitleStyleConfiguration,
    shouldShowChrome: Bool,
    isLandscapePhone: Bool
  ) -> some View {
    GeometryReader { geo in
      #if os(iOS)
      let isIOSPlatform = true
      let isPhoneDevice = UIDevice.current.userInterfaceIdiom == .phone
      #else
      let isIOSPlatform = false
      let isPhoneDevice = false
      #endif
      let metrics = subtitleOverlayMetrics(
        containerSize: geo.size,
        bottomSafeAreaInset: geo.safeAreaInsets.bottom,
        bottomOffsetPercent: style.bottomOffsetPercent,
        shouldShowChrome: shouldShowChrome,
        isLandscapePhone: isLandscapePhone,
        isIOS: isIOSPlatform,
        isPhone: isPhoneDevice
      )

      VStack {
        Spacer(minLength: 0)
        unifiedSubtitleGroupView(
          primaryCues: cues,
          secondaryCues: secondaryCues,
          style: style,
          scaleFactor: metrics.contentScale
        )
        .frame(maxWidth: .infinity, alignment: style.horizontalAlignment.frameAlignment)
        .padding(.horizontal, isPhoneDevice ? 20 : 28)
        .padding(.bottom, metrics.effectiveBottomPadding)
        .offset(y: metrics.verticalOffset)
        .animation(.easeOut(duration: 0.18), value: shouldShowChrome)
      }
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

  nonisolated static func formatSeekDelta(_ delta: TimeInterval) -> String {
    guard delta.isFinite else { return "00:00" }
    let rounded = Int(delta.rounded())
    if rounded == 0 { return "00:00" }
    let sign = rounded > 0 ? "+" : "-"
    return "\(sign)\(MediaMetadata.formatTime(TimeInterval(abs(rounded))))"
  }

  static func iosSeekGestureHUDOverlay(
    _ hud: IOSSeekGestureHUDState,
    isLandscapePhone: Bool,
    isNarrowPortrait: Bool
  ) -> some View {
    let roundedDelta = Int(hud.deltaSeconds.rounded())
    let iconName: String = if roundedDelta > 0 {
      "forward.fill"
    } else if roundedDelta < 0 {
      "backward.fill"
    } else {
      "arrow.left.and.right"
    }
    let deltaColor: Color = roundedDelta == 0 ? .white.opacity(0.75) : TheaterTheme.accentBlue
    let topOffset: CGFloat = isLandscapePhone ? 54 : (isNarrowPortrait ? 96 : 72)

    return VStack {
      VStack(spacing: 8) {
        HStack(spacing: 8) {
          Image(systemName: iconName)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 18)

          Text("\(MediaMetadata.formatTime(hud.targetTime)) / \(MediaMetadata.formatTime(hud.duration))")
            .font(.system(size: 13, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
            .foregroundStyle(.white.opacity(0.96))

          Text(formatSeekDelta(hud.deltaSeconds))
            .font(.system(size: 11.5, weight: .bold, design: TheaterTheme.fontDesign).monospacedDigit())
            .foregroundStyle(deltaColor)
        }

        GeometryReader { geo in
          let trackWidth = max(geo.size.width, 1)
          ZStack(alignment: .leading) {
            Capsule()
              .fill(Color.white.opacity(0.22))
              .frame(height: 4)
            Capsule()
              .fill(Color.white)
              .frame(width: trackWidth * hud.progress, height: 4)
            Capsule()
              .fill(Color.white.opacity(0.55))
              .frame(width: 2, height: 8)
              .offset(x: min(max(trackWidth * hud.startProgress - 1, 0), max(trackWidth - 2, 0)))
          }
          .frame(maxHeight: .infinity)
        }
        .frame(height: 10)
      }
      .frame(width: isNarrowPortrait ? 204 : 228)
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
      )
      .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
      .padding(.top, topOffset)

      Spacer()
    }
    .allowsHitTesting(false)
  }
  #endif
}
