#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import OlyPlaybackModel
import SwiftUI

struct HomeView: View {
  private struct CuratedRowData: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let items: [MediaSummary]
  }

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
  @State private var isLoading = false
  @State private var errorMessage: String?
  @State private var quickPlayAlertMessage: String?
  @State private var isNavBarOverHero = true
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
    540
    #endif
  }

  private var topFallbackPadding: CGFloat {
    #if os(iOS)
    104
    #else
    72
    #endif
  }

  private var posterWidth: CGFloat {
    #if os(iOS)
    132
    #else
    160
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
            }

            if !continueWatching.isEmpty {
              continueWatchingSection
            }

            if !trending.isEmpty {
              carouselSection(
                title: L10n.t("Trending This Week"),
                subtitle: L10n.t("Global Top Picks"),
                items: trending
              )
            }
            if !nowPlayingMovies.isEmpty {
              carouselSection(
                title: L10n.t("Now Playing"),
                subtitle: L10n.t("In Theaters & Digital"),
                items: nowPlayingMovies
              )
            }
            if !onTheAirTV.isEmpty {
              carouselSection(
                title: L10n.t("On The Air"),
                subtitle: L10n.t("Currently Airing Series"),
                items: onTheAirTV
              )
            }
            if !popularMovies.isEmpty {
              carouselSection(
                title: L10n.t("Popular Movies"),
                subtitle: L10n.t("Now Streaming"),
                items: popularMovies
              )
            }
            if !popularTV.isEmpty {
              carouselSection(
                title: L10n.t("Popular TV Shows"),
                subtitle: L10n.t("Binge-Worthy"),
                items: popularTV
              )
            }
            if !topRatedMovies.isEmpty {
              carouselSection(
                title: L10n.t("Top Rated Classics"),
                subtitle: L10n.t("Critically Acclaimed"),
                items: topRatedMovies
              )
            }
            if !topRatedTV.isEmpty {
              carouselSection(
                title: L10n.t("Top Rated Series"),
                subtitle: L10n.t("All-Time Favorites"),
                items: topRatedTV
              )
            }

            ForEach(curatedPlatformRows) { row in
              carouselSection(title: row.title, subtitle: row.subtitle, items: row.items)
            }

            if isLoading && trending.isEmpty {
              VStack(spacing: 12) {
                ProgressView()
                Text(L10n.t("Curating your cinema..."))
                  .font(.callout)
                  .foregroundStyle(TheaterTheme.textSecondary)
              }
              .frame(maxWidth: .infinity, minHeight: 300)
              .padding(.top, topFallbackPadding)
            }
          }
        }
        .padding(.bottom, 36)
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
        await loadHome(force: true)
      }
    }
    .navigationTitle(L10n.t("Home"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    .toolbarColorScheme(isOverImmersiveHero ? .dark : nil, for: .navigationBar)
    #else
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    #endif
    .task(id: appLanguageRaw) {
      await loadHome(force: true)
    }
    .onChange(of: container.watchDataRevision) { _, _ in
      refreshLocalSourceAndWatchlistState()
      Task {
        continueWatching = await container.loadMergedContinueWatching(limit: 15)
      }
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await loadHome(force: true) }
    }
    .sheet(isPresented: $showingAddSourceSheet) {
      let existingCount = (try? container.store.fetchSources().count) ?? 0
      EmbySourceEditorSheet(mode: .add(nextPriority: existingCount)) {
        refreshLocalSourceAndWatchlistState()
        Task {
          continueWatching = await container.loadMergedContinueWatching(limit: 15)
        }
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
      }
      .frame(width: width, height: stretchedHeight)
      .clipped()
      .offset(y: -pullDown)
    }
    .frame(maxWidth: .infinity)
    .frame(height: heroHeight)
  }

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
          return content.offset(x: -progress * width * 0.35)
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

    return VStack(alignment: .leading, spacing: 10) {
      ZStack(alignment: .bottomLeading) {
        VStack(alignment: .leading, spacing: 10) {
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
          Label(L10n.t("Details"), systemImage: "info.circle")
        }
        .buttonStyle(CinemaGlassButtonStyle(onBackdrop: true))

        Button {
          toggleHeroWatchlist(active)
        } label: {
          Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true, isActive: isSaved, onBackdrop: true))
        .accessibilityLabel(isSaved ? L10n.t("Saved") : L10n.t("Watchlist"))

        Spacer()

        if heroCandidates.count > 1 {
          HStack(spacing: 6) {
            ForEach(heroCandidates.indices, id: \.self) { idx in
              Button {
                withAnimation(.smooth(duration: 0.36)) {
                  heroIndex = idx
                }
              } label: {
                Capsule()
                  .fill(idx == heroIndex ? Color.white : Color.white.opacity(0.38))
                  .frame(width: idx == heroIndex ? 20 : 6, height: 6)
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
        .init(color: .black.opacity(0.48), location: 0.0),
        .init(color: .black.opacity(0.20), location: 0.16),
        .init(color: .clear, location: 0.34),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  private var immersiveBottomScrim: LinearGradient {
    let bottomColor: Color = colorScheme == .dark ? TheaterTheme.canvasTop : .black.opacity(0.90)
    return LinearGradient(
      stops: [
        .init(color: .clear, location: 0.34),
        .init(color: .black.opacity(0.42), location: 0.60),
        .init(color: .black.opacity(0.80), location: 0.84),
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
    40
    #endif
  }

  private var heroBottomPadding: CGFloat {
    #if os(iOS)
    24
    #else
    32
    #endif
  }

  private var offlineCacheBanner: some View {
    HStack(spacing: 12) {
      Image(systemName: "wifi.slash")
        .foregroundStyle(TheaterTheme.hdrAmber)
      VStack(alignment: .leading, spacing: 2) {
        Text(L10n.t("Showing Cached Catalog"))
          .font(.callout.weight(.semibold))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(L10n.t("Catalog relay is temporarily unreachable. Browsing locally cached content."))
          .font(.caption)
          .foregroundStyle(TheaterTheme.textSecondary)
      }
      Spacer()
      Button(L10n.t("Retry")) {
        Task { await loadHome(force: true) }
      }
      .buttonStyle(CinemaGlassButtonStyle(compact: true))
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(TheaterTheme.hdrAmber.opacity(0.14))
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(TheaterTheme.hdrAmber.opacity(0.35), lineWidth: 1)
        )
    )
  }

  private var noSourceOnboardingBanner: some View {
    HStack(spacing: 12) {
      ZStack {
        Circle()
          .fill(theaterAccent.opacity(0.18))
          .frame(width: 38, height: 38)
        Image(systemName: "server.rack")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(theaterAccent)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(L10n.t("Add an Emby Source to Unlock Direct Play"))
          .font(.callout.weight(.semibold))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(L10n.t("Browse the full global catalog now, and connect one or more Emby servers whenever you're ready to stream."))
          .font(.caption)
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
          .font(.caption.weight(.bold))
          .foregroundStyle(TheaterTheme.textTertiary)
      }
      .buttonStyle(.plain)
    }
    .padding(14)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theaterAccent.opacity(0.35), lineWidth: 0.9))
  }

  private var continueWatchingSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      CinemaSectionHeader(
        title: L10n.t("Continue Watching"),
        subtitle: L10n.t("Synced Across Sources")
      )
      .padding(.horizontal, horizontalPadding)

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 16) {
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
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 4)
      }
    }
  }

  private var continueCardWidth: CGFloat {
    #if os(iOS)
    248
    #else
    286
    #endif
  }

  private func carouselSection(title: String, subtitle: String, items: [MediaSummary]) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      CinemaSectionHeader(title: title, subtitle: subtitle)
        .padding(.horizontal, horizontalPadding)

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 16) {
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
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 4)
      }
    }
  }

  private var missingSecretBanner: some View {
    HStack(spacing: 12) {
      Image(systemName: "key.fill")
        .foregroundStyle(TheaterTheme.hdrAmber)
      VStack(alignment: .leading, spacing: 2) {
        Text(L10n.t("Relay Signing Secret Not Configured"))
          .font(.callout.weight(.semibold))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(L10n.t("Edit Config/Relay.local.xcconfig and set OLY_RELAY_SIGNING_SECRET, then rebuild."))
          .font(.caption)
          .foregroundStyle(TheaterTheme.textSecondary)
      }
      Spacer()
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(TheaterTheme.hdrAmber.opacity(0.14))
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(TheaterTheme.hdrAmber.opacity(0.35), lineWidth: 1)
        )
    )
  }

  private func errorStateView(message: String) -> some View {
    VStack(spacing: 14) {
      Image(systemName: "wifi.exclamationmark")
        .font(.system(size: 38))
        .foregroundStyle(TheaterTheme.textTertiary)
      Text(L10n.t("Unable to Load Catalog"))
        .font(.headline)
        .foregroundStyle(TheaterTheme.textPrimary)
      Text(message)
        .font(.callout)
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
    .padding(28)
    .frame(maxWidth: .infinity, minHeight: 280)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.9))
  }

  // MARK: - Actions & Data Loading

  private func loadHome(force: Bool) async {
    guard force || !isLoading else { return }
    isLoading = true
    errorMessage = nil
    refreshLocalSourceAndWatchlistState()
    defer { isLoading = false }

    let provider = container.catalogProvider
    async let mergedContinue = container.loadMergedContinueWatching(limit: 15)

    // 分栏容错加载：单个榜单波动绝不阻断其余栏目渲染
    async let trendingResult = fetchSafe { try await provider.fetchTrending(kind: nil, timeWindow: "week", page: 1) }
    async let nowPlayingResult = fetchSafe { try await provider.fetchMovieList(category: "now_playing", page: 1) }
    async let onAirResult = fetchSafe { try await provider.fetchTVList(category: "on_the_air", page: 1) }
    async let popMoviesResult = fetchSafe { try await provider.fetchMovieList(category: "popular", page: 1) }
    async let popTVResult = fetchSafe { try await provider.fetchTVList(category: "popular", page: 1) }
    async let topMoviesResult = fetchSafe { try await provider.fetchMovieList(category: "top_rated", page: 1) }
    async let topTVResult = fetchSafe { try await provider.fetchTVList(category: "top_rated", page: 1) }

    let (tRes, npRes, oaRes, pmRes, ptRes, trmRes, trtRes) = await (
      trendingResult, nowPlayingResult, onAirResult, popMoviesResult, popTVResult, topMoviesResult, topTVResult
    )

    var firstFailure: String?
    switch tRes {
    case let .success(page): trending = page.items
    case let .failure(err): firstFailure = err.localizedDescription
    }
    if case let .success(page) = npRes { nowPlayingMovies = page.items }
    if case let .success(page) = oaRes { onTheAirTV = page.items }
    if case let .success(page) = pmRes { popularMovies = page.items }
    if case let .success(page) = ptRes { popularTV = page.items }
    if case let .success(page) = trmRes { topRatedMovies = page.items }
    if case let .success(page) = trtRes { topRatedTV = page.items }

    if trending.isEmpty && popularMovies.isEmpty && popularTV.isEmpty {
      errorMessage = firstFailure
    }

    continueWatching = await mergedContinue

    // 异步补齐 Hero 透明 Logo 与出品平台精选行
    let candidates = Array(trending.prefix(5))
    Task { await loadHeroLogos(for: candidates) }
    Task { await loadCuratedPlatformRows() }
  }

  private func loadHeroLogos(for items: [MediaSummary]) async {
    let provider = container.catalogProvider
    await withTaskGroup(of: (String, String?).self) { group in
      for item in items {
        group.addTask {
          let detail = try? await provider.fetchDetail(for: item.canonicalID)
          return (item.canonicalID.storageKey, detail?.logoPath)
        }
      }
      for await (key, logoPath) in group {
        if let logoPath {
          heroLogoPaths[key] = logoPath
        }
      }
    }
  }

  private func loadCuratedPlatformRows() async {
    let provider = container.catalogProvider
    let specs: [(id: String, title: String, subtitle: String, filter: DiscoverFilter)] = [
      ("netflix", "Netflix", L10n.t("Streaming Originals"), DiscoverFilter(kind: .tv, networkIDs: [213])),
      ("appletv", "Apple TV+", L10n.t("Streaming Originals"), DiscoverFilter(kind: .tv, networkIDs: [2552])),
      ("hbo", "HBO", L10n.t("Prestige Drama"), DiscoverFilter(kind: .tv, networkIDs: [49])),
      ("disney", "Disney+", L10n.t("Family & Franchises"), DiscoverFilter(kind: .tv, networkIDs: [2739])),
      ("anime", L10n.t("Anime Picks"), L10n.t("Japanese Animation"), DiscoverFilter(kind: .tv, genreIDs: [16], originalLanguage: "ja")),
    ]

    let rows: [(Int, CuratedRowData?)] = await withTaskGroup(of: (Int, CuratedRowData?).self) { group in
      for (index, spec) in specs.enumerated() {
        group.addTask {
          guard let page = try? await provider.discover(spec.filter), !page.items.isEmpty else {
            return (index, nil)
          }
          return (index, CuratedRowData(id: spec.id, title: spec.title, subtitle: spec.subtitle, items: page.items))
        }
      }
      var collected: [(Int, CuratedRowData?)] = []
      for await entry in group {
        collected.append(entry)
      }
      return collected
    }

    curatedPlatformRows = rows
      .sorted { $0.0 < $1.0 }
      .compactMap(\.1)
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
      // 未命中可用源时自然过渡至详情页展示源状态与简介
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
