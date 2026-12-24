import SwiftUI

struct MediaDetailView: View {
  @Environment(AppContainer.self) private var container
  let mediaID: CanonicalMediaID
  let onSelectMedia: (CanonicalMediaID) -> Void
  let onSelectPerson: (Int) -> Void

  @State private var detail: MediaDetail?
  @State private var selectedSeasonNumber: Int?
  @State private var seasonDetail: SeasonDetail?
  @State private var movieSourceSnapshot: SourceResolutionSnapshot?
  @State private var sourceNames: [UUID: String] = [:]
  @State private var preferredSourceID: UUID?
  @State private var activeEpisodeForPicker: EpisodeDetail?
  @State private var episodeSourceSnapshot: SourceResolutionSnapshot?
  @State private var activePlayback: PlaybackLaunchRequest?
  @State private var isInWatchlist = false
  @State private var isLoading = false
  @State private var isLoadingSeason = false
  @State private var errorMessage: String?

  var body: some View {
    ScrollView {
      if let detail {
        VStack(alignment: .leading, spacing: 26) {
          headerSection(detail)
          if detail.canonicalID.kind == .movie {
            SourcePickerSection(
              snapshot: movieSourceSnapshot,
              sourceNames: sourceNames,
              preferredSourceID: preferredSourceID,
              onPlayStream: { launchMoviePlayback($0, detail: detail) },
              onTogglePreferredSource: { togglePreferredSource($0, detail: detail) },
              onRefresh: { Task { await resolveMovieSources(for: detail) } }
            )
          }
          if let overview = detail.overview {
            VStack(alignment: .leading, spacing: 8) {
              Text("Overview")
                .font(.title3.weight(.semibold))
              Text(overview)
                .font(.body)
                .foregroundStyle(.secondary)
            }
          }
          if detail.canonicalID.kind == .tv, !detail.seasons.isEmpty {
            seasonsSection(detail)
          }
          if !detail.cast.isEmpty {
            castSection(detail.cast)
          }
          if !detail.recommendations.isEmpty {
            recommendationsSection(detail.recommendations)
          }
        }
        .padding(24)
      } else if isLoading {
        ProgressView("Loading details...")
          .frame(maxWidth: .infinity, minHeight: 320)
      } else if let errorMessage {
        ContentUnavailableView(
          "Unable to Load Details",
          systemImage: "exclamationmark.triangle",
          description: Text(errorMessage)
        )
      }
    }
    .navigationTitle(detail?.title ?? "Details")
    .task(id: mediaID) {
      await loadDetail()
    }
    .onChange(of: selectedSeasonNumber) { _, newValue in
      guard let season = newValue, mediaID.kind == .tv else { return }
      Task { await loadSeason(tvID: mediaID.tmdbID, seasonNumber: season) }
    }
    .sheet(item: $activeEpisodeForPicker) { episode in
      NavigationStack {
        ScrollView {
          SourcePickerSection(
            snapshot: episodeSourceSnapshot,
            sourceNames: sourceNames,
            preferredSourceID: preferredSourceID,
            onPlayStream: { stream in
              activeEpisodeForPicker = nil
              if let detail {
                launchEpisodePlayback(stream, detail: detail, episode: episode)
              }
            },
            onTogglePreferredSource: { sourceID in
              if let detail {
                togglePreferredSource(sourceID, detail: detail)
              }
            },
            onRefresh: {
              if let detail {
                Task { await resolveEpisodeSources(for: detail, episode: episode) }
              }
            }
          )
          .padding(20)
        }
        .navigationTitle("S\(episode.seasonNumber)·E\(episode.episodeNumber) \(episode.name)")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close") { activeEpisodeForPicker = nil }
          }
        }
      }
      #if os(macOS)
      .frame(minWidth: 520, minHeight: 360)
      #endif
    }
    #if os(macOS)
    .sheet(item: $activePlayback) { request in
      TheaterPlayerView(launchRequest: request, container: container)
    }
    #else
    .fullScreenCover(item: $activePlayback) { request in
      TheaterPlayerView(launchRequest: request, container: container)
    }
    #endif
  }

  private func headerSection(_ detail: MediaDetail) -> some View {
    ZStack(alignment: .bottomLeading) {
      RelayImageView(path: detail.backdropPath ?? detail.posterPath, size: .w1280)
        .frame(height: 340)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

      LinearGradient(
        colors: [.clear, .black.opacity(0.45), .black.opacity(0.88)],
        startPoint: .top,
        endPoint: .bottom
      )
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

      HStack(alignment: .bottom, spacing: 20) {
        RelayImageView(path: detail.posterPath, size: .w500)
          .frame(width: 140, height: 210)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          .shadow(radius: 10)

        VStack(alignment: .leading, spacing: 8) {
          Text(detail.title)
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(.white)

          if let tagline = detail.tagline {
            Text(tagline)
              .font(.callout.italic())
              .foregroundStyle(.white.opacity(0.75))
          }

          HStack(spacing: 10) {
            if let year = detail.releaseYear {
              Text(String(year))
            }
            if let runtime = detail.runtimeMinutes, runtime > 0 {
              Text("\(runtime) min")
            }
            if let rating = detail.voteAverage, rating > 0 {
              Label(String(format: "%.1f", rating), systemImage: "star.fill")
                .foregroundStyle(.yellow)
            }
            ForEach(detail.genres.prefix(4)) { genre in
              Text(genre.name)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(.white.opacity(0.16), in: Capsule())
            }
          }
          .font(.callout)
          .foregroundStyle(.white.opacity(0.88))

          Button {
            toggleWatchlist(detail: detail)
          } label: {
            Label(
              isInWatchlist ? "In Watchlist" : "Add to Watchlist",
              systemImage: isInWatchlist ? "bookmark.fill" : "bookmark"
            )
          }
          .buttonStyle(.bordered)
          .tint(.white)
          .padding(.top, 4)
        }
      }
      .padding(24)
    }
  }

  private func seasonsSection(_ detail: MediaDetail) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Episodes")
          .font(.title3.weight(.semibold))
        Spacer()
        Picker("Season", selection: Binding(
          get: { selectedSeasonNumber ?? detail.seasons.first?.seasonNumber ?? 1 },
          set: { selectedSeasonNumber = $0 }
        )) {
          ForEach(detail.seasons) { season in
            Text(season.name).tag(season.seasonNumber)
          }
        }
        .frame(maxWidth: 220)
      }

      if isLoadingSeason {
        ProgressView()
          .frame(maxWidth: .infinity, minHeight: 80)
      } else if let episodes = seasonDetail?.episodes {
        VStack(spacing: 12) {
          ForEach(episodes) { episode in
            HStack(alignment: .top, spacing: 14) {
              RelayImageView(path: episode.stillPath, size: .w780, placeholderSymbol: "play.rectangle")
                .frame(width: 176, height: 99)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

              VStack(alignment: .leading, spacing: 4) {
                HStack {
                  Text("E\(episode.episodeNumber) · \(episode.name)")
                    .font(.headline)
                  Spacer()
                  if let runtime = episode.runtimeMinutes, runtime > 0 {
                    Text("\(runtime) min")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                }
                if let overview = episode.overview {
                  Text(overview)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                }

                HStack {
                  Spacer()
                  Button {
                    activeEpisodeForPicker = episode
                    Task { await resolveEpisodeSources(for: detail, episode: episode) }
                  } label: {
                    Label("Sources", systemImage: "play.fill")
                  }
                  .buttonStyle(.borderedProminent)
                  .controlSize(.small)
                }
              }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          }
        }
      }
    }
  }

  private func castSection(_ cast: [CastMember]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Cast")
        .font(.title3.weight(.semibold))

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 14) {
          ForEach(cast) { person in
            Button {
              onSelectPerson(person.id)
            } label: {
              VStack(spacing: 6) {
                RelayImageView(path: person.profilePath, size: .w185, placeholderSymbol: "person.fill")
                  .frame(width: 84, height: 84)
                  .clipShape(Circle())
                Text(person.name)
                  .font(.caption.weight(.medium))
                  .lineLimit(1)
                if let character = person.character {
                  Text(character)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
              }
              .frame(width: 96)
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
  }

  private func recommendationsSection(_ items: [MediaSummary]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("More Like This")
        .font(.title3.weight(.semibold))

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 16) {
          ForEach(items) { item in
            Button {
              onSelectMedia(item.canonicalID)
            } label: {
              PosterCardView(item: item, width: 136)
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
  }

  private func loadDetail() async {
    isLoading = true
    errorMessage = nil
    seasonDetail = nil
    defer { isLoading = false }

    do {
      let loaded = try await container.catalogProvider.fetchDetail(for: mediaID)
      detail = loaded
      let entry = try? container.store.watchlistEntry(for: loaded.canonicalID)
      preferredSourceID = entry?.preferredSourceID
      isInWatchlist = entry?.isInWatchlist ?? false
      if loaded.canonicalID.kind == .movie {
        await resolveMovieSources(for: loaded)
      } else if loaded.canonicalID.kind == .tv {
        let initialSeason = loaded.seasons.first(where: { $0.seasonNumber > 0 })?.seasonNumber
          ?? loaded.seasons.first?.seasonNumber
        selectedSeasonNumber = initialSeason
        if let initialSeason {
          await loadSeason(tvID: loaded.canonicalID.tmdbID, seasonNumber: initialSeason)
        }
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func resolveMovieSources(for detail: MediaDetail) async {
    let pairs = await container.loadEnabledSourceCredentials()
    sourceNames = Dictionary(uniqueKeysWithValues: pairs.map { ($0.config.id, $0.config.displayName) })
    let stream = await container.sourceAggregator.resolveStreams(
      context: detail.lookupContext,
      sources: pairs,
      preferredSourceID: preferredSourceID
    )
    for await snapshot in stream {
      guard !Task.isCancelled else { break }
      movieSourceSnapshot = snapshot
    }
  }

  private func resolveEpisodeSources(for detail: MediaDetail, episode: EpisodeDetail) async {
    episodeSourceSnapshot = nil
    let pairs = await container.loadEnabledSourceCredentials()
    sourceNames = Dictionary(uniqueKeysWithValues: pairs.map { ($0.config.id, $0.config.displayName) })
    let stream = await container.sourceAggregator.resolveStreams(
      context: detail.lookupContext,
      season: episode.seasonNumber,
      episode: episode.episodeNumber,
      sources: pairs,
      preferredSourceID: preferredSourceID
    )
    for await snapshot in stream {
      guard !Task.isCancelled else { break }
      episodeSourceSnapshot = snapshot
    }
  }

  private func togglePreferredSource(_ sourceID: UUID, detail: MediaDetail) {
    let next: UUID? = (preferredSourceID == sourceID) ? nil : sourceID
    preferredSourceID = next
    _ = try? container.store.setPreferredSource(
      next,
      for: detail.canonicalID,
      titleSnapshot: detail.title,
      posterPathSnapshot: detail.posterPath
    )
  }

  private func launchMoviePlayback(_ stream: ResolvedStream, detail: MediaDetail) {
    let allStreams = movieSourceSnapshot?.streams ?? [stream]
    activePlayback = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: nil,
      episodeNumber: nil,
      episodeTitle: nil,
      initialStream: stream,
      availableStreams: allStreams
    )
  }

  private func launchEpisodePlayback(_ stream: ResolvedStream, detail: MediaDetail, episode: EpisodeDetail) {
    let allStreams = episodeSourceSnapshot?.streams ?? [stream]
    activePlayback = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: episode.seasonNumber,
      episodeNumber: episode.episodeNumber,
      episodeTitle: episode.name,
      seasonEpisodes: seasonDetail?.episodes ?? [episode],
      initialStream: stream,
      availableStreams: allStreams
    )
  }

  private func toggleWatchlist(detail: MediaDetail) {
    let next = !isInWatchlist
    isInWatchlist = next
    _ = try? container.store.setWatchlist(
      next,
      for: detail.canonicalID,
      titleSnapshot: detail.title,
      posterPathSnapshot: detail.posterPath
    )
  }

  private func loadSeason(tvID: Int, seasonNumber: Int) async {
    isLoadingSeason = true
    defer { isLoadingSeason = false }
    seasonDetail = try? await container.catalogProvider.fetchSeasonDetail(
      tvID: tvID,
      seasonNumber: seasonNumber
    )
  }
}
