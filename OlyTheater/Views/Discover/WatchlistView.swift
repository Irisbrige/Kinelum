import OlyPlaybackModel
import SwiftUI

struct WatchlistView: View {
  private enum LibraryTab: String, CaseIterable, Identifiable {
    case watchlist
    case favorites
    case history

    var id: String { rawValue }

    var title: String {
      switch self {
      case .watchlist: L10n.t("Watchlist")
      case .favorites: L10n.t("Favorites")
      case .history: L10n.t("History")
      }
    }

    var systemImage: String {
      switch self {
      case .watchlist: "bookmark"
      case .favorites: "heart"
      case .history: "clock.arrow.circlepath"
      }
    }
  }

  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #endif
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var selectedTab: LibraryTab = .watchlist
  @State private var continueWatching: [WatchProgress] = []
  @State private var watchlist: [WatchlistEntry] = []
  @State private var favorites: [WatchlistEntry] = []
  @State private var watchHistory: [WatchProgress] = []
  @State private var quickPlayAlertMessage: String?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif

  private var cardWidth: CGFloat {
    #if os(iOS)
    112
    #else
    178
    #endif
  }

  private var columns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 176, maximum: 204), spacing: 24)]
    #endif
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    36
    #endif
  }

  private var continueCardWidth: CGFloat {
    #if os(iOS)
    248
    #else
    316
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 30) {
          #if os(macOS)
          MacGalleryPageHeader(title: L10n.t("Watchlist")) {
            HStack(spacing: 18) {
              ForEach(LibraryTab.allCases) { tab in
                GalleryTextTabButton(
                  title: tab.title,
                  count: countForTab(tab),
                  isActive: selectedTab == tab
                ) {
                  withAnimation(.easeInOut(duration: 0.16)) {
                    selectedTab = tab
                  }
                }
              }
            }
            .padding(.trailing, 40)
          }
          .padding(.horizontal, horizontalPadding)
          #endif

          if !continueWatching.isEmpty {
            continueWatchingSection
          }

          #if !os(macOS)
          iosTabSelectorBar
            .padding(.horizontal, horizontalPadding)
          #endif

          switch selectedTab {
          case .watchlist:
            entryGridSection(
              entries: watchlist,
              emptyIcon: "bookmark",
              emptyTitle: L10n.t("No Saved Watchlist Titles"),
              emptyDescription: L10n.t("Bookmark movies or TV shows to build your watchlist."),
              isFavoriteTab: false
            )
          case .favorites:
            entryGridSection(
              entries: favorites,
              emptyIcon: "heart",
              emptyTitle: L10n.t("No Favorite Titles Yet"),
              emptyDescription: L10n.t("Tap the heart button on any title to keep your favorites here."),
              isFavoriteTab: true
            )
          case .history:
            historySection
          }
        }
        #if os(macOS)
        .padding(.top, 26)
        .padding(.bottom, 48)
        #else
        .padding(.vertical, 20)
        #endif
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
    .onChange(of: container.watchDataRevision) { _, _ in
      Task { await reload() }
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await reload() }
    }
    .alert(L10n.t("Unable to Start Playback"), isPresented: Binding(
      get: { quickPlayAlertMessage != nil },
      set: { if !$0 { quickPlayAlertMessage = nil } }
    )) {
      Button(L10n.t("OK"), role: .cancel) { quickPlayAlertMessage = nil }
    } message: {
      if let quickPlayAlertMessage {
        Text(quickPlayAlertMessage)
      }
    }
    #if os(iOS)
    .fullScreenCover(item: $activePlayback) { request in
      TheaterPlayerView(launchRequest: request, container: container)
        .environment(container)
        .preferredColorScheme(.dark)
    }
    #endif
  }

  // MARK: - Sections

  private var continueWatchingSection: some View {
    VStack(alignment: .leading, spacing: 16) {
      #if os(macOS)
      CinemaSectionHeader(title: L10n.t("Continue Watching"))
        .padding(.horizontal, horizontalPadding)
      #else
      CinemaSectionHeader(
        title: L10n.t("Continue Watching"),
        subtitle: L10n.format("%lld in progress", continueWatching.count)
      )
      .padding(.horizontal, horizontalPadding)
      #endif

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 22) {
          ForEach(continueWatching) { item in
            Button {
              onSelectMedia(item.canonicalID)
            } label: {
              ContinueWatchingCardView(item: item, width: continueCardWidth)
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button {
                Task { await quickPlayContinueItem(item) }
              } label: {
                Label(L10n.t("Play Best Source"), systemImage: "play.fill")
              }

              Button {
                onSelectMedia(item.canonicalID)
              } label: {
                Label(L10n.t("View Details"), systemImage: "info.circle")
              }

              Divider()

              Button {
                container.markContinueWatchingItemWatched(item)
              } label: {
                Label(L10n.t("Mark as Watched"), systemImage: "checkmark.circle")
              }

              Button(role: .destructive) {
                container.removeFromContinueWatching(item)
              } label: {
                Label(L10n.t("Remove from Continue Watching"), systemImage: "eye.slash")
              }
            }
          }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 6)
      }
    }
  }

  #if !os(macOS)
  private var iosTabSelectorBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(LibraryTab.allCases) { tab in
          let isSelected = selectedTab == tab
          let count = countForTab(tab)
          Button {
            withAnimation(.easeInOut(duration: 0.16)) {
              selectedTab = tab
            }
          } label: {
            HStack(spacing: 6) {
              Image(systemName: tab.systemImage)
                .font(.system(size: 11.5, weight: .semibold))
              Text(tab.title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
              if count > 0 {
                Text("\(count)")
                  .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                  .opacity(isSelected ? 0.92 : 0.68)
              }
            }
            .foregroundStyle(isSelected ? .white : TheaterTheme.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(isSelected ? theaterAccent : .clear, in: Capsule())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(3)
      .background(TheaterTheme.surfaceCard, in: Capsule())
      .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
    }
  }
  #endif

  private func countForTab(_ tab: LibraryTab) -> Int {
    switch tab {
    case .watchlist: watchlist.count
    case .favorites: favorites.count
    case .history: watchHistory.count
    }
  }

  @ViewBuilder
  private func entryGridSection(
    entries: [WatchlistEntry],
    emptyIcon: String,
    emptyTitle: String,
    emptyDescription: String,
    isFavoriteTab: Bool
  ) -> some View {
    if entries.isEmpty {
      VStack(spacing: 10) {
        Image(systemName: emptyIcon)
          .font(.system(size: 30, weight: .ultraLight))
          .foregroundStyle(TheaterTheme.textTertiary)
        Text(emptyTitle)
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(emptyDescription)
          .font(.system(size: 13))
          .foregroundStyle(TheaterTheme.textSecondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 360)
      }
      .frame(maxWidth: .infinity, minHeight: 260)
      .padding(.horizontal, horizontalPadding)
    } else {
      LazyVGrid(columns: columns, spacing: 28) {
        ForEach(entries) { entry in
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
              width: cardWidth,
              isPlayable: container.isMediaPlayable(entry.canonicalID)
            )
          }
          .buttonStyle(.plain)
          .contextMenu {
            Button {
              Task { await quickPlayMedia(entry.canonicalID) }
            } label: {
              Label(L10n.t("Play Best Source"), systemImage: "play.fill")
            }

            Button {
              onSelectMedia(entry.canonicalID)
            } label: {
              Label(L10n.t("View Details"), systemImage: "info.circle")
            }

            Divider()

            if isFavoriteTab {
              Button(role: .destructive) {
                removeFavorite(entry)
              } label: {
                Label(L10n.t("Remove from Favorites"), systemImage: "heart.slash")
              }
            } else {
              Button(role: .destructive) {
                removeFromWatchlist(entry)
              } label: {
                Label(L10n.t("Remove from Watchlist"), systemImage: "bookmark.slash")
              }
            }
          }
        }
      }
      .padding(.horizontal, horizontalPadding)
    }
  }

  @ViewBuilder
  private var historySection: some View {
    if watchHistory.isEmpty {
      VStack(spacing: 10) {
        Image(systemName: "clock.arrow.circlepath")
          .font(.system(size: 30, weight: .ultraLight))
          .foregroundStyle(TheaterTheme.textTertiary)
        Text(L10n.t("No Watch History Yet"))
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(L10n.t("Titles you watch across any Emby server will appear here."))
          .font(.system(size: 13))
          .foregroundStyle(TheaterTheme.textSecondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 360)
      }
      .frame(maxWidth: .infinity, minHeight: 260)
      .padding(.horizontal, horizontalPadding)
    } else {
      VStack(spacing: 0) {
        ForEach(Array(watchHistory.enumerated()), id: \.element.id) { index, item in
          historyRow(item)
          if index < watchHistory.count - 1 {
            GalleryHairline()
              .padding(.horizontal, 18)
          }
        }
      }
      .gallerySculptedSurface(cornerRadius: 16)
      .padding(.horizontal, horizontalPadding)
    }
  }

  private func historyRow(_ item: WatchProgress) -> some View {
    let thumbWidth: CGFloat = {
      #if os(iOS)
      108
      #else
      136
      #endif
    }()

    return HStack(spacing: 16) {
      Button {
        onSelectMedia(item.canonicalID)
      } label: {
        HStack(spacing: 16) {
          ZStack(alignment: .bottomLeading) {
            RelayImageView(
              path: item.backdropPathSnapshot ?? item.posterPathSnapshot,
              size: .w500,
              placeholderSymbol: item.canonicalID.kind == .movie ? "film" : "tv"
            )
            .frame(width: thumbWidth, height: thumbWidth * 9 / 16)

            if !item.isWatched && item.positionSeconds > 5 {
              GeometryReader { geo in
                ZStack(alignment: .leading) {
                  Rectangle().fill(Color.white.opacity(0.24))
                  Rectangle()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: max(geo.size.width * item.progressFraction, 4))
                }
              }
              .frame(height: 2.5)
            }
          }
          .frame(width: thumbWidth, height: thumbWidth * 9 / 16)
          .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.5))

          VStack(alignment: .leading, spacing: 4) {
            Text(item.titleSnapshot ?? item.canonicalID.storageKey)
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(TheaterTheme.textPrimary)
              .lineLimit(1)

            if let season = item.seasonNumber, let episode = item.episodeNumber {
              let epTitle = item.episodeTitleSnapshot.map { " · \($0)" } ?? ""
              Text("S\(season) · E\(episode)\(epTitle)")
                .font(.system(size: 12))
                .foregroundStyle(TheaterTheme.textSecondary)
                .lineLimit(1)
            }

            HStack(spacing: 6) {
              if item.isWatched {
                Text(L10n.t("Watched"))
                  .foregroundStyle(TheaterTheme.successGreen)
              } else if item.durationSeconds > 0 {
                Text("\(MediaMetadata.formatTime(item.positionSeconds)) / \(MediaMetadata.formatTime(item.durationSeconds))")
                  .foregroundStyle(TheaterTheme.textTertiary)
              }
              Text("·")
                .foregroundStyle(TheaterTheme.textTertiary)
              Text(item.lastPlayedAt.formatted(.relative(presentation: .named)))
                .foregroundStyle(TheaterTheme.textTertiary)
            }
            .font(.system(size: 11.5).monospacedDigit())
          }

          Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Button {
        Task { await quickPlayContinueItem(item) }
      } label: {
        Label(L10n.t("Play"), systemImage: "play.fill")
      }
      .buttonStyle(CinemaGlassButtonStyle(compact: true))
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 13)
    .contextMenu {
      Button {
        Task { await quickPlayContinueItem(item) }
      } label: {
        Label(L10n.t("Play Best Source"), systemImage: "play.fill")
      }

      Button {
        onSelectMedia(item.canonicalID)
      } label: {
        Label(L10n.t("View Details"), systemImage: "info.circle")
      }

      Divider()

      Button(role: .destructive) {
        markHistoryItemUnwatched(item)
      } label: {
        Label(L10n.t("Mark as Unwatched"), systemImage: "eye.slash")
      }
    }
  }

  // MARK: - Actions

  private func reload() async {
    continueWatching = await container.loadMergedContinueWatching(limit: 20)
    watchlist = (try? container.store.fetchWatchlistOnly()) ?? []
    favorites = (try? container.store.fetchFavorites()) ?? []
    watchHistory = (try? container.store.fetchWatchHistory(limit: 60)) ?? []
  }

  private func removeFromWatchlist(_ entry: WatchlistEntry) {
    _ = try? container.store.setWatchlist(
      false,
      for: entry.canonicalID,
      titleSnapshot: entry.titleSnapshot,
      posterPathSnapshot: entry.posterPathSnapshot
    )
    container.notifyWatchDataChanged()
  }

  private func removeFavorite(_ entry: WatchlistEntry) {
    _ = try? container.store.setFavorite(
      false,
      for: entry.canonicalID,
      titleSnapshot: entry.titleSnapshot,
      posterPathSnapshot: entry.posterPathSnapshot
    )
    container.notifyWatchDataChanged()
  }

  private func markHistoryItemUnwatched(_ item: WatchProgress) {
    try? container.store.markUnwatched(
      canonicalID: item.canonicalID,
      season: item.seasonNumber,
      episode: item.episodeNumber
    )
    container.notifyWatchDataChanged()
  }

  private func quickPlayMedia(_ canonicalID: CanonicalMediaID) async {
    do {
      guard let request = try await container.resolveQuickPlayRequest(for: canonicalID) else {
        quickPlayAlertMessage = L10n.t("No matching stream found across enabled sources.")
        return
      }
      presentPlayer(request)
    } catch {
      quickPlayAlertMessage = error.localizedDescription
    }
  }

  private func quickPlayContinueItem(_ item: WatchProgress) async {
    do {
      guard let request = try await container.resolveQuickPlayRequest(for: item) else {
        quickPlayAlertMessage = L10n.t("No matching stream found across enabled sources.")
        return
      }
      presentPlayer(request)
    } catch {
      quickPlayAlertMessage = error.localizedDescription
    }
  }

  private func presentPlayer(_ request: PlaybackLaunchRequest) {
    #if os(macOS)
    let id = container.registerPlaybackRequest(request)
    openWindow(id: TheaterWindowID.player, value: id)
    #else
    activePlayback = request
    #endif
  }
}
