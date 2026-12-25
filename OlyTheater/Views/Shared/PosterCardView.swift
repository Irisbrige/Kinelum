import SwiftUI

struct PosterCardView: View {
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let item: MediaSummary
  var width: CGFloat = 158
  var isPlayable: Bool = false
  var isWatched: Bool = false

  @State private var isHovering = false

  var body: some View {
    let _ = appLanguageRaw

    VStack(alignment: .leading, spacing: 8) {
      ZStack(alignment: .bottomLeading) {
        RelayImageView(
          path: item.posterPath,
          size: .w342,
          placeholderSymbol: item.canonicalID.kind == .movie ? "film" : "tv"
        )
        .frame(width: width, height: width * 1.5)

        // 底部微弱渐隐，衬托微徽标
        LinearGradient(
          colors: [.clear, .clear, .black.opacity(0.65)],
          startPoint: .top,
          endPoint: .bottom
        )

        // 顶部角标行：左上轻量可播角标 + 右上评分徽标
        VStack {
          HStack {
            if isPlayable {
              HStack(spacing: 3) {
                Circle()
                  .fill(TheaterTheme.successGreen)
                  .frame(width: 6, height: 6)
                Text(L10n.t("Playable"))
                  .font(.system(size: 9.5, weight: .bold, design: .rounded))
                  .foregroundStyle(.white)
              }
              .padding(.horizontal, 6.5)
              .padding(.vertical, 3)
              .background(.black.opacity(0.62), in: Capsule())
              .overlay(Capsule().strokeBorder(TheaterTheme.successGreen.opacity(0.55), lineWidth: 0.7))
              .padding(7)
            }
            Spacer()
            if let rating = item.voteAverage, rating > 0 {
              HStack(spacing: 3) {
                Image(systemName: "star.fill")
                  .font(.system(size: 8.5, weight: .bold))
                  .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.32))
                Text(String(format: "%.1f", rating))
                  .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                  .foregroundStyle(.white)
              }
              .padding(.horizontal, 6.5)
              .padding(.vertical, 3)
              .background(.black.opacity(0.55), in: Capsule())
              .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
              .padding(7)
            }
          }
          Spacer()
        }

        // macOS 悬停中心播放提示
        #if os(macOS)
        if isHovering {
          ZStack {
            Color.black.opacity(0.25)
            Image(systemName: "play.fill")
              .font(.system(size: 20, weight: .bold))
              .foregroundStyle(.white)
              .padding(14)
              .background(.black.opacity(0.55), in: Circle())
              .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
          }
          .transition(.opacity)
        }
        #endif

        // 底部角标行：左下角类型小徽标 + 右下角已看标记
        HStack(spacing: 4) {
          Text(item.canonicalID.kind == .movie ? L10n.t("MOVIE") : L10n.t("SERIES"))
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .tracking(0.5)
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(.black.opacity(0.58), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))

          Spacer(minLength: 4)

          if isWatched {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 13, weight: .bold))
              .foregroundStyle(TheaterTheme.successGreen)
              .padding(2)
              .background(.black.opacity(0.62), in: Circle())
          }
        }
        .padding(7)
      }
      .frame(width: width, height: width * 1.5)
      .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .strokeBorder(
            isHovering ? TheaterTheme.borderStrong : TheaterTheme.borderSubtle,
            lineWidth: isHovering ? 1.2 : 0.8
          )
      )
      .shadow(color: TheaterTheme.shadowColor, radius: isHovering ? 16 : 8, y: isHovering ? 8 : 4)
      .scaleEffect(isHovering ? 1.03 : 1.0)
      .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isHovering)

      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
          .font(.system(size: 13.5, weight: .semibold, design: .rounded))
          .foregroundStyle(TheaterTheme.textPrimary)
          .lineLimit(1)

        if let year = item.releaseYear {
          Text(String(year))
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(TheaterTheme.textTertiary)
        }
      }
    }
    .frame(width: width, alignment: .leading)
    .onHover { hovering in
      isHovering = hovering
    }
  }
}
