import OlyPlaybackModel
import SwiftUI

/// 16:9 影院风继续观看卡片（带剧照、剩余时长与进度条）
struct ContinueWatchingCardView: View {
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let item: WatchProgress
  var width: CGFloat = 276

  @State private var isHovering = false

  var body: some View {
    let _ = appLanguageRaw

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

          // 精致细进度条 + 剩余时间（或剧集下一集 Up Next 徽标）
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
          .strokeBorder(
            isHovering ? TheaterTheme.borderStrong : TheaterTheme.borderSubtle,
            lineWidth: isHovering ? 1.2 : 0.8
          )
      )
      .shadow(color: TheaterTheme.shadowColor, radius: isHovering ? 14 : 8, y: 5)
      .scaleEffect(isHovering ? 1.02 : 1.0)
      .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isHovering)
    }
    .frame(width: width)
    .onHover { hovering in
      isHovering = hovering
    }
  }

  private var displayTitle: String {
    if let title = item.titleSnapshot, !title.isEmpty {
      return title
    }
    return item.canonicalID.kind == .movie
      ? L10n.format("Movie #%lld", item.canonicalID.tmdbID)
      : L10n.format("Series #%lld", item.canonicalID.tmdbID)
  }
}
