#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import KineModel
import SwiftUI

struct HomeView: View {
  private struct CuratedRowSpec {
    let id: String
    let category: HomeCategory
    let filter: DiscoverFilter
  }

  private struct CuratedRowData: Identifiable, Equatable {
    let id: String
    let category: HomeCategory
    let items: [MediaSummary]
  }

  private static let curatedPlatformSpecs: [CuratedRowSpec] = [
    CuratedRowSpec(
      id: "netflix",
      category: .discover(id: "netflix", title: "Netflix", subtitleKey: "Streaming Originals", isLocalizedTitle: false, filter: DiscoverFilter(kind: .tv, networkIDs: [213])),
      filter: DiscoverFilter(kind: .tv, networkIDs: [213])
    ),
    CuratedRowSpec(
      id: "appletv",
      category: .discover(id: "appletv", title: "Apple TV+", subtitleKey: "Streaming Originals", isLocalizedTitle: false, filter: DiscoverFilter(kind: .tv, networkIDs: [2552])),
      filter: DiscoverFilter(kind: .tv, networkIDs: [2552])
    ),
    CuratedRowSpec(
      id: "hbo",
      category: .discover(id: "hbo", title: "HBO", subtitleKey: "Prestige Drama", isLocalizedTitle: false, filter: DiscoverFilter(kind: .tv, networkIDs: [49])),
      filter: DiscoverFilter(kind: .tv, networkIDs: [49])
    ),
    CuratedRowSpec(
      id: "disney",
      category: .discover(id: "disney", title: "Disney+", subtitleKey: "Family & Franchises", isLocalizedTitle: false, filter: DiscoverFilter(kind: .tv, networkIDs: [2739])),
      filter: DiscoverFilter(kind: .tv, networkIDs: [2739])
    ),
    CuratedRowSpec(
      id: "anime",
      category: .discover(id: "anime", title: "Anime Picks", subtitleKey: "Japanese Animation", isLocalizedTitle: true, filter: DiscoverFilter(kind: .tv, genreIDs: [16], originalLanguage: "ja")),
      filter: DiscoverFilter(kind: .tv, genreIDs: [16], originalLanguage: "ja")
    ),
  ]

  private static let nowPlayingCategory = HomeCategory.movieList(
    category: "now_playing",
    titleKey: "Now Playing",
    subtitleKey: "In Theaters & Digital"
  )
  private static let onTheAirCategory = HomeCategory.tvList(
    category: "on_the_air",
    titleKey: "On The Air",
    subtitleKey: "Currently Airing Series"
  )
  private static let popularMoviesCategory = HomeCategory.movieList(
    category: "popular",
    titleKey: "Popular Movies",
    subtitleKey: "Now Streaming"
  )
  private static let popularTVCategory = HomeCategory.tvList(
    category: "popular",
    titleKey: "Popular TV Shows",
    subtitleKey: "Binge-Worthy"
  )
  private static let topRatedMoviesCategory = HomeCategory.movieList(
    category: "top_rated",
    titleKey: "Top Rated Classics",
    subtitleKey: "Critically Acclaimed"
  )
  private static let topRatedTVCategory = HomeCategory.tvList(
    category: "top_rated",
    titleKey: "Top Rated Series",
    subtitleKey: "All-Time Favorites"
  )

  @Environment(AppContainer.self) private var container
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #elseif os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  #endif
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode
  let onSelectMedia: (CanonicalMediaID) -> Void
  var onSelectCategory: (HomeCategory) -> Void = { _ in }

  @State private var continueWatching: [WatchProgress] = []
  @State private var trending: [MediaSummary] = []
  @State private var nowPlayingMovies: [MediaSummary] = []
  @State private var onTheAirTV: [MediaSummary] = []
  @State private var popularMovies: [MediaSummary] = []
  @State private var popularTV: [MediaSummary] = []
  @State private var topRatedMovies: [MediaSummary] = []
  @State private var topRatedTV: [MediaSummary] = []
  @State private var curatedPlatformRows: [CuratedRowData] = []
  @State private var heroLogoPaths: [String: String] = [:]
  @State private var heroWatchlistKeys: Set<String> = []
  @State private var hasEnabledSources = true
  @State private var onboardingDismissed = false
  @State private var showingAddSourceSheet = false
  @State private var isResolvingHeroPlay = false
  @State private var heroIndex = 0
  @State private var heroScrollIndex: Int? = 0
  #if os(macOS)
  @State private var isHoveringHero = false
  #endif
  @State private var isLoading = false
  @State private var errorMessage: String?
  @State private var quickPlayAlertMessage: String?
  @State private var isNavBarOverHero = true
  @State private var continueWatchingTask: Task<Void, Never>?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  private var heroCandidates: [MediaSummary] {
    Array(trending.prefix(5))
  }

  private var hasHero: Bool {
    !heroCandidates.isEmpty
  }

  private var isOverImmersiveHero: Bool {
    hasHero && isNavBarOverHero
  }

  private var heroHeight: CGFloat {
    #if os(iOS)
    horizontalSizeClass == .compact ? 540 : 520
    #else
    500
    #endif
  }

  private var topFallbackPadding: CGFloat {
    #if os(iOS)
    104
    #else
    64
    #endif
  }

  private var posterWidth: CGFloat {
    #if os(iOS)
    132
    #else
    178
    #endif
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    36
    #endif
  }

  private var sectionSpacing: CGFloat {
    #if os(iOS)
    28
    #else
    38
    #endif
  }

  private var cardGap: CGFloat {
    #if os(iOS)
    16
    #else
    22
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: sectionSpacing) {
          if let errorMessage, trending.isEmpty {
            if !container.relayConfiguration.isConfigured {
              missingSecretBanner
                .padding(.horizontal, horizontalPadding)
                .padding(.top, topFallbackPadding)
            }
            errorStateView(message: errorMessage)
              .padding(.horizontal, horizontalPadding)
              .padding(.top, container.relayConfiguration.isConfigured ? topFallbackPadding : 0)
          } else {
            if hasHero {
              heroShowcase
            }

            if !container.relayConfiguration.isConfigured {
              missingSecretBanner
                .padding(.horizontal, horizontalPadding)
                .padding(.top, hasHero ? 0 : topFallbackPadding)
            }

            if container.isCatalogOffline {
              offlineCacheBanner
                .padding(.horizontal, horizontalPadding)
                .padding(.top, hasHero ? 0 : topFallbackPadding)
            }

            if !hasEnabledSources && !onboardingDismissed {
              noSourceOnboardingBanner
                .padding(.horizontal, horizontalPadding)
                .padding(.top, hasHero || !container.relayConfiguration.isConfigured || container.isCatalogOffline ? 0 : topFallbackPadding)
            }

            if !continueWatching.isEmpty {
              continueWatchingSection
                .padding(.top, hasContentBeforeContinueWatching ? 0 : topFallbackPadding)
            }

            if !trending.isEmpty {
              carouselSection(
                category: .trending,
                items: trending
              )
            }
            if !nowPlayingMovies.isEmpty {
              carouselSection(
                category: Self.nowPlayingCategory,
                items: nowPlayingMovies
              )
            }
            if !onTheAirTV.isEmpty {
              carouselSection(
                category: Self.onTheAirCategory,
                items: onTheAirTV
              )
            }
            if !popularMovies.isEmpty {
              carouselSection(
                category: Self.popularMoviesCategory,
                items: popularMovies
              )
            }
            if !popularTV.isEmpty {
              carouselSection(
                category: Self.popularTVCategory,
                items: popularTV
              )
            }
            if !topRatedMovies.isEmpty {
              carouselSection(
                category: Self.topRatedMoviesCategory,
                items: topRatedMovies
              )
            }
            if !topRatedTV.isEmpty {
              carouselSection(
                category: Self.topRatedTVCategory,
                items: topRatedTV
              )
            }

            ForEach(curatedPlatformRows) { row in
              carouselSection(category: row.category, items: row.items)
            }

            if isLoading && trending.isEmpty {
              VStack(spacing: 12) {
                ProgressView()
                Text(L10n.t("Curating your cinema..."))
                  .font(.callout)
                  .foregroundStyle(TheaterTheme.textSecondary)
              }
              .frame(maxWidth: .infinity, minHeight: 320)
              .padding(.top, topFallbackPadding)
            }
          }
        }
        .padding(.bottom, 52)
      }
      .ignoresSafeArea(edges: .top)
      #if os(iOS)
      .scrollEdgeEffectHidden(true, for: .top)
      #endif
      .onScrollGeometryChange(for: Bool.self) { geometry in
        let offsetY = geometry.contentOffset.y + geometry.contentInsets.top
        return offsetY < heroHeight - 110
      } action: { _, overHero in
        if isNavBarOverHero != overHero {
          isNavBarOverHero = overHero
        }
      }
      .refreshable {
        await refreshHomeAndContinueWatching(forceCatalog: true, forceContinueWatching: true)
      }
    }
    #if os(iOS)
    .navigationTitle("")
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    .toolbarColorScheme(isOverImmersiveHero ? .dark : nil, for: .navigationBar)
    #else
    .navigationTitle(L10n.t("Home"))
    #endif
    .task(id: appLanguageRaw) {
      refreshLocalSourceAndWatchlistState()
      refreshContinueWatchingFromCache()
      applyCachedHomeSnapshotIfAvailable()
      await refreshHomeAndContinueWatching(forceCatalog: true, forceContinueWatching: false)
    }
    .onChange(of: container.watchDataRevision) { _, _ in
      refreshLocalSourceAndWatchlistState()
      refreshContinueWatchingFromCache()
      scheduleContinueWatchingRefresh(force: false)
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await refreshHomeAndContinueWatching(forceCatalog: true, forceContinueWatching: true) }
    }
    .onDisappear {
      continueWatchingTask?.cancel()
    }
    .sheet(isPresented: $showingAddSourceSheet) {
      let existingCount = (try? container.store.fetchSources().count) ?? 0
      MediaSourceEditorSheet(mode: .add(kind: .emby, nextPriority: existingCount)) {
        refreshLocalSourceAndWatchlistState()
        refreshContinueWatchingFromCache()
        scheduleContinueWatchingRefresh(force: true)
      }
      .preferredColorScheme(appearanceMode.preferredColorScheme)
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

  private var heroShowcase: some View {
    let safeIndex = min(heroIndex, heroCandidates.count - 1)
    let active = heroCandidates[safeIndex]

    return GeometryReader { proxy in
      let minY = proxy.frame(in: .scrollView).minY
      let pullDown = max(0, minY)
      let stretchedHeight = heroHeight + pullDown
      let width = proxy.size.width

      ZStack(alignment: .bottomLeading) {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 0) {
            ForEach(Array(heroCandidates.enumerated()), id: \.element.id) { index, item in
              heroBackdropSlide(
                for: item,
                width: width,
                stretchedHeight: stretchedHeight
              )
              .id(index)
            }
          }
          .scrollTargetLayout()
        }
        #if os(iOS)
        .scrollTargetBehavior(.paging)
        #else
        .scrollTargetBehavior(.viewAligned)
        #endif
        .scrollPosition(id: $heroScrollIndex)
        .frame(width: width, height: stretchedHeight)
        .onChange(of: heroScrollIndex) { _, newValue in
          if let newValue, heroIndex != newValue {
            withAnimation(.smooth(duration: 0.36)) {
              heroIndex = newValue
            }
          }
        }
        .onChange(of: heroIndex) { _, newValue in
          if heroScrollIndex != newValue {
            withAnimation(.smooth(duration: 0.36)) {
              heroScrollIndex = newValue
            }
          }
        }

        immersiveTopScrim
          .allowsHitTesting(false)
        immersiveBottomScrim
          .frame(height: heroHeight)
          .allowsHitTesting(false)

        #if os(macOS)
        TheaterTheme.horizontalHeroScrim
          .allowsHitTesting(false)
        #else
        if horizontalSizeClass == .regular {
          TheaterTheme.horizontalHeroScrim
            .allowsHitTesting(false)
        }
        #endif

        heroOverlayContent(for: active)
          .padding(.horizontal, horizontalPadding)
          .padding(.bottom, heroBottomPadding)

        #if os(macOS)
        if heroCandidates.count > 1 {
          heroEdgeScrollControls(safeIndex: safeIndex, total: heroCandidates.count)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, 16)
        }
        #endif
      }
      .frame(width: width, height: stretchedHeight)
      .clipped()
      .offset(y: -pullDown)
      #if os(macOS)
      .onHover { hovering in
        withAnimation(.easeOut(duration: 0.16)) {
          isHoveringHero = hovering
        }
      }
      #endif
    }
    .frame(maxWidth: .infinity)
    .frame(height: heroHeight)
  }

  #if os(macOS)
  private func heroEdgeScrollControls(safeIndex: Int, total: Int) -> some View {
    let canGoPrevious = safeIndex > 0
    let canGoNext = safeIndex < total - 1
    return HStack {
      CarouselEdgeScrollButton(direction: .left, onBackdrop: true, size: 40) {
        withAnimation(.smooth(duration: 0.4)) {
          heroIndex = max(0, safeIndex - 1)
        }
      }
      .opacity(canGoPrevious ? (isHoveringHero ? 1.0 : 0.72) : 0)
      .allowsHitTesting(canGoPrevious)

      Spacer()

      CarouselEdgeScrollButton(direction: .right, onBackdrop: true, size: 40) {
        withAnimation(.smooth(duration: 0.4)) {
          heroIndex = min(total - 1, safeIndex + 1)
        }
      }
      .opacity(canGoNext ? (isHoveringHero ? 1.0 : 0.72) : 0)
      .allowsHitTesting(canGoNext)
    }
    .animation(.easeOut(duration: 0.18), value: canGoPrevious)
    .animation(.easeOut(duration: 0.18), value: canGoNext)
  }
  #endif

  private func heroBackdropSlide(
    for item: MediaSummary,
    width: CGFloat,
    stretchedHeight: CGFloat
  ) -> some View {
    let imageSpec = heroImageSpec(for: item)
    let scale = stretchedHeight / heroHeight

    return ZStack(alignment: .bottom) {
      RelayImageView(path: imageSpec.path, size: imageSpec.size)
        .frame(width: width, height: heroHeight)
        .scaleEffect(scale, anchor: .bottom)
        .visualEffect { content, geometryProxy in
          let minX = geometryProxy.frame(in: .scrollView(axis: .horizontal)).minX
          let progress = width > 0 ? min(max(minX / width, -1), 1) : 0
          return content.offset(x: -progress * width * 0.32)
        }
    }
    .frame(width: width, height: stretchedHeight)
    .clipped()
    .contentShape(Rectangle())
    .onTapGesture {
      onSelectMedia(item.canonicalID)
    }
  }

  private func heroOverlayContent(for active: MediaSummary) -> some View {
    let textTransition = AnyTransition.asymmetric(
      insertion: .opacity.combined(with: .offset(y: 10)),
      removal: .opacity.combined(with: .offset(y: -6))
    )
    let isSaved = heroWatchlistKeys.contains(active.canonicalID.storageKey)

    return VStack(alignment: .leading, spacing: 12) {
      ZStack(alignment: .bottomLeading) {
        VStack(alignment: .leading, spacing: 10) {
          #if os(macOS)
          Text(active.canonicalID.kind == .movie ? L10n.t("FEATURED MOVIE") : L10n.t("FEATURED SERIES"))
            .font(.system(size: 11, weight: .medium))
            .tracking(1.6)
            .foregroundStyle(Color.white.opacity(0.68))

          if let logoPath = heroLogoPaths[active.canonicalID.storageKey] {
            RelayImageView(
              path: logoPath,
              size: .w500,
              contentMode: .fit,
              placeholderSymbol: "film",
              showsPlaceholderBackground: false,
              alignment: .leading
            )
            .frame(maxWidth: 340, maxHeight: 82, alignment: .leading)
            .shadow(color: .black.opacity(0.42), radius: 12, y: 4)
          } else {
            Text(active.title)
              .font(.system(size: heroTitleSize, weight: .medium))
              .tracking(-0.9)
              .foregroundStyle(.white)
              .lineLimit(2)
              .shadow(color: .black.opacity(0.36), radius: 14, y: 4)
          }

          HStack(spacing: 8) {
            if let year = active.releaseYear {
              Text(String(year))
            }
            if active.releaseYear != nil, let rating = active.voteAverage, rating > 0 {
              Text("·").opacity(0.45)
            }
            if let rating = active.voteAverage, rating > 0 {
              Text("★ \(String(format: "%.1f", rating))")
            }
          }
          .font(.system(size: 13, weight: .regular).monospacedDigit())
          .foregroundStyle(Color.white.opacity(0.78))

          if let overview = active.overview {
            Text(overview)
              .font(.system(size: 13.5, weight: .regular))
              .lineSpacing(4)
              .foregroundStyle(Color.white.opacity(0.76))
              .lineLimit(2)
              .frame(maxWidth: 540, alignment: .leading)
          }
          #else
          HStack(spacing: 8) {
            CinemaSpecBadge(
              text: active.canonicalID.kind == .movie ? L10n.t("FEATURED MOVIE") : L10n.t("FEATURED SERIES"),
              tint: Color(red: 0.45, green: 0.72, blue: 1.0)
            )
            if let year = active.releaseYear {
              CinemaSpecBadge(text: String(year), tint: .white)
            }
            if let rating = active.voteAverage, rating > 0 {
              CinemaSpecBadge(text: "★ \(String(format: "%.1f", rating))", tint: Color(red: 0.98, green: 0.78, blue: 0.32))
            }
          }

          if let logoPath = heroLogoPaths[active.canonicalID.storageKey] {
            RelayImageView(
              path: logoPath,
              size: .w500,
              contentMode: .fit,
              placeholderSymbol: "sparkles.tv",
              showsPlaceholderBackground: false,
              alignment: .leading
            )
            .frame(maxWidth: 320, maxHeight: 78, alignment: .leading)
            .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
          } else {
            Text(active.title)
              .font(.system(size: heroTitleSize, weight: .heavy, design: .rounded))
              .foregroundStyle(.white)
              .lineLimit(2)
              .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
          }

          if let overview = active.overview {
            Text(overview)
              .font(.system(size: 13.5))
              .foregroundStyle(.white.opacity(0.84))
              .lineLimit(2)
              .frame(maxWidth: 580, alignment: .leading)
          }
          #endif
        }
        .id(active.id)
        .transition(textTransition)
      }
      .animation(.smooth(duration: 0.36), value: active.id)
      .allowsHitTesting(false)

      HStack(spacing: 10) {
        Button {
          Task { await handleHeroWatchNow(for: active) }
        } label: {
          if isResolvingHeroPlay {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small).tint(.black)
              Text(L10n.t("Watch Now"))
            }
          } else {
            Label(L10n.t("Watch Now"), systemImage: "play.fill")
          }
        }
        .buttonStyle(CinemaPrimaryButtonStyle(onBackdrop: true))
        .disabled(isResolvingHeroPlay)

        Button {
          onSelectMedia(active.canonicalID)
        } label: {
          Text(L10n.t("Details"))
        }
        .buttonStyle(CinemaGlassButtonStyle(onBackdrop: true))

        Button {
          toggleHeroWatchlist(active)
        } label: {
          Image(systemName: isSaved ? "checkmark" : "plus")
            .font(.system(size: 13, weight: .medium))
            .frame(width: 14, height: 14)
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true, isActive: isSaved, onBackdrop: true))
        .accessibilityLabel(isSaved ? L10n.t("Saved") : L10n.t("Watchlist"))

        Spacer()

        if heroCandidates.count > 1 {
          HStack(spacing: 7) {
            ForEach(heroCandidates.indices, id: \.self) { idx in
              Button {
                withAnimation(.smooth(duration: 0.36)) {
                  heroIndex = idx
                }
              } label: {
                Capsule()
                  .fill(idx == heroIndex ? Color.white.opacity(0.94) : Color.white.opacity(0.32))
                  .frame(width: idx == heroIndex ? 22 : 6, height: 5.5)
              }
              .buttonStyle(.plain)
            }
          }
          .animation(.spring(response: 0.32, dampingFraction: 0.78), value: heroIndex)
        }
      }
      .padding(.top, 4)
    }
  }

  private func heroImageSpec(for item: MediaSummary) -> (path: String?, size: CatalogImageSize) {
    #if os(iOS)
    if horizontalSizeClass == .compact {
      if let poster = item.posterPath {
        return (poster, .w780)
      }
      return (item.backdropPath, .w1280)
    }
    #endif
    return (item.backdropPath ?? item.posterPath, .w1280)
  }

  private var immersiveTopScrim: LinearGradient {
    LinearGradient(
      stops: [
        .init(color: .black.opacity(0.34), location: 0.0),
        .init(color: .black.opacity(0.12), location: 0.16),
        .init(color: .clear, location: 0.30),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  private var immersiveBottomScrim: LinearGradient {
    let bottomColor: Color = colorScheme == .dark ? TheaterTheme.canvasTop : .black.opacity(0.86)
    return LinearGradient(
      stops: [
        .init(color: .clear, location: 0.38),
        .init(color: .black.opacity(0.34), location: 0.62),
        .init(color: .black.opacity(0.74), location: 0.84),
        .init(color: bottomColor, location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  private var heroTitleSize: CGFloat {
    #if os(iOS)
    28
    #else
    42
    #endif
  }

  private var heroBottomPadding: CGFloat {
    #if os(iOS)
    24
    #else
    34
    #endif
  }

  private var offlineCacheBanner: some View {
    HStack(spacing: 12) {
      Image(systemName: "wifi.slash")
        .foregroundStyle(TheaterTheme.hdrAmber)
      VStack(alignment: .leading, spacing: 2) {
        Text(L10n.t("Showing Cached Catalog"))
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(L10n.t("Catalog relay is temporarily unreachable. Browsing locally cached content."))
          .font(.system(size: 12))
          .foregroundStyle(TheaterTheme.textSecondary)
      }
      Spacer()
      Button(L10n.t("Retry")) {
        Task { await loadHome(force: true) }
      }
      .buttonStyle(CinemaGlassButtonStyle(compact: true))
    }
    .padding(16)
    .gallerySculptedSurface(cornerRadius: 14)
  }

  private var noSourceOnboardingBanner: some View {
    HStack(spacing: 14) {
      Image(systemName: "server.rack")
        .font(.system(size: 16, weight: .regular))
        .foregroundStyle(TheaterTheme.textSecondary)
      VStack(alignment: .leading, spacing: 2) {
        Text(L10n.t("Add an Emby Source to Unlock Direct Play"))
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(L10n.t("Browse the full global catalog now, and connect one or more Emby servers whenever you're ready to stream."))
          .font(.system(size: 12))
          .foregroundStyle(TheaterTheme.textSecondary)
      }
      Spacer()
      Button(L10n.t("Add Source")) {
        showingAddSourceSheet = true
      }
      .buttonStyle(CinemaPrimaryButtonStyle(compact: true))

      Button {
        withAnimation(.easeOut(duration: 0.18)) {
          onboardingDismissed = true
        }
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(TheaterTheme.textTertiary)
          .padding(6)
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 14)
    .gallerySculptedSurface(cornerRadius: 14)
  }

  private var continueWatchingSection: some View {
    VStack(alignment: .leading, spacing: 16) {
      #if os(macOS)
      CinemaSectionHeader(
        title: L10n.t("Continue Watching"),
        onMore: { onSelectCategory(.continueWatching) }
      )
      .padding(.horizontal, horizontalPadding)
      #else
      CinemaSectionHeader(
        title: L10n.t("Continue Watching"),
        subtitle: L10n.t("Synced Across Sources"),
        onMore: { onSelectCategory(.continueWatching) }
      )
      .padding(.horizontal, horizontalPadding)
      #endif

      HorizontalScrollCarousel(
        horizontalPadding: horizontalPadding,
        verticalPadding: 6,
        cardGap: cardGap,
        artworkHeight: continueCardWidth * 9 / 16
      ) {
        ForEach(continueWatching) { item in
          Button {
            onSelectMedia(item.canonicalID)
          } label: {
            ContinueWatchingCardView(
              item: item,
              width: continueCardWidth
            )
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
    }
  }

  private var continueCardWidth: CGFloat {
    #if os(iOS)
    248
    #else
    316
    #endif
  }

  private func carouselSection(category: HomeCategory, items: [MediaSummary]) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      #if os(macOS)
      CinemaSectionHeader(
        title: category.title,
        onMore: { onSelectCategory(category) }
      )
      .padding(.horizontal, horizontalPadding)
      #else
      CinemaSectionHeader(
        title: category.title,
        subtitle: category.subtitle,
        onMore: { onSelectCategory(category) }
      )
      .padding(.horizontal, horizontalPadding)
      #endif

      HorizontalScrollCarousel(
        horizontalPadding: horizontalPadding,
        verticalPadding: 8,
        cardGap: cardGap,
        artworkHeight: posterWidth * 1.5
      ) {
        ForEach(items) { item in
          Button {
            onSelectMedia(item.canonicalID)
          } label: {
            PosterCardView(
              item: item,
              width: posterWidth,
              isPlayable: container.isMediaPlayable(item.canonicalID)
            )
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private var missingSecretBanner: some View {
    HStack(spacing: 12) {
      Image(systemName: "key")
        .foregroundStyle(TheaterTheme.hdrAmber)
      VStack(alignment: .leading, spacing: 2) {
        Text(L10n.t("Relay Signing Secret Not Configured"))
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(L10n.t("Edit Config/Relay.local.xcconfig and set OLY_RELAY_SIGNING_SECRET, then rebuild."))
          .font(.system(size: 12))
          .foregroundStyle(TheaterTheme.textSecondary)
      }
      Spacer()
    }
    .padding(16)
    .gallerySculptedSurface(cornerRadius: 14)
  }

  private func errorStateView(message: String) -> some View {
    VStack(spacing: 14) {
      Image(systemName: "wifi.exclamationmark")
        .font(.system(size: 30, weight: .light))
        .foregroundStyle(TheaterTheme.textTertiary)
      Text(L10n.t("Unable to Load Catalog"))
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(TheaterTheme.textPrimary)
      Text(message)
        .font(.system(size: 13))
        .foregroundStyle(TheaterTheme.textSecondary)
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
        .frame(maxWidth: 420)
      HStack(spacing: 10) {
        Button(L10n.t("Retry")) {
          Task { await loadHome(force: true) }
        }
        .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
        Button(L10n.t("Copy Error")) {
          copyToPasteboard(message)
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))
      }
    }
    .padding(32)
    .frame(maxWidth: .infinity, minHeight: 280)
    .gallerySculptedSurface(cornerRadius: 16)
  }

  // MARK: - Actions & Data Loading

  private var hasContentBeforeContinueWatching: Bool {
    hasHero
      || !container.relayConfiguration.isConfigured
      || container.isCatalogOffline
      || (!hasEnabledSources && !onboardingDismissed)
  }

  private func refreshContinueWatchingFromCache() {
    let snapshot = container.cachedContinueWatching(limit: 15)
    if continueWatching != snapshot {
      continueWatching = snapshot
    }
  }

  private func scheduleContinueWatchingRefresh(force: Bool = false) {
    continueWatchingTask?.cancel()
    continueWatchingTask = Task {
      await refreshContinueWatching(force: force)
    }
  }

  private func refreshContinueWatching(force: Bool = false) async {
    let merged = await container.loadMergedContinueWatching(limit: 15, force: force) { updated in
      if continueWatching != updated {
        continueWatching = updated
      }
    }
    if !Task.isCancelled && continueWatching != merged {
      continueWatching = merged
    }
  }

  private func refreshHomeAndContinueWatching(forceCatalog: Bool, forceContinueWatching: Bool) async {
    refreshContinueWatchingFromCache()
    async let homeResult: Void = loadHome(force: forceCatalog)
    async let continueResult: Void = refreshContinueWatching(force: forceContinueWatching)
    _ = await (homeResult, continueResult)
  }

  private var currentCatalogLanguageCode: String {
    L10n.currentLanguage.relayLanguageCode
  }

  private func buildCuratedRows(from itemsByID: [String: [MediaSummary]]) -> [CuratedRowData] {
    Self.curatedPlatformSpecs.compactMap { spec in
      guard let items = itemsByID[spec.id], !items.isEmpty else { return nil }
      return CuratedRowData(id: spec.id, category: spec.category, items: items)
    }
  }

  private func applyCachedHomeSnapshotIfAvailable() {
    guard let snapshot = container.homeSnapshotStore.loadSnapshot(languageCode: currentCatalogLanguageCode) else {
      return
    }
    applySnapshotDiff(snapshot)
    errorMessage = nil
  }

  private func applySnapshotDiff(_ snapshot: HomeCatalogSnapshot) {
    if trending != snapshot.trending { trending = snapshot.trending }
    if nowPlayingMovies != snapshot.nowPlayingMovies { nowPlayingMovies = snapshot.nowPlayingMovies }
    if onTheAirTV != snapshot.onTheAirTV { onTheAirTV = snapshot.onTheAirTV }
    if popularMovies != snapshot.popularMovies { popularMovies = snapshot.popularMovies }
    if popularTV != snapshot.popularTV { popularTV = snapshot.popularTV }
    if topRatedMovies != snapshot.topRatedMovies { topRatedMovies = snapshot.topRatedMovies }
    if topRatedTV != snapshot.topRatedTV { topRatedTV = snapshot.topRatedTV }

    let rows = buildCuratedRows(from: snapshot.curatedPlatformItemsByID)
    if curatedPlatformRows != rows { curatedPlatformRows = rows }
    if heroLogoPaths != snapshot.heroLogoPaths { heroLogoPaths = snapshot.heroLogoPaths }
  }

  private func loadHome(force: Bool) async {
    guard force || !isLoading else { return }
    let languageCode = currentCatalogLanguageCode
    let hasCachedContent = !trending.isEmpty || !popularMovies.isEmpty || !popularTV.isEmpty
    if !hasCachedContent {
      isLoading = true
    }
    errorMessage = nil
    refreshLocalSourceAndWatchlistState()
    defer { isLoading = false }

    let provider = container.catalogProvider

    async let trendingResult = fetchSafe { try await provider.fetchTrending(kind: nil, timeWindow: "week", page: 1) }
    async let nowPlayingResult = fetchSafe { try await provider.fetchMovieList(category: "now_playing", page: 1) }
    async let onAirResult = fetchSafe { try await provider.fetchTVList(category: "on_the_air", page: 1) }
    async let popMoviesResult = fetchSafe { try await provider.fetchMovieList(category: "popular", page: 1) }
    async let popTVResult = fetchSafe { try await provider.fetchTVList(category: "popular", page: 1) }
    async let topMoviesResult = fetchSafe { try await provider.fetchMovieList(category: "top_rated", page: 1) }
    async let topTVResult = fetchSafe { try await provider.fetchTVList(category: "top_rated", page: 1) }
    async let platformResult = fetchCuratedPlatformItems(provider: provider)

    let (tRes, npRes, oaRes, pmRes, ptRes, trmRes, trtRes, fetchedPlatformItems) = await (
      trendingResult, nowPlayingResult, onAirResult, popMoviesResult, popTVResult, topMoviesResult, topTVResult, platformResult
    )

    guard !Task.isCancelled else { return }

    var firstFailure: String?
    var nextTrending = trending
    var nextNowPlaying = nowPlayingMovies
    var nextOnTheAir = onTheAirTV
    var nextPopularMovies = popularMovies
    var nextPopularTV = popularTV
    var nextTopRatedMovies = topRatedMovies
    var nextTopRatedTV = topRatedTV

    switch tRes {
    case let .success(page): nextTrending = page.items
    case let .failure(err): firstFailure = err.localizedDescription
    }
    if case let .success(page) = npRes { nextNowPlaying = page.items }
    if case let .success(page) = oaRes { nextOnTheAir = page.items }
    if case let .success(page) = pmRes { nextPopularMovies = page.items }
    if case let .success(page) = ptRes { nextPopularTV = page.items }
    if case let .success(page) = trmRes { nextTopRatedMovies = page.items }
    if case let .success(page) = trtRes { nextTopRatedTV = page.items }

    var nextPlatformItems = Dictionary(uniqueKeysWithValues: curatedPlatformRows.map { ($0.id, $0.items) })
    for (id, items) in fetchedPlatformItems {
      nextPlatformItems[id] = items
    }

    let prelimSnapshot = HomeCatalogSnapshot(
      languageCode: languageCode,
      trending: nextTrending,
      nowPlayingMovies: nextNowPlaying,
      onTheAirTV: nextOnTheAir,
      popularMovies: nextPopularMovies,
      popularTV: nextPopularTV,
      topRatedMovies: nextTopRatedMovies,
      topRatedTV: nextTopRatedTV,
      curatedPlatformItemsByID: nextPlatformItems,
      heroLogoPaths: heroLogoPaths,
      updatedAt: .now
    )

    if prelimSnapshot.isEmpty {
      errorMessage = firstFailure
      return
    }

    // 首次无缓存时先立刻渲染主列表，避免等 Hero Logo 详情接口拖慢首屏
    if !hasCachedContent {
      errorMessage = nil
      applySnapshotDiff(prelimSnapshot)
      isLoading = false
    }

    let candidates = Array(nextTrending.prefix(5))
    let fetchedLogos = await fetchHeroLogos(for: candidates, provider: provider)
    guard !Task.isCancelled else { return }

    // 合并 Logo：保留已有缓存条目，仅在拉取到新路径或变更时更新
    var nextLogos = heroLogoPaths
    for (key, path) in fetchedLogos {
      nextLogos[key] = path
    }
    // 仅保留当前候选 Hero 相关的 Logo，避免字典无限增长
    let candidateKeys = Set(candidates.map(\.canonicalID.storageKey))
    nextLogos = nextLogos.filter { candidateKeys.contains($0.key) }

    let snapshot = HomeCatalogSnapshot(
      languageCode: languageCode,
      trending: nextTrending,
      nowPlayingMovies: nextNowPlaying,
      onTheAirTV: nextOnTheAir,
      popularMovies: nextPopularMovies,
      popularTV: nextPopularTV,
      topRatedMovies: nextTopRatedMovies,
      topRatedTV: nextTopRatedTV,
      curatedPlatformItemsByID: nextPlatformItems,
      heroLogoPaths: nextLogos,
      updatedAt: .now
    )

    errorMessage = nil
    // 静默对比：仅当实际展示数据与当前界面或已存快照存在差异时才更新 UI 与磁盘缓存
    applySnapshotDiff(snapshot)
    container.homeSnapshotStore.saveSnapshotIfChanged(snapshot)
  }

  private func fetchHeroLogos(
    for items: [MediaSummary],
    provider: any CatalogProvider
  ) async -> [String: String] {
    await withTaskGroup(of: (String, String?).self) { group in
      for item in items {
        group.addTask {
          let detail = try? await provider.fetchDetail(for: item.canonicalID)
          return (item.canonicalID.storageKey, detail?.logoPath)
        }
      }
      var collected: [String: String] = [:]
      for await (key, logoPath) in group {
        if let logoPath {
          collected[key] = logoPath
        }
      }
      return collected
    }
  }

  private func fetchCuratedPlatformItems(
    provider: any CatalogProvider
  ) async -> [String: [MediaSummary]] {
    await withTaskGroup(of: (String, [MediaSummary]?).self) { group in
      for spec in Self.curatedPlatformSpecs {
        group.addTask {
          guard let page = try? await provider.discover(spec.filter), !page.items.isEmpty else {
            return (spec.id, nil)
          }
          return (spec.id, page.items)
        }
      }
      var collected: [String: [MediaSummary]] = [:]
      for await (id, items) in group {
        if let items {
          collected[id] = items
        }
      }
      return collected
    }
  }

  private func handleHeroWatchNow(for item: MediaSummary) async {
    guard hasEnabledSources else {
      onSelectMedia(item.canonicalID)
      return
    }
    isResolvingHeroPlay = true
    defer { isResolvingHeroPlay = false }

    if let request = try? await container.resolveQuickPlayRequest(for: item.canonicalID) {
      #if os(macOS)
      let id = container.registerPlaybackRequest(request)
      openWindow(id: TheaterWindowID.player, value: id)
      #else
      activePlayback = request
      #endif
    } else {
      onSelectMedia(item.canonicalID)
    }
  }

  private func toggleHeroWatchlist(_ item: MediaSummary) {
    let key = item.canonicalID.storageKey
    let next = !heroWatchlistKeys.contains(key)
    if next {
      heroWatchlistKeys.insert(key)
    } else {
      heroWatchlistKeys.remove(key)
    }
    _ = try? container.store.setWatchlist(
      next,
      for: item.canonicalID,
      titleSnapshot: item.title,
      posterPathSnapshot: item.posterPath
    )
    container.notifyWatchDataChanged()
  }

  private func refreshLocalSourceAndWatchlistState() {
    let enabled = (try? container.store.fetchEnabledSources()) ?? []
    hasEnabledSources = !enabled.isEmpty
    let saved = (try? container.store.fetchWatchlistOnly()) ?? []
    heroWatchlistKeys = Set(saved.map(\.canonicalID.storageKey))
  }

  private func fetchSafe<T>(_ op: () async throws -> T) async -> Result<T, any Error> {
    do {
      return .success(try await op())
    } catch {
      return .failure(error)
    }
  }

  private func quickPlayContinueItem(_ item: WatchProgress) async {
    do {
      guard let request = try await container.resolveQuickPlayRequest(for: item) else {
        quickPlayAlertMessage = L10n.t("No matching stream found across enabled sources.")
        return
      }
      #if os(macOS)
      let id = container.registerPlaybackRequest(request)
      openWindow(id: TheaterWindowID.player, value: id)
      #else
      activePlayback = request
      #endif
    } catch {
      quickPlayAlertMessage = error.localizedDescription
    }
  }

  private func copyToPasteboard(_ text: String) {
    #if canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #elseif canImport(UIKit)
    UIPasteboard.general.string = text
    #endif
  }
}
