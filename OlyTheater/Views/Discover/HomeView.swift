#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import OlyPlaybackModel
import SwiftUI

struct HomeView: View {
  @Environment(AppContainer.self) private var container
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var continueWatching: [WatchProgress] = []
  @State private var trending: [MediaSummary] = []
  @State private var popularMovies: [MediaSummary] = []
  @State private var popularTV: [MediaSummary] = []
  @State private var topRatedMovies: [MediaSummary] = []
  @State private var heroIndex = 0
  @State private var isLoading = false
  @State private var errorMessage: String?

  private var heroCandidates: [MediaSummary] {
    Array(trending.prefix(5))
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
          if !container.relayConfiguration.isConfigured {
            missingSecretBanner
              .padding(.horizontal, horizontalPadding)
              .padding(.top, 12)
          }

          if let errorMessage, trending.isEmpty {
            errorStateView(message: errorMessage)
              .padding(.horizontal, horizontalPadding)
          } else {
            if !heroCandidates.isEmpty {
              heroShowcase
                .padding(.horizontal, horizontalPadding)
                .padding(.top, 8)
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
            }
          }
        }
        .padding(.bottom, 36)
      }
      .refreshable {
        await loadHome(force: true)
      }
    }
    .navigationTitle(L10n.t("Home"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem {
        Button {
          Task { await loadHome(force: true) }
        } label: {
          Image(systemName: "arrow.clockwise")
            .foregroundStyle(TheaterTheme.textPrimary.opacity(0.85))
        }
        .disabled(isLoading)
      }
    }
    .task(id: appLanguageRaw) {
      await loadHome(force: true)
    }
  }

  private var heroShowcase: some View {
    let active = heroCandidates[min(heroIndex, heroCandidates.count - 1)]
    let heroHeight: CGFloat = {
      #if os(iOS)
      360
      #else
      420
      #endif
    }()

    return ZStack(alignment: .bottomLeading) {
      RelayImageView(path: active.backdropPath ?? active.posterPath, size: .w1280)
        .frame(height: heroHeight)

      TheaterTheme.heroScrim
      #if os(macOS)
      TheaterTheme.horizontalHeroScrim
      #endif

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
          .shadow(color: .black.opacity(0.45), radius: 8, y: 3)

        if let overview = active.overview {
          Text(overview)
            .font(.system(size: 13.5))
            .foregroundStyle(.white.opacity(0.82))
            .lineLimit(2)
            .frame(maxWidth: 560, alignment: .leading)
        }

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
                  withAnimation(.easeInOut(duration: 0.25)) {
                    heroIndex = idx
                  }
                } label: {
                  Capsule()
                    .fill(idx == heroIndex ? Color.white : Color.white.opacity(0.35))
                    .frame(width: idx == heroIndex ? 20 : 6, height: 6)
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
        .padding(.top, 4)
      }
      .padding(heroPadding)
    }
    .frame(height: heroHeight)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 1)
    )
    .shadow(color: TheaterTheme.shadowColor, radius: 22, y: 12)
    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .onTapGesture {
      onSelectMedia(active.canonicalID)
    }
  }

  private var heroTitleSize: CGFloat {
    #if os(iOS)
    26
    #else
    36
    #endif
  }

  private var heroPadding: CGFloat {
    #if os(iOS)
    18
    #else
    28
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
              PosterCardView(item: item, width: posterWidth)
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

  private func copyToPasteboard(_ text: String) {
    #if canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #elseif canImport(UIKit)
    UIPasteboard.general.string = text
    #endif
  }
}
