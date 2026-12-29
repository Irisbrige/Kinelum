import KineModel
import SwiftUI

/// 浮动视频信息 HUD（独立于控制栏显隐，实时查看解码与流媒体参数）
struct TheaterVideoInfoHUD: View {
  @Environment(\.theaterAccent) private var theaterAccent
  let session: TheaterPlaybackSession
  let isNarrowPortrait: Bool
  let isLandscapePhone: Bool
  let chromeHorizontalPadding: CGFloat
  let chromeTopPadding: CGFloat
  let chromeBottomPadding: CGFloat
  let onClose: () -> Void

  var body: some View {
    let card = VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "info.circle.fill")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(theaterAccent)

        Text(L10n.t("Video Info"))
          .font(.system(size: 13.5, weight: .bold, design: TheaterTheme.fontDesign))
          .foregroundStyle(.white)

        Spacer(minLength: 8)

        Button {
          onClose()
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
      .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .onTapGesture {}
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
    container.ignoresSafeArea(edges: .top)
    #else
    container
    #endif
  }

  private func videoInfoRow(label: String, value: String, accent: Color? = nil) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(label)
        .font(.system(size: 11.5, weight: .medium, design: TheaterTheme.fontDesign))
        .foregroundStyle(.white.opacity(0.58))
        .lineLimit(1)

      Spacer(minLength: 8)

      Text(value)
        .font(.system(size: 11.5, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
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
}
