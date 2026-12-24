#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import OlyPlaybackModel
import SwiftUI

struct HomeView: View {
  @Environment(AppContainer.self) private var container
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var continueWatching: [WatchProgress] = []
  @State private var trending: [MediaSummary] = []
  @State private var popularMovies: [MediaSummary] = []
  @State private var popularTV: [MediaSummary] = []
  @State private var topRatedMovies: [MediaSummary] = []
  @State private var isLoading = false
  @State private var errorMessage: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 28) {
        if !container.relayConfiguration.isConfigured {
          missingSecretBanner
        }

        if let errorMessage, trending.isEmpty {
          errorStateView(message: errorMessage)
        } else {
          if let hero = trending.first {
            heroBanner(hero)
          }

          if !continueWatching.isEmpty {
            continueWatchingRow
          }

          if !trending.isEmpty {
            carouselRow(title: "Trending This Week", items: trending)
          }
          if !popularMovies.isEmpty {
            carouselRow(title: "Popular Movies", items: popularMovies)
          }
          if !popularTV.isEmpty {
            carouselRow(title: "Popular TV Shows", items: popularTV)
          }
          if !topRatedMovies.isEmpty {
            carouselRow(title: "Top Rated Movies", items: topRatedMovies)
          }

          if isLoading && trending.isEmpty {
            ProgressView("Loading catalog...")
              .frame(maxWidth: .infinity, minHeight: 260)
          }
        }
      }
      .padding(24)
    }
    .navigationTitle("Home")
    .toolbar {
      ToolbarItem {
        Button {
          Task { await loadHome(force: true) }
        } label: {
          Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(isLoading)
      }
    }
    .task {
      if trending.isEmpty {
        await loadHome(force: false)
      }
    }
  }

  private var missingSecretBanner: some View {
    HStack(spacing: 12) {
      Image(systemName: "key.fill")
        .foregroundStyle(.orange)
      VStack(alignment: .leading, spacing: 2) {
        Text("Relay Signing Secret Not Configured")
          .font(.headline)
        Text("Copy Config/Relay.local.xcconfig.example to Config/Relay.local.xcconfig and set OLY_RELAY_SIGNING_SECRET, then rebuild.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer()
    }
    .padding(14)
    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private func heroBanner(_ item: MediaSummary) -> some View {
    ZStack(alignment: .bottomLeading) {
      RelayImageView(path: item.backdropPath ?? item.posterPath, size: .w1280)
        .frame(height: 320)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

      LinearGradient(
        colors: [.clear, .black.opacity(0.35), .black.opacity(0.85)],
        startPoint: .top,
        endPoint: .bottom
      )
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

      VStack(alignment: .leading, spacing: 8) {
        Text(item.title)
          .font(.largeTitle.weight(.bold))
          .foregroundStyle(.white)
          .lineLimit(2)

        if let overview = item.overview {
          Text(overview)
            .font(.callout)
            .foregroundStyle(.white.opacity(0.82))
            .lineLimit(2)
            .frame(maxWidth: 620, alignment: .leading)
        }

        HStack(spacing: 12) {
          Button {
            onSelectMedia(item.canonicalID)
          } label: {
            Label("View Details", systemImage: "play.fill")
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
        }
        .padding(.top, 4)
      }
      .padding(24)
    }
    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .onTapGesture {
      onSelectMedia(item.canonicalID)
    }
  }

  private var continueWatchingRow: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Continue Watching")
        .font(.title3.weight(.semibold))

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 14) {
          ForEach(continueWatching) { item in
            Button {
              onSelectMedia(item.canonicalID)
            } label: {
              VStack(alignment: .leading, spacing: 6) {
                HStack {
                  Image(systemName: item.canonicalID.kind == .movie ? "film" : "tv")
                    .foregroundStyle(Color.accentColor)
                  Text(continueTitle(for: item))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                  Spacer()
                }
                ProgressView(value: item.progressFraction)
                  .tint(Color.accentColor)
                Text("\(MediaMetadata.formatTime(item.positionSeconds)) / \(MediaMetadata.formatTime(item.durationSeconds))")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
              .padding(12)
              .frame(width: 220, alignment: .leading)
              .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 2)
      }
    }
  }

  private func continueTitle(for item: WatchProgress) -> String {
    if let s = item.seasonNumber, let e = item.episodeNumber {
      return "TV #\(item.canonicalID.tmdbID) · S\(s)·E\(e)"
    }
    return "Movie #\(item.canonicalID.tmdbID)"
  }

  private func carouselRow(title: String, items: [MediaSummary]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title)
        .font(.title3.weight(.semibold))

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 16) {
          ForEach(items) { item in
            Button {
              onSelectMedia(item.canonicalID)
            } label: {
              PosterCardView(item: item)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 4)
      }
    }
  }

  private func errorStateView(message: String) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "wifi.exclamationmark")
        .font(.system(size: 36))
        .foregroundStyle(.secondary)
      Text("Unable to Load Catalog")
        .font(.headline)
      Text(message)
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
        .frame(maxWidth: 420)
      HStack(spacing: 10) {
        Button("Retry") {
          Task { await loadHome(force: true) }
        }
        .buttonStyle(.borderedProminent)
        Button("Copy Error") {
          copyToPasteboard(message)
        }
        .buttonStyle(.bordered)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 280)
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
