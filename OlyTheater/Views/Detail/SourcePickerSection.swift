import SwiftUI

/// 多播放源聚合选线组件（自适应亮/暗色玻璃卡片风格，服务于电影详情页与剧集选源弹窗）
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
      HStack(spacing: 10) {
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
      }

      if let snapshot {
        if !snapshot.sourceStates.isEmpty {
          sourceStatusStrip(snapshot.sourceStates)
        }

        if snapshot.streams.isEmpty {
          if snapshot.isFinished {
            HStack(spacing: 12) {
              Image(systemName: snapshot.sourceStates.isEmpty ? "server.rack" : "magnifyingglass")
                .font(.title3)
                .foregroundStyle(TheaterTheme.textTertiary)
              Text(
                snapshot.sourceStates.isEmpty
                  ? L10n.t("No enabled Emby sources. Add a server in Sources to start streaming.")
                  : L10n.format("No matching stream found across %lld enabled source(s).", snapshot.sourceStates.count)
              )
              .font(.callout)
              .foregroundStyle(TheaterTheme.textSecondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
          }
        } else {
          VStack(spacing: 10) {
            ForEach(Array(snapshot.streams.enumerated()), id: \.element.id) { index, stream in
              streamCard(stream, isTopPick: index == 0)
            }
          }
        }
      }
    }
  }

  private func sourceStatusStrip(_ states: [UUID: SourceQueryState]) -> some View {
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

  private func streamCard(_ stream: ResolvedStream, isTopPick: Bool) -> some View {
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

  @ViewBuilder
  private func statusDot(for state: SourceQueryState) -> some View {
    switch state {
    case .loading:
      Circle().fill(TheaterTheme.hdrAmber).frame(width: 7, height: 7)
    case .found:
      Circle().fill(TheaterTheme.successGreen).frame(width: 7, height: 7)
    case .notFound:
      Circle().fill(TheaterTheme.textTertiary).frame(width: 7, height: 7)
    case .unauthorized:
      Image(systemName: "lock.fill")
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.red)
    case .failed:
      Circle().fill(Color.red).frame(width: 7, height: 7)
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
