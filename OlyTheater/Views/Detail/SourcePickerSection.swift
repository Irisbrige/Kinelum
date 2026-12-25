import SwiftUI

/// 多播放源聚合选线组件（macOS 采用「静谧画廊」无框发丝线列表，悬停渐显编码详情；iOS 保留紧凑玻璃卡片）
struct SourcePickerSection: View {
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let snapshot: SourceResolutionSnapshot?
  let sourceNames: [UUID: String]
  let preferredSourceID: UUID?
  let onPlayStream: (ResolvedStream) -> Void
  let onTogglePreferredSource: (UUID) -> Void
  let onRefresh: () -> Void
  var onReauthenticateSource: ((UUID) -> Void)? = nil

  var body: some View {
    let _ = appLanguageRaw

    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        #if os(macOS)
        Text(L10n.t("Available Sources"))
          .font(.system(size: 18.5, weight: .medium))
          .tracking(-0.2)
          .foregroundStyle(TheaterTheme.textPrimary)

        if let snapshot, !snapshot.isFinished {
          ProgressView()
            .controlSize(.small)
        } else if let snapshot, !snapshot.streams.isEmpty {
          Text("\(snapshot.streams.count)")
            .font(.system(size: 12.5, weight: .regular).monospacedDigit())
            .foregroundStyle(TheaterTheme.textTertiary)
        }

        Spacer()

        Button {
          onRefresh()
        } label: {
          Image(systemName: "arrow.clockwise")
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(TheaterTheme.textTertiary)
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.t("Refresh"))
        #else
        Text(L10n.t("Available Sources"))
          .font(.system(size: 19, weight: .bold, design: .rounded))
          .foregroundStyle(TheaterTheme.textPrimary)

        if let snapshot, !snapshot.isFinished {
          ProgressView()
            .controlSize(.small)
        } else if let snapshot, !snapshot.streams.isEmpty {
          let badgeKey = snapshot.streams.count == 1 ? "%lld STREAM" : "%lld STREAMS"
          CinemaSpecBadge(text: L10n.format(badgeKey, snapshot.streams.count), tint: TheaterTheme.successGreen)
        }

        Spacer()

        Button {
          onRefresh()
        } label: {
          Label(L10n.t("Refresh"), systemImage: "arrow.clockwise")
            .labelStyle(.iconOnly)
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))
        #endif
      }

      if let snapshot {
        #if os(macOS)
        if shouldShowMacStatusStrip(snapshot) {
          macSourceStatusStrip(snapshot.sourceStates)
        }
        #else
        if !snapshot.sourceStates.isEmpty {
          iosSourceStatusStrip(snapshot.sourceStates)
        }
        #endif

        if snapshot.streams.isEmpty {
          if snapshot.isFinished {
            HStack(spacing: 12) {
              Image(systemName: snapshot.sourceStates.isEmpty ? "server.rack" : "magnifyingglass")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(TheaterTheme.textTertiary)
              Text(
                snapshot.sourceStates.isEmpty
                  ? L10n.t("No enabled Emby sources. Add a server in Sources to start streaming.")
                  : L10n.format("No matching stream found across %lld enabled source(s).", snapshot.sourceStates.count)
              )
              .font(.system(size: 13))
              .foregroundStyle(TheaterTheme.textSecondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .gallerySculptedSurface(cornerRadius: 14)
          }
        } else {
          #if os(macOS)
          VStack(spacing: 0) {
            ForEach(Array(snapshot.streams.enumerated()), id: \.element.id) { index, stream in
              MacCuratedStreamRow(
                stream: stream,
                isTopPick: index == 0,
                isPreferred: preferredSourceID == stream.sourceID,
                showsBottomDivider: index < snapshot.streams.count - 1,
                onPlay: { onPlayStream(stream) },
                onTogglePin: { onTogglePreferredSource(stream.sourceID) }
              )
            }
          }
          #else
          VStack(spacing: 10) {
            ForEach(Array(snapshot.streams.enumerated()), id: \.element.id) { index, stream in
              iosStreamCard(stream, isTopPick: index == 0)
            }
          }
          #endif
        }
      }
    }
  }

  #if os(macOS)
  /// 仅在检索进行中、或有源认证失效/离线时展示状态条；所有在线源解析完毕后保持画廊洁净
  private func shouldShowMacStatusStrip(_ snapshot: SourceResolutionSnapshot) -> Bool {
    guard !snapshot.sourceStates.isEmpty else { return false }
    if !snapshot.isFinished { return true }
    return snapshot.sourceStates.values.contains { state in
      switch state {
      case .unauthorized, .failed:
        true
      case .loading, .found, .notFound:
        false
      }
    }
  }

  private func macSourceStatusStrip(_ states: [UUID: SourceQueryState]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 14) {
        ForEach(Array(states.keys).sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
          let name = sourceNames[id] ?? L10n.t("Sources")
          let state = states[id] ?? .loading
          if state == .unauthorized, let onReauthenticateSource {
            Button {
              onReauthenticateSource(id)
            } label: {
              HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text(statusText(name: name, state: state))
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(.red)
                Text(L10n.t("Re-Login"))
                  .font(.system(size: 11.5, weight: .medium))
                  .foregroundStyle(.red)
                  .underline()
              }
            }
            .buttonStyle(.plain)
          } else {
            HStack(spacing: 6) {
              statusDot(for: state)
              Text(statusText(name: name, state: state))
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(TheaterTheme.textTertiary)
            }
          }
        }
      }
      .padding(.vertical, 2)
    }
  }
  #endif

  #if !os(macOS)
  private func iosSourceStatusStrip(_ states: [UUID: SourceQueryState]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Array(states.keys).sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
          let name = sourceNames[id] ?? L10n.t("Sources")
          let state = states[id] ?? .loading
          if state == .unauthorized, let onReauthenticateSource {
            Button {
              onReauthenticateSource(id)
            } label: {
              HStack(spacing: 6) {
                statusDot(for: state)
                Text(statusText(name: name, state: state))
                  .font(.system(size: 11, weight: .semibold, design: .rounded))
                  .foregroundStyle(.red)
                Text(L10n.t("Re-Login"))
                  .font(.system(size: 10.5, weight: .bold, design: .rounded))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(Color.red.opacity(0.85), in: Capsule())
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Color.red.opacity(0.12), in: Capsule())
              .overlay(Capsule().strokeBorder(Color.red.opacity(0.4), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
          } else {
            HStack(spacing: 6) {
              statusDot(for: state)
              Text(statusText(name: name, state: state))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary.opacity(0.84))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(TheaterTheme.surfaceCard, in: Capsule())
            .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.7))
          }
        }
      }
    }
  }

  private func iosStreamCard(_ stream: ResolvedStream, isTopPick: Bool) -> some View {
    let isPreferred = preferredSourceID == stream.sourceID
    return HStack(spacing: 14) {
      Button {
        onPlayStream(stream)
      } label: {
        HStack(spacing: 14) {
          ZStack {
            Circle()
              .fill(isTopPick ? theaterAccent : theaterAccent.opacity(0.16))
              .frame(width: 40, height: 40)
            Image(systemName: "play.fill")
              .font(.system(size: 15, weight: .bold))
              .foregroundStyle(isTopPick ? Color.white : theaterAccent)
              .offset(x: 1)
          }

          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
              CinemaSpecBadge(text: stream.sourceName, tint: theaterAccent)

              if let res = stream.resolutionBadge {
                CinemaSpecBadge(text: res, tint: res == "4K" ? TheaterTheme.cinemaGold : TheaterTheme.textSecondary)
              }
              if let hdr = stream.hdrFormat {
                let tint: Color = hdr.contains("Dolby") ? TheaterTheme.dolbyPurple : TheaterTheme.hdrAmber
                CinemaSpecBadge(text: hdr, tint: tint)
              }
              if let codec = stream.videoCodec {
                CinemaSpecBadge(text: codec, tint: TheaterTheme.textSecondary)
              }
              if let container = stream.container {
                CinemaSpecBadge(text: container, tint: TheaterTheme.textSecondary)
              }
            }

            HStack(spacing: 10) {
              Text(stream.displayLabel)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
                .lineLimit(1)

              if let audio = stream.audioSummary {
                Text(audio)
                  .font(.caption)
                  .foregroundStyle(TheaterTheme.textSecondary)
                  .lineLimit(1)
              }

              if let size = stream.fileSizeBytes, size > 0 {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(TheaterTheme.textTertiary)
              }

              if let ms = stream.latencyMs {
                Text("\(ms) ms")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(TheaterTheme.successGreen)
              }
            }
          }

          Spacer()
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Button {
        onTogglePreferredSource(stream.sourceID)
      } label: {
        Image(systemName: isPreferred ? "pin.fill" : "pin")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(isPreferred ? TheaterTheme.cinemaGold : TheaterTheme.textTertiary)
          .padding(8)
          .background(
            Circle()
              .fill(isPreferred ? TheaterTheme.cinemaGold.opacity(0.18) : TheaterTheme.surfacePlaceholder)
          )
      }
      .buttonStyle(.plain)
      .help(isPreferred ? L10n.t("Unpin preferred source") : L10n.t("Pin as preferred source for this title"))
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(isTopPick ? TheaterTheme.surfaceCardHover : TheaterTheme.surfaceCard)
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(
              isTopPick ? theaterAccent.opacity(0.45) : TheaterTheme.borderSubtle,
              lineWidth: isTopPick ? 1.1 : 0.8
            )
        )
    )
  }
  #endif

  @ViewBuilder
  private func statusDot(for state: SourceQueryState) -> some View {
    switch state {
    case .loading:
      Circle().fill(TheaterTheme.hdrAmber).frame(width: 6, height: 6)
    case .found:
      Circle().fill(TheaterTheme.successGreen).frame(width: 6, height: 6)
    case .notFound:
      Circle().fill(TheaterTheme.textTertiary).frame(width: 6, height: 6)
    case .unauthorized:
      Image(systemName: "lock.fill")
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.red)
    case .failed:
      Circle().fill(Color.red).frame(width: 6, height: 6)
    }
  }

  private func statusText(name: String, state: SourceQueryState) -> String {
    switch state {
    case .loading: L10n.format("%@ · searching", name)
    case let .found(count): L10n.format("%@ · %lld found", name, count)
    case .notFound: L10n.format("%@ · not found", name)
    case .unauthorized: L10n.format("%@ · auth expired", name)
    case .failed: L10n.format("%@ · offline", name)
    }
  }
}

#if os(macOS)
/// 「静谧画廊」无框发丝线播放源行：默认仅呈服务器名与优雅画质摘要，悬停柔和展开编码与版本名
private struct MacCuratedStreamRow: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  let stream: ResolvedStream
  let isTopPick: Bool
  let isPreferred: Bool
  let showsBottomDivider: Bool
  let onPlay: () -> Void
  let onTogglePin: () -> Void

  @State private var isHovered = false

  private var humanSummaryLine: String {
    var parts: [String] = []
    if let res = stream.resolutionBadge { parts.append(res) }
    if let hdr = stream.hdrFormat { parts.append(hdr) }
    if let audio = stream.audioSummary, !audio.isEmpty { parts.append(audio) }
    if let size = stream.fileSizeBytes, size > 0 {
      parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
    }
    return parts.isEmpty ? stream.displayLabel : parts.joined(separator: " · ")
  }

  private var technicalDetailLine: String {
    var parts: [String] = []
    if !stream.displayLabel.isEmpty { parts.append(stream.displayLabel) }
    if let codec = stream.videoCodec { parts.append(codec) }
    if let container = stream.container { parts.append(container) }
    if let bitRate = stream.bitRate, bitRate > 0 {
      let mbps = Double(bitRate) / 1_000_000.0
      parts.append(String(format: "%.1f Mbps", mbps))
    }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Button(action: onPlay) {
          HStack(spacing: 14) {
            ZStack {
              Circle()
                .fill(
                  isTopPick
                    ? (colorScheme == .dark ? Color.white.opacity(0.94) : TheaterTheme.textPrimary)
                    : TheaterTheme.surfacePlaceholder
                )
                .frame(width: 34, height: 34)
              Image(systemName: "play.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(
                  isTopPick
                    ? (colorScheme == .dark ? Color.black : Color.white)
                    : TheaterTheme.textPrimary
                )
                .offset(x: 1)
            }

            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 8) {
                Text(stream.sourceName)
                  .font(.system(size: 14, weight: .medium))
                  .foregroundStyle(TheaterTheme.textPrimary)

                if isTopPick {
                  Text(L10n.t("Recommended"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theaterAccent)
                }
              }

              Text(humanSummaryLine)
                .font(.system(size: 12.5, weight: .regular).monospacedDigit())
                .foregroundStyle(TheaterTheme.textSecondary)
                .lineLimit(1)

              if isHovered && !technicalDetailLine.isEmpty && technicalDetailLine != humanSummaryLine {
                Text(technicalDetailLine)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(TheaterTheme.textTertiary)
                  .lineLimit(1)
                  .transition(.opacity)
              }
            }

            Spacer(minLength: 12)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if let ms = stream.latencyMs {
          Text("\(ms) ms")
            .font(.system(size: 11.5, weight: .regular).monospacedDigit())
            .foregroundStyle(TheaterTheme.textTertiary)
        }

        Button(action: onTogglePin) {
          Image(systemName: isPreferred ? "pin.fill" : "pin")
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(isPreferred ? theaterAccent : TheaterTheme.textTertiary)
            .frame(width: 28, height: 28)
            .background(
              Circle()
                .fill(isPreferred ? theaterAccent.opacity(0.12) : .clear)
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isPreferred ? L10n.t("Unpin preferred source") : L10n.t("Pin as preferred source for this title"))
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 13)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(isHovered ? TheaterTheme.surfaceCardHover : .clear)
      )
      .animation(.easeOut(duration: 0.16), value: isHovered)

      if showsBottomDivider && !isHovered {
        GalleryHairline()
          .padding(.horizontal, 14)
      }
    }
    .padding(.horizontal, -14)
    .onHover { isHovered = $0 }
  }
}

/// 详情页 Hero 双段式雕塑播放按钮弹出菜单内容（一键切换线路，无需向下翻滚）
struct MacHeroSourcePopoverView: View {
  @Environment(\.theaterAccent) private var theaterAccent
  let streams: [ResolvedStream]
  let preferredSourceID: UUID?
  let onPlayStream: (ResolvedStream) -> Void
  let onTogglePreferredSource: (UUID) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(L10n.t("Switch Source"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(TheaterTheme.textTertiary)
        Spacer()
        Text("\(streams.count)")
          .font(.system(size: 11, weight: .regular).monospacedDigit())
          .foregroundStyle(TheaterTheme.textTertiary)
      }
      .padding(.horizontal, 10)
      .padding(.top, 6)
      .padding(.bottom, 4)

      ScrollView {
        VStack(spacing: 2) {
          ForEach(Array(streams.enumerated()), id: \.element.id) { index, stream in
            popoverRow(stream, isTopPick: index == 0)
          }
        }
      }
      .frame(maxHeight: 280)
    }
    .padding(8)
    .frame(width: 370)
  }

  private func popoverRow(_ stream: ResolvedStream, isTopPick: Bool) -> some View {
    let isPreferred = preferredSourceID == stream.sourceID
    let summary = [
      stream.resolutionBadge,
      stream.hdrFormat,
      stream.audioSummary,
      stream.fileSizeBytes.flatMap { $0 > 0 ? ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) : nil },
    ]
    .compactMap { $0 }
    .filter { !$0.isEmpty }
    .joined(separator: " · ")

    return HStack(spacing: 10) {
      Button {
        onPlayStream(stream)
      } label: {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(stream.sourceName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TheaterTheme.textPrimary)
              if isTopPick {
                Text(L10n.t("Recommended"))
                  .font(.system(size: 10.5, weight: .medium))
                  .foregroundStyle(theaterAccent)
              }
            }
            Text(summary.isEmpty ? stream.displayLabel : summary)
              .font(.system(size: 11.5).monospacedDigit())
              .foregroundStyle(TheaterTheme.textSecondary)
              .lineLimit(1)
          }
          Spacer(minLength: 6)
          if let ms = stream.latencyMs {
            Text("\(ms) ms")
              .font(.system(size: 11).monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Button {
        onTogglePreferredSource(stream.sourceID)
      } label: {
        Image(systemName: isPreferred ? "pin.fill" : "pin")
          .font(.system(size: 11.5))
          .foregroundStyle(isPreferred ? theaterAccent : TheaterTheme.textTertiary)
          .padding(6)
      }
      .buttonStyle(.plain)
    }
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(isTopPick ? TheaterTheme.surfacePlaceholder : .clear)
    )
  }
}
#endif
