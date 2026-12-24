import OlyPlaybackModel
import SwiftUI

struct WatchlistView: View {
  @Environment(AppContainer.self) private var container
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var continueWatching: [WatchProgress] = []
  @State private var watchlist: [WatchlistEntry] = []

  private let columns = [GridItem(.adaptive(minimum: 156, maximum: 180), spacing: 18)]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 26) {
        if continueWatching.isEmpty && watchlist.isEmpty {
          ContentUnavailableView(
            "Watchlist & History",
            systemImage: "bookmark",
            description: Text("Add movies or TV shows to your Watchlist, or start watching from any Emby source to see unified cross-source progress here.")
          )
          .frame(maxWidth: .infinity, minHeight: 320)
        } else {
          if !continueWatching.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
              Text("Continue Watching")
                .font(.title3.weight(.semibold))
              VStack(spacing: 10) {
                ForEach(continueWatching) { item in
                  Button {
                    onSelectMedia(item.canonicalID)
                  } label: {
                    HStack(spacing: 12) {
                      Image(systemName: item.canonicalID.kind == .movie ? "film" : "tv")
                        .foregroundStyle(Color.accentColor)
                      VStack(alignment: .leading, spacing: 4) {
                        Text(progressTitle(for: item))
                          .font(.headline)
                        ProgressView(value: item.progressFraction)
                          .tint(Color.accentColor)
                        Text("\(MediaMetadata.formatTime(item.positionSeconds)) / \(MediaMetadata.formatTime(item.durationSeconds))")
                          .font(.caption.monospacedDigit())
                          .foregroundStyle(.secondary)
                      }
                      Spacer()
                      Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }

          if !watchlist.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
              Text("Saved Watchlist")
                .font(.title3.weight(.semibold))
              LazyVGrid(columns: columns, spacing: 20) {
                ForEach(watchlist) { entry in
                  Button {
                    onSelectMedia(entry.canonicalID)
                  } label: {
                    PosterCardView(
                      item: MediaSummary(
                        canonicalID: entry.canonicalID,
                        title: entry.titleSnapshot,
                        originalTitle: nil,
                        overview: nil,
                        posterPath: entry.posterPathSnapshot,
                        backdropPath: nil,
                        releaseDate: nil,
                        voteAverage: nil,
                        genreIDs: []
                      )
                    )
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }
        }
      }
      .padding(24)
    }
    .navigationTitle("Watchlist")
    .task {
      reload()
    }
  }

  private func reload() {
    continueWatching = (try? container.store.continueWatchingItems()) ?? []
    watchlist = (try? container.store.fetchWatchlistItems()) ?? []
  }

  private func progressTitle(for item: WatchProgress) -> String {
    if let s = item.seasonNumber, let e = item.episodeNumber {
      return "TV #\(item.canonicalID.tmdbID) · S\(s)·E\(e)"
    }
    return "Movie #\(item.canonicalID.tmdbID)"
  }
}
