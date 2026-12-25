import OlyPlaybackModel
import SwiftUI

/// 16:9 影院续播卡片（macOS 采用纯净无字剧照 + 底部极细进度丝线 + 下方静谧双行标题）
struct ContinueWatchingCardView: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let item: WatchProgress
  var width: CGFloat = 310

  @State private var isHovering = false

  var body: some View {
    let _ = appLanguageRaw

    #if os(macOS)
    macGalleryContinueCard
    #else
    iosContinueCard
    #endif
  }

  #if os(macOS)
  private var macGalleryContinueCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      ZStack(alignment: .bottomLeading) {
        RelayImageView(
          path: item.backdropPathSnapshot ?? item.posterPathSnapshot,
          size: .w780,
          placeholderSymbol: item.canonicalID.kind == .movie ? "film" : "tv"
        )
        .frame(width: width, height: width * 9 / 16)
        .brightness(isHovering ? 0.03 : 0)

        if !item.isUpNextPlaceholder {
          GeometryReader { geo in
            ZStack(alignment: .leading) {
              Rectangle()
                .fill(Color.white.opacity(0.22))
              Rectangle()
                .fill(Color.white.opacity(0.94))
                .frame(width: max(geo.size.width * item.progressFraction, 4))
            }
          }
          .frame(height: 2.5)
        }
      }
      .frame(width: width, height: width * 9 / 16)
      .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .strokeBorder(
            colorScheme == .dark
              ? Color.white.opacity(isHovering ? 0.22 : 0.08)
              : Color.black.opacity(isHovering ? 0.10 : 0.045),
            lineWidth: 0.6
          )
      )
      .shadow(
        color: isHovering ? TheaterTheme.hoverShadowColor : TheaterTheme.shadowColor,
        radius: isHovering ? 20 : 12,
        y: isHovering ? 10 : 6
      )
      .offset(y: isHovering ? -3 : 0)
      .animation(.easeOut(duration: 0.24), value: isHovering)

      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(displayTitle)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
          .lineLimit(1)

        Spacer(minLength: 8)

        Text(macSubtitleText)
          .font(.system(size: 11.5, weight: .regular).monospacedDigit())
          .foregroundStyle(TheaterTheme.textTertiary)
          .lineLimit(1)
      }
      .padding(.horizontal, 2)
    }
    .frame(width: width, alignment: .leading)
    .contentShape(Rectangle())
    .onHover { hovering in
      isHovering = hovering
    }
  }

  private var macSubtitleText: String {
    var parts: [String] = []
    if let s = item.seasonNumber, let e = item.episodeNumber {
      parts.append("S\(s) · E\(e)")
    }
    if item.isUpNextPlaceholder {
      parts.append(L10n.t("UP NEXT"))
    } else if item.remainingSeconds > 0 {
      parts.append(L10n.format("%@ left", MediaMetadata.formatTime(item.remainingSeconds)))
    }
    return parts.joined(separator: " · ")
  }
  #endif

  #if !os(macOS)
  private var iosContinueCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      ZStack(alignment: .bottomLeading) {
        RelayImageView(
          path: item.backdropPathSnapshot ?? item.posterPathSnapshot,
          size: .w780,
          placeholderSymbol: item.canonicalID.kind == .movie ? "film" : "tv"
        )
        .frame(width: width, height: width * 9 / 16)

        LinearGradient(
          colors: [.clear, .black.opacity(0.30), .black.opacity(0.88)],
          startPoint: .top,
          endPoint: .bottom
        )

        VStack(alignment: .leading, spacing: 8) {
          Spacer()

          HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
              if let s = item.seasonNumber, let e = item.episodeNumber {
                Text("S\(s) · E\(e)" + (item.episodeTitleSnapshot.map { "  \($0)" } ?? ""))
                  .font(.system(size: 11, weight: .semibold, design: .rounded))
                  .foregroundStyle(Color(red: 0.45, green: 0.72, blue: 1.0))
                  .lineLimit(1)
              }
              Text(displayTitle)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            Image(systemName: "play.fill")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(.black)
              .padding(8)
              .background(Color.white.opacity(0.95), in: Circle())
          }

          if item.isUpNextPlaceholder {
            HStack(spacing: 6) {
              CinemaSpecBadge(text: L10n.t("UP NEXT"), tint: theaterAccent)
              Spacer()
              if item.durationSeconds > 0 {
                Text(MediaMetadata.formatTime(item.durationSeconds))
                  .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                  .foregroundStyle(.white.opacity(0.76))
              }
            }
          } else {
            VStack(alignment: .leading, spacing: 4) {
              GeometryReader { geo in
                ZStack(alignment: .leading) {
                  Capsule()
                    .fill(Color.white.opacity(0.24))
                  Capsule()
                    .fill(theaterAccent)
                    .frame(width: max(geo.size.width * item.progressFraction, 4))
                }
              }
              .frame(height: 3.5)

              HStack {
                Text(L10n.format("%@ left", MediaMetadata.formatTime(item.remainingSeconds)))
                  .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                  .foregroundStyle(.white.opacity(0.76))
                Spacer()
                Text("\(Int((item.progressFraction * 100).rounded()))%")
                  .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                  .foregroundStyle(.white.opacity(0.76))
              }
            }
          }
        }
        .padding(12)
      }
      .frame(width: width, height: width * 9 / 16)
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8)
      )
      .shadow(color: TheaterTheme.shadowColor, radius: 8, y: 5)
    }
    .frame(width: width)
  }
  #endif

  private var displayTitle: String {
    if let title = item.titleSnapshot, !title.isEmpty {
      return title
    }
    return item.canonicalID.kind == .movie
      ? L10n.format("Movie #%lld", item.canonicalID.tmdbID)
      : L10n.format("Series #%lld", item.canonicalID.tmdbID)
  }
}
