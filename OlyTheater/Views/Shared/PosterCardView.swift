import SwiftUI

struct PosterCardView: View {
  let item: MediaSummary
  var width: CGFloat = 156

  @State private var isHovering = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ZStack(alignment: .topTrailing) {
        RelayImageView(
          path: item.posterPath,
          size: .w342,
          placeholderSymbol: item.canonicalID.kind == .movie ? "film" : "tv"
        )
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.white.opacity(isHovering ? 0.35 : 0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(isHovering ? 0.45 : 0.22), radius: isHovering ? 12 : 6, y: 4)

        if let rating = item.voteAverage, rating > 0 {
          HStack(spacing: 3) {
            Image(systemName: "star.fill")
              .font(.system(size: 9))
              .foregroundStyle(.yellow)
            Text(String(format: "%.1f", rating))
              .font(.caption2.weight(.semibold).monospacedDigit())
              .foregroundStyle(.white)
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 3)
          .background(.black.opacity(0.68), in: Capsule())
          .padding(6)
        }
      }
      .scaleEffect(isHovering ? 1.025 : 1.0)
      .animation(.easeOut(duration: 0.16), value: isHovering)

      Text(item.title)
        .font(.callout.weight(.medium))
        .lineLimit(1)
        .foregroundStyle(.primary)

      HStack(spacing: 6) {
        if let year = item.releaseYear {
          Text(String(year))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Text(item.canonicalID.kind == .movie ? "Movie" : "TV")
          .font(.caption2.weight(.medium))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 5)
          .padding(.vertical, 1)
          .background(Color.secondary.opacity(0.14), in: Capsule())
      }
    }
    .frame(width: width, alignment: .leading)
    .onHover { hovering in
      isHovering = hovering
    }
  }
}
