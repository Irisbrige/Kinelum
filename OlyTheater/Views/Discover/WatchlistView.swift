import OlyPlaybackModel
import SwiftUI

struct WatchlistView: View {
  @Environment(AppContainer.self) private var container
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var continueWatching: [WatchProgress] = []
  @State private var watchlist: [WatchlistEntry] = []

  private var cardWidth: CGFloat {
    #if os(iOS)
    112
    #else
    160
    #endif
  }

  private var columns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 158, maximum: 184), spacing: 20)]
    #endif
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    28
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 28) {
          if continueWatching.isEmpty && watchlist.isEmpty {
            VStack(spacing: 14) {
              Image(systemName: "bookmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(TheaterTheme.cinemaGold.opacity(0.88))
              Text(L10n.t("Your Cinema Watchlist"))
                .font(.title3.weight(.bold))
                .foregroundStyle(TheaterTheme.textPrimary)
              Text(L10n.t("Bookmark movies or TV shows, or start watching from any Emby server to track unified cross-source progress here."))
                .font(.callout)
                .foregroundStyle(TheaterTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
            }
            .frame(maxWidth: .infinity, minHeight: 360)
          } else {
            if !continueWatching.isEmpty {
              VStack(alignment: .leading, spacing: 14) {
                CinemaSectionHeader(
                  title: L10n.t("Continue Watching"),
                  subtitle: L10n.format("%lld in progress", continueWatching.count)
                )
                .padding(.horizontal, horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                  LazyHStack(spacing: 16) {
                    ForEach(continueWatching) { item in
                      Button {
                        onSelectMedia(item.canonicalID)
                      } label: {
                        ContinueWatchingCardView(item: item, width: continueCardWidth)
                      }
                      .buttonStyle(.plain)
                    }
                  }
                  .padding(.horizontal, horizontalPadding)
                  .padding(.vertical, 4)
                }
              }
            }

            if !watchlist.isEmpty {
              VStack(alignment: .leading, spacing: 14) {
                CinemaSectionHeader(
                  title: L10n.t("Saved Watchlist"),
                  subtitle: L10n.format("%lld titles", watchlist.count)
                )
                LazyVGrid(columns: columns, spacing: 22) {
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
                        ),
                        width: cardWidth
                      )
                    }
                    .buttonStyle(.plain)
                  }
                }
              }
              .padding(.horizontal, horizontalPadding)
            }
          }
        }
        .padding(.vertical, 20)
      }
      .refreshable {
        await reload()
      }
    }
    .navigationTitle(L10n.t("Watchlist"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task {
      await reload()
    }
  }

  private var continueCardWidth: CGFloat {
    #if os(iOS)
    248
    #else
    286
    #endif
  }

  private func reload() async {
    continueWatching = await container.loadMergedContinueWatching(limit: 20)
    watchlist = (try? container.store.fetchWatchlistItems()) ?? []
  }
}
