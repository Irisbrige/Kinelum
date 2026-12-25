#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import OlyPlaybackModel
import SwiftUI

struct HomeView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.colorScheme) private var colorScheme
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #elseif os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  #endif
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var continueWatching: [WatchProgress] = []
  @State private var trending: [MediaSummary] = []
  @State private var popularMovies: [MediaSummary] = []
  @State private var popularTV: [MediaSummary] = []
  @State private var topRatedMovies: [MediaSummary] = []
  @State private var heroIndex = 0
  @State private var heroScrollIndex: Int? = 0
  @State private var isLoading = false
  @State private var errorMessage: String?
  @State private var quickPlayAlertMessage: String?
  @State private var isNavBarOverHero = true
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif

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
      Task {
        continueWatching = await container.loadMergedContinueWatching(limit: 15)
      }
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await loadHome(force: true) }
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
        // 仅封面图片参与横向滑动，并附带视差效果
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

        // 固定暗角遮罩（不随图片横向移动，且不拦截滑动手势）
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

        // 固定位置的前景信息层，切换节目时仅在原地平滑更新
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

          Text(active.title)
            .font(.system(size: heroTitleSize, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(2)
            .shadow(color: .black.opacity(0.5), radius: 10, y: 3)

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

      HStack(spacing: 12) {
        Button {
          onSelectMedia(active.canonicalID)
        } label: {
          Label(L10n.t("Watch Now"), systemImage: "play.fill")
        }
        .buttonStyle(CinemaPrimaryButtonStyle(onBackdrop: true))

        Button {
          onSelectMedia(active.canonicalID)
        } label: {
          Label(L10n.t("Details"), systemImage: "info.circle")
        }
        .buttonStyle(CinemaGlassButtonStyle(onBackdrop: true))

        Spacer()

        // 轮播切换指示器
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

  private func loadHome(force: Bool) async {
    guard force || !isLoading else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    let provider = container.catalogProvider
    async let mergedContinue = container.loadMergedContinueWatching(limit: 15)
    do {
      async let t = provider.fetchTrending(kind: nil, timeWindow: "week", page: 1)
      async let pm = provider.fetchMovieList(category: "popular", page: 1)
      async let pt = provider.fetchTVList(category: "popular", page: 1)
      async let tr = provider.fetchMovieList(category: "top_rated", page: 1)

      let (tRes, pmRes, ptRes, trRes) = try await (t, pm, pt, tr)
      trending = tRes.items
      popularMovies = pmRes.items
      popularTV = ptRes.items
      topRatedMovies = trRes.items
    } catch {
      errorMessage = error.localizedDescription
    }
    continueWatching = await mergedContinue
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
