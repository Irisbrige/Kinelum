import SwiftUI

/// 多播放源聚合选线组件（同时服务于电影详情页与剧集单集选源弹窗）
struct SourcePickerSection: View {
  let snapshot: SourceResolutionSnapshot?
  let sourceNames: [UUID: String]
  let preferredSourceID: UUID?
  let onPlayStream: (ResolvedStream) -> Void
  let onTogglePreferredSource: (UUID) -> Void
  let onRefresh: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Playback Sources")
          .font(.title3.weight(.semibold))

        if let snapshot, !snapshot.isFinished {
          ProgressView()
            .controlSize(.small)
        }

        Spacer()

        if let snapshot, let best = snapshot.streams.first {
          Button {
            onPlayStream(best)
          } label: {
            Label("Play Best (\(best.sourceName))", systemImage: "play.fill")
          }
          .buttonStyle(.borderedProminent)
        }

        Button {
          onRefresh()
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
      }

      if let snapshot {
        if !snapshot.sourceStates.isEmpty {
          sourceStatusStrip(snapshot.sourceStates)
        }

        if snapshot.streams.isEmpty {
          if snapshot.isFinished {
            HStack(spacing: 10) {
              Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
              Text(
                snapshot.sourceStates.isEmpty
                  ? "No enabled Emby sources. Add a server in Sources to stream."
                  : "No matching stream found across \(snapshot.sourceStates.count) enabled source(s)."
              )
              .font(.callout)
              .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          }
        } else {
          VStack(spacing: 8) {
            ForEach(snapshot.streams) { stream in
              streamRow(stream)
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
          HStack(spacing: 5) {
            statusDot(for: state)
            Text(statusText(name: name, state: state))
              .font(.caption2)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Color.secondary.opacity(0.12), in: Capsule())
        }
      }
    }
  }

  private func streamRow(_ stream: ResolvedStream) -> some View {
    let isPreferred = preferredSourceID == stream.sourceID
    return HStack(spacing: 12) {
      Button {
        onPlayStream(stream)
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "play.circle.fill")
            .font(.title2)
            .foregroundStyle(Color.accentColor)

          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              Text(stream.sourceName)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.18), in: Capsule())

              if let res = stream.resolutionBadge {
                specBadge(res, tint: .blue)
              }
              if let hdr = stream.hdrFormat {
                specBadge(hdr, tint: .purple)
              }
              if let codec = stream.videoCodec {
                specBadge(codec, tint: .gray)
              }
              if let container = stream.container {
                specBadge(container, tint: .gray)
              }
            }

            HStack(spacing: 10) {
              Text(stream.displayLabel)
                .font(.callout.weight(.medium))
                .lineLimit(1)
              if let audio = stream.audioSummary {
                Text(audio)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              if let size = stream.fileSizeBytes, size > 0 {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
              if let ms = stream.latencyMs {
                Text("\(ms) ms")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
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
          .foregroundStyle(isPreferred ? .orange : .secondary)
      }
      .buttonStyle(.borderless)
      .help(isPreferred ? "Unpin preferred source" : "Pin as preferred source for this title")
    }
    .padding(12)
    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  private func specBadge(_ text: String, tint: Color) -> some View {
    Text(text)
      .font(.caption2.weight(.semibold))
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(tint.opacity(0.16), in: Capsule())
  }

  @ViewBuilder
  private func statusDot(for state: SourceQueryState) -> some View {
    switch state {
    case .loading:
      Circle().fill(.yellow).frame(width: 6, height: 6)
    case .found:
      Circle().fill(.green).frame(width: 6, height: 6)
    case .notFound:
      Circle().fill(.gray).frame(width: 6, height: 6)
    case .failed:
      Circle().fill(.red).frame(width: 6, height: 6)
    }
  }

  private func statusText(name: String, state: SourceQueryState) -> String {
    switch state {
    case .loading: "\(name): searching..."
    case let .found(count): "\(name): \(count) stream\(count == 1 ? "" : "s")"
    case .notFound: "\(name): not found"
    case .failed: "\(name): offline/error"
    }
  }
}
