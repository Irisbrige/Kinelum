import SwiftUI

struct PosterCardView: View {
  @Environment(\.colorScheme) private var colorScheme
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let item: MediaSummary
  var width: CGFloat = 176
  var isPlayable: Bool = false
  var isWatched: Bool = false

  @State private var isHovering = false

  var body: some View {
    let _ = appLanguageRaw

    #if os(macOS)
    macGalleryPosterCard
    #else
    iosPosterCard
    #endif
  }

  #if os(macOS)
  /// 「静谧画廊」零干扰纯粹电影海报：画面无四角角标、无厚边框、无黑罩遮挡
  private var macGalleryPosterCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      RelayImageView(
        path: item.posterPath,
        size: .w342,
        placeholderSymbol: item.canonicalID.kind == .movie ? "film" : "tv"
      )
      .frame(width: width, height: width * 1.5)
      .brightness(isHovering ? 0.03 : 0)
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
        radius: isHovering ? 22 : 12,
        y: isHovering ? 12 : 6
      )
      .offset(y: isHovering ? -4 : 0)
      .animation(.easeOut(duration: 0.24), value: isHovering)

      VStack(alignment: .leading, spacing: 3) {
        Text(item.title)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
          .lineLimit(1)

        HStack(spacing: 5) {
          if isPlayable {
            Circle()
              .fill(TheaterTheme.successGreen)
              .frame(width: 5, height: 5)
          }

          if let year = item.releaseYear {
            Text(String(year))
              .font(.system(size: 11.5, weight: .regular).monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
          }

          if item.releaseYear != nil, let rating = item.voteAverage, rating > 0 {
            Text("·")
              .font(.system(size: 11.5))
              .foregroundStyle(TheaterTheme.textTertiary)
          }

          if let rating = item.voteAverage, rating > 0 {
            Text("★ \(String(format: "%.1f", rating))")
              .font(.system(size: 11.5, weight: .regular).monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
          }

          Spacer(minLength: 0)

          if isWatched {
            Image(systemName: "checkmark")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(TheaterTheme.successGreen.opacity(0.85))
          }
        }
      }
      .padding(.horizontal, 1)
    }
    .frame(width: width, alignment: .leading)
    .contentShape(Rectangle())
    .onHover { hovering in
      isHovering = hovering
    }
  }
  #endif

  #if !os(macOS)
  private var iosPosterCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      ZStack(alignment: .bottomLeading) {
        RelayImageView(
          path: item.posterPath,
          size: .w342,
          placeholderSymbol: item.canonicalID.kind == .movie ? "film" : "tv"
        )
        .frame(width: width, height: width * 1.5)

        LinearGradient(
          colors: [.clear, .clear, .black.opacity(0.65)],
          startPoint: .top,
          endPoint: .bottom
        )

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
          .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8)
      )
      .shadow(color: TheaterTheme.shadowColor, radius: 8, y: 4)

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
  }
  #endif
}
