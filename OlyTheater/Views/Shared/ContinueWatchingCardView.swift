import OlyPlaybackModel
import SwiftUI

/// 16:9 影院风继续观看卡片（带剧照、剩余时长与进度条）
struct ContinueWatchingCardView: View {
  let item: WatchProgress
  var width: CGFloat = 276

  @State private var isHovering = false

  var body: some View {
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
                  .foregroundStyle(TheaterTheme.accentBlue)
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

          // 精致细进度条 + 剩余时间
          VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Capsule()
                  .fill(Color.white.opacity(0.24))
                Capsule()
                  .fill(TheaterTheme.accentBlue)
                  .frame(width: max(geo.size.width * item.progressFraction, 4))
              }
            }
            .frame(height: 3.5)

            HStack {
              Text("\(MediaMetadata.formatTime(item.remainingSeconds)) left")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.72))
              Spacer()
              Text("\(Int((item.progressFraction * 100).rounded()))%")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.72))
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
            isHovering ? Color.white.opacity(0.4) : TheaterTheme.borderSubtle,
            lineWidth: isHovering ? 1.2 : 0.8
          )
      )
      .shadow(color: .black.opacity(isHovering ? 0.55 : 0.30), radius: isHovering ? 14 : 8, y: 5)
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
      ? "Movie #\(item.canonicalID.tmdbID)"
      : "Series #\(item.canonicalID.tmdbID)"
  }
}
