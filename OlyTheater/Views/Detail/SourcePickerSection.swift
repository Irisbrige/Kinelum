import SwiftUI

/// 多播放源聚合选线组件（影院玻璃卡片风格，同时服务于电影详情页与剧集单集选源弹窗）
struct SourcePickerSection: View {
  let snapshot: SourceResolutionSnapshot?
  let sourceNames: [UUID: String]
  let preferredSourceID: UUID?
  let onPlayStream: (ResolvedStream) -> Void
  let onTogglePreferredSource: (UUID) -> Void
  let onRefresh: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        Text("Available Sources")
          .font(.system(size: 19, weight: .bold, design: .rounded))
          .foregroundStyle(.white)

        if let snapshot, !snapshot.isFinished {
          ProgressView()
            .controlSize(.small)
            .tint(.white)
        } else if let snapshot, !snapshot.streams.isEmpty {
          CinemaSpecBadge(text: "\(snapshot.streams.count) STREAM\(snapshot.streams.count == 1 ? "" : "S")", tint: TheaterTheme.successGreen)
        }

        Spacer()

        Button {
          onRefresh()
        } label: {
          Label("Refresh", systemImage: "arrow.clockwise")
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
                .foregroundStyle(.white.opacity(0.45))
              Text(
                snapshot.sourceStates.isEmpty
                  ? "No enabled Emby sources. Add a server in Sources to start streaming."
                  : "No matching stream found across \(snapshot.sourceStates.count) enabled source(s)."
              )
              .font(.callout)
              .foregroundStyle(.white.opacity(0.65))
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
          let name = sourceNames[id] ?? "Source"
          let state = states[id] ?? .loading
          HStack(spacing: 6) {
            statusDot(for: state)
            Text(statusText(name: name, state: state))
              .font(.system(size: 11, weight: .medium, design: .rounded))
              .foregroundStyle(.white.opacity(0.82))
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(TheaterTheme.surfaceCard, in: Capsule())
          .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.7))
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
              .fill(isTopPick ? Color.white : TheaterTheme.accentBlue.opacity(0.22))
              .frame(width: 40, height: 40)
            Image(systemName: "play.fill")
              .font(.system(size: 15, weight: .bold))
              .foregroundStyle(isTopPick ? Color.black : TheaterTheme.accentBlue)
              .offset(x: 1)
          }

          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
              CinemaSpecBadge(text: stream.sourceName, tint: TheaterTheme.accentBlue)

              if let res = stream.resolutionBadge {
                CinemaSpecBadge(text: res, tint: res == "4K" ? TheaterTheme.cinemaGold : .white)
              }
              if let hdr = stream.hdrFormat {
                let tint: Color = hdr.contains("Dolby") ? TheaterTheme.dolbyPurple : TheaterTheme.hdrAmber
                CinemaSpecBadge(text: hdr, tint: tint)
              }
              if let codec = stream.videoCodec {
                CinemaSpecBadge(text: codec, tint: .white)
              }
              if let container = stream.container {
                CinemaSpecBadge(text: container, tint: .white)
              }
            }

            HStack(spacing: 10) {
              Text(stream.displayLabel)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)

              if let audio = stream.audioSummary {
                Text(audio)
                  .font(.caption)
                  .foregroundStyle(.white.opacity(0.62))
                  .lineLimit(1)
              }

              if let size = stream.fileSizeBytes, size > 0 {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.white.opacity(0.58))
              }

              if let ms = stream.latencyMs {
                Text("\(ms) ms")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(TheaterTheme.successGreen.opacity(0.9))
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
          .foregroundStyle(isPreferred ? TheaterTheme.cinemaGold : .white.opacity(0.55))
          .padding(8)
          .background(
            Circle()
              .fill(isPreferred ? TheaterTheme.cinemaGold.opacity(0.18) : Color.white.opacity(0.06))
          )
      }
      .buttonStyle(.plain)
      .help(isPreferred ? "Unpin preferred source" : "Pin as preferred source for this title")
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(isTopPick ? TheaterTheme.surfaceCardHover : TheaterTheme.surfaceCard)
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(
              isTopPick ? TheaterTheme.accentBlue.opacity(0.45) : TheaterTheme.borderSubtle,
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
      Circle().fill(Color.white.opacity(0.35)).frame(width: 7, height: 7)
    case .failed:
      Circle().fill(Color.red).frame(width: 7, height: 7)
    }
  }

  private func statusText(name: String, state: SourceQueryState) -> String {
    switch state {
    case .loading: "\(name) · searching"
    case let .found(count): "\(name) · \(count) found"
    case .notFound: "\(name) · not found"
    case .failed: "\(name) · offline"
    }
  }
}
