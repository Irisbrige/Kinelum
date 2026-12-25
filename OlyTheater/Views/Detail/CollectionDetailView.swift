import SwiftUI

struct CollectionDetailView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.colorScheme) private var colorScheme
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let collectionID: Int
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var collection: CollectionDetail?
  @State private var watchedKeys: Set<String> = []
  @State private var isLoading = false
  @State private var errorMessage: String?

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

  private var sortedParts: [MediaSummary] {
    guard let parts = collection?.parts else { return [] }
    return parts.sorted { lhs, rhs in
      let l = lhs.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let r = rhs.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if l.isEmpty != r.isEmpty { return !l.isEmpty }
      if l != r { return l < r }
      return lhs.title < rhs.title
    }
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        if let collection {
          VStack(alignment: .leading, spacing: 26) {
            collectionHeader(collection)

            VStack(alignment: .leading, spacing: 16) {
              let parts = sortedParts
              let watchedCount = parts.filter { watchedKeys.contains($0.id) }.count
              CinemaSectionHeader(
                title: L10n.t("Movies"),
                subtitle: watchedCount > 0
                  ? L10n.format("%lld of %lld watched", watchedCount, parts.count)
                  : L10n.format("%lld films", parts.count)
              )

              LazyVGrid(columns: columns, spacing: 22) {
                ForEach(parts) { item in
                  let isWatched = watchedKeys.contains(item.id)
                  Button {
                    onSelectMedia(item.canonicalID)
                  } label: {
                    PosterCardView(
                      item: item,
                      width: cardWidth,
                      isPlayable: container.isMediaPlayable(item.canonicalID),
                      isWatched: isWatched
                    )
                  }
                  .buttonStyle(.plain)
                  .contextMenu {
                    Button {
                      onSelectMedia(item.canonicalID)
                    } label: {
                      Label(L10n.t("View Details"), systemImage: "info.circle")
                    }

                    Divider()

                    if isWatched {
                      Button {
                        toggleWatched(item, watched: false)
                      } label: {
                        Label(L10n.t("Mark as Unwatched"), systemImage: "eye.slash")
                      }
                    } else {
                      Button {
                        toggleWatched(item, watched: true)
                      } label: {
                        Label(L10n.t("Mark as Watched"), systemImage: "checkmark.circle")
                      }
                    }
                  }
                }
              }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, 36)
          }
        } else if isLoading {
          ProgressView(L10n.t("Loading collection..."))
            .foregroundStyle(TheaterTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 300)
        } else if let errorMessage {
          VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
              .font(.largeTitle)
              .foregroundStyle(TheaterTheme.hdrAmber)
            Text(errorMessage)
              .font(.callout)
              .foregroundStyle(TheaterTheme.textSecondary)
              .multilineTextAlignment(.center)
              .textSelection(.enabled)
            Button(L10n.t("Retry")) {
              Task { await loadCollection() }
            }
            .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
          }
          .frame(maxWidth: .infinity, minHeight: 280)
          .padding(24)
        }
      }
    }
    .navigationTitle(collection?.name ?? L10n.t("Collection"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: "\(collectionID)-\(appLanguageRaw)") {
      await loadCollection()
    }
    .onChange(of: container.watchDataRevision) { _, _ in
      refreshWatchedState()
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await loadCollection() }
    }
  }

  private func collectionHeader(_ collection: CollectionDetail) -> some View {
    let parts = sortedParts
    let watchedCount = parts.filter { watchedKeys.contains($0.id) }.count
    let bottomColor: Color = colorScheme == .dark ? TheaterTheme.canvasTop : .black.opacity(0.88)

    return ZStack(alignment: .bottomLeading) {
      RelayImageView(
        path: collection.backdropPath ?? collection.posterPath ?? parts.first?.backdropPath,
        size: .w1280,
        placeholderSymbol: "film.stack"
      )
      .frame(maxWidth: .infinity)
      .frame(height: 280)
      .clipped()

      LinearGradient(
        stops: [
          .init(color: .black.opacity(0.25), location: 0.0),
          .init(color: .black.opacity(0.55), location: 0.55),
          .init(color: bottomColor, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )

      HStack(alignment: .bottom, spacing: 20) {
        #if os(macOS)
        if let poster = collection.posterPath ?? parts.first?.posterPath {
          RelayImageView(path: poster, size: .w342, placeholderSymbol: "film.stack")
            .frame(width: 112, height: 168)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.55), radius: 14, y: 8)
        }
        #endif

        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            CinemaSpecBadge(text: L10n.t("Collection"), tint: TheaterTheme.cinemaGold)
            CinemaSpecBadge(text: L10n.format("%lld films", parts.count), tint: .white)
            if watchedCount > 0 {
              CinemaSpecBadge(
                text: L10n.format("%lld of %lld watched", watchedCount, parts.count),
                tint: TheaterTheme.successGreen
              )
            }
          }

          Text(collection.name)
            .font(.system(size: 28, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 6, y: 2)

          if let overview = collection.overview, !overview.isEmpty {
            Text(overview)
              .font(.system(size: 13.5))
              .lineSpacing(3)
              .foregroundStyle(.white.opacity(0.84))
              .lineLimit(3)
          }
        }

        Spacer(minLength: 0)
      }
      .padding(.horizontal, horizontalPadding)
      .padding(.bottom, 22)
    }
    .frame(height: 280)
  }

  private func loadCollection() async {
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    do {
      collection = try await container.catalogProvider.fetchCollectionDetail(collectionID: collectionID)
      refreshWatchedState()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func refreshWatchedState() {
    guard let parts = collection?.parts else {
      watchedKeys = []
      return
    }
    var keys = Set<String>()
    for part in parts {
      if (try? container.store.progress(for: part.canonicalID))?.isWatched == true {
        keys.insert(part.id)
      }
    }
    watchedKeys = keys
  }

  private func toggleWatched(_ item: MediaSummary, watched: Bool) {
    if watched {
      _ = try? container.store.markWatched(
        canonicalID: item.canonicalID,
        titleSnapshot: item.title,
        backdropPathSnapshot: item.backdropPath,
        posterPathSnapshot: item.posterPath
      )
    } else {
      try? container.store.markUnwatched(canonicalID: item.canonicalID)
    }
    refreshWatchedState()
    container.notifyWatchDataChanged()
  }
}
