import OlyPlaybackModel
import SwiftUI

struct MediaDetailView: View {
  @Environment(AppContainer.self) private var container
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #endif

  let mediaID: CanonicalMediaID
  let onSelectMedia: (CanonicalMediaID) -> Void
  let onSelectPerson: (Int) -> Void

  @State private var detail: MediaDetail?
  @State private var selectedSeasonNumber: Int?
  @State private var seasonDetail: SeasonDetail?
  @State private var movieSourceSnapshot: SourceResolutionSnapshot?
  @State private var sourceNames: [UUID: String] = [:]
  @State private var preferredSourceID: UUID?
  @State private var progressByKey: [String: WatchProgress] = [:]
  @State private var activeEpisodeForPicker: EpisodeDetail?
  @State private var episodeSourceSnapshot: SourceResolutionSnapshot?
  @State private var isResolvingQuickEpisode = false
  @State private var quickPlayAlertMessage: String?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif
  @State private var isInWatchlist = false
  @State private var isLoading = false
  @State private var isLoadingSeason = false
  @State private var errorMessage: String?

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    28
    #endif
  }

  var body: some View {
    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        if let detail {
          VStack(alignment: .leading, spacing: 28) {
            heroHeader(detail)

            VStack(alignment: .leading, spacing: 28) {
              if let quickPlayAlertMessage {
                HStack(spacing: 8) {
                  Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(TheaterTheme.hdrAmber)
                  Text(quickPlayAlertMessage)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                  Spacer()
                }
                .padding(12)
                .background(TheaterTheme.hdrAmber.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              }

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
                VStack(alignment: .leading, spacing: 10) {
                  CinemaSectionHeader(title: "Synopsis")
                  Text(overview)
                    .font(.system(size: 14.5))
                    .lineSpacing(4)
                    .foregroundStyle(.white.opacity(0.76))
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
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, 40)
          }
        } else if isLoading {
          VStack(spacing: 12) {
            ProgressView().tint(.white)
            Text("Loading title details...")
              .font(.callout)
              .foregroundStyle(.white.opacity(0.6))
          }
          .frame(maxWidth: .infinity, minHeight: 360)
        } else if let errorMessage {
          ContentUnavailableView(
            "Unable to Load Details",
            systemImage: "exclamationmark.triangle",
            description: Text(errorMessage)
          )
        }
      }
      .ignoresSafeArea(edges: .top)
    }
    .navigationTitle(detail?.title ?? "")
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: mediaID) {
      await loadDetail()
    }
    .onChange(of: selectedSeasonNumber) { _, newValue in
      guard let season = newValue, mediaID.kind == .tv else { return }
      Task { await loadSeason(tvID: mediaID.tmdbID, seasonNumber: season) }
    }
    .sheet(item: $activeEpisodeForPicker) { episode in
      NavigationStack {
        ZStack {
          TheaterCanvasBackground()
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
        }
        .navigationTitle("S\(episode.seasonNumber)·E\(episode.episodeNumber) \(episode.name)")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close") { activeEpisodeForPicker = nil }
          }
        }
      }
      .preferredColorScheme(.dark)
      #if os(macOS)
      .frame(minWidth: 540, minHeight: 400)
      #endif
    }
    #if os(iOS)
    .fullScreenCover(item: $activePlayback) { request in
      TheaterPlayerView(launchRequest: request, container: container)
        .environment(container)
        .onDisappear {
          refreshLocalProgress()
        }
    }
    #endif
  }

  // MARK: - Hero Header

  private func heroHeader(_ detail: MediaDetail) -> some View {
    let heroHeight: CGFloat = {
      #if os(iOS)
      420
      #else
      460
      #endif
    }()

    return ZStack(alignment: .bottomLeading) {
      RelayImageView(path: detail.backdropPath ?? detail.posterPath, size: .w1280)
        .frame(height: heroHeight)

      TheaterTheme.heroScrim
      #if os(macOS)
      TheaterTheme.horizontalHeroScrim
      #endif

      HStack(alignment: .bottom, spacing: 24) {
        #if os(macOS)
        RelayImageView(path: detail.posterPath, size: .w500)
          .frame(width: 162, height: 243)
          .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
          )
          .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
        #endif

        VStack(alignment: .leading, spacing: 10) {
          if let logoPath = detail.logoPath {
            RelayImageView(path: logoPath, size: .w500, contentMode: .fit, placeholderSymbol: "sparkles.tv")
              .frame(maxWidth: 320, maxHeight: 84, alignment: .leading)
          } else {
            Text(detail.title)
              .font(.system(size: heroTitleSize, weight: .heavy, design: .rounded))
              .foregroundStyle(.white)
              .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
          }

          if let tagline = detail.tagline {
            Text(tagline)
              .font(.system(size: 13.5, weight: .medium).italic())
              .foregroundStyle(.white.opacity(0.76))
              .lineLimit(2)
          }

          // 元数据与类型胶囊行
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              if let rating = detail.voteAverage, rating > 0 {
                CinemaSpecBadge(text: "★ \(String(format: "%.1f", rating))", tint: TheaterTheme.cinemaGold)
              }
              if let year = detail.releaseYear {
                CinemaSpecBadge(text: String(year), tint: .white)
              }
              if let runtime = detail.runtimeMinutes, runtime > 0 {
                CinemaSpecBadge(text: "\(runtime) MIN", tint: .white)
              }
              ForEach(detail.genres.prefix(4)) { genre in
                CinemaSpecBadge(text: genre.name, tint: TheaterTheme.accentBlue)
              }
            }
          }

          // 主操作按钮行
          HStack(spacing: 12) {
            primaryActionButton(for: detail)

            Button {
              toggleWatchlist(detail: detail)
            } label: {
              Label(
                isInWatchlist ? "Saved" : "Watchlist",
                systemImage: isInWatchlist ? "bookmark.fill" : "bookmark"
              )
            }
            .buttonStyle(CinemaGlassButtonStyle(isActive: isInWatchlist))
          }
          .padding(.top, 4)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, horizontalPadding)
      .padding(.bottom, 22)
    }
    .frame(height: heroHeight)
  }

  @ViewBuilder
  private func primaryActionButton(for detail: MediaDetail) -> some View {
    if detail.canonicalID.kind == .movie {
      let savedProgress = progressByKey[detail.canonicalID.progressKey()]
      if let best = movieSourceSnapshot?.streams.first {
        Button {
          launchMoviePlayback(best, detail: detail)
        } label: {
          if let savedProgress, !savedProgress.isWatched, savedProgress.positionSeconds > 5 {
            Label("Resume · \(MediaMetadata.formatTime(savedProgress.positionSeconds))", systemImage: "play.fill")
          } else {
            Label("Play · \(best.sourceName)", systemImage: "play.fill")
          }
        }
        .buttonStyle(CinemaPrimaryButtonStyle())
      } else if movieSourceSnapshot?.isFinished == false {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small).tint(.black)
          Text("Finding Sources...")
        }
        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
        .foregroundStyle(.black)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.82), in: Capsule())
      } else {
        Button {
          Task { await resolveMovieSources(for: detail) }
        } label: {
          Label("Retry Sources", systemImage: "arrow.clockwise")
        }
        .buttonStyle(CinemaGlassButtonStyle())
      }
    } else if let targetEpisode = recommendedTVEpisode(for: detail) {
      let epProgress = progressByKey[detail.canonicalID.progressKey(season: targetEpisode.seasonNumber, episode: targetEpisode.episodeNumber)]
      Button {
        Task { await quickPlayEpisode(targetEpisode, detail: detail) }
      } label: {
        if isResolvingQuickEpisode {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(.black)
            Text("Loading S\(targetEpisode.seasonNumber)·E\(targetEpisode.episodeNumber)...")
          }
        } else if let epProgress, !epProgress.isWatched, epProgress.positionSeconds > 5 {
          Label("Resume S\(targetEpisode.seasonNumber)·E\(targetEpisode.episodeNumber)", systemImage: "play.fill")
        } else {
          Label("Play S\(targetEpisode.seasonNumber)·E\(targetEpisode.episodeNumber)", systemImage: "play.fill")
        }
      }
      .buttonStyle(CinemaPrimaryButtonStyle())
      .disabled(isResolvingQuickEpisode)
    }
  }

  private var heroTitleSize: CGFloat {
    #if os(iOS)
    28
    #else
    38
    #endif
  }

  // MARK: - Seasons & Episodes

  private func seasonsSection(_ detail: MediaDetail) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      CinemaSectionHeader(
        title: "Episodes",
        subtitle: seasonDetail.map { "\($0.episodes.count) episodes" }
      )

      // 季胶囊切换条
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(detail.seasons) { season in
            let isSelected = (selectedSeasonNumber ?? detail.seasons.first?.seasonNumber) == season.seasonNumber
            Button {
              selectedSeasonNumber = season.seasonNumber
            } label: {
              Text(season.name)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(isSelected ? Color.black : .white.opacity(0.78))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                  Capsule()
                    .fill(isSelected ? Color.white : TheaterTheme.surfaceCard)
                    .overlay(
                      Capsule().strokeBorder(isSelected ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                    )
                )
            }
            .buttonStyle(.plain)
          }
        }
      }

      if isLoadingSeason {
        ProgressView()
          .tint(.white)
          .frame(maxWidth: .infinity, minHeight: 100)
      } else if let episodes = seasonDetail?.episodes {
        VStack(spacing: 12) {
          ForEach(episodes) { episode in
            episodeCard(episode, detail: detail)
          }
        }
      }
    }
  }

  private func episodeCard(_ episode: EpisodeDetail, detail: MediaDetail) -> some View {
    let key = detail.canonicalID.progressKey(season: episode.seasonNumber, episode: episode.episodeNumber)
    let progress = progressByKey[key]
    let thumbWidth: CGFloat = {
      #if os(iOS)
      132
      #else
      196
      #endif
    }()

    return HStack(alignment: .top, spacing: 14) {
      ZStack(alignment: .bottomLeading) {
        RelayImageView(path: episode.stillPath ?? detail.backdropPath, size: .w780, placeholderSymbol: "play.rectangle")
          .frame(width: thumbWidth, height: thumbWidth * 9 / 16)

        LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)

        if let progress, progress.isWatched {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 15))
            .foregroundStyle(TheaterTheme.successGreen)
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        } else if let progress, progress.positionSeconds > 5 {
          GeometryReader { geo in
            ZStack(alignment: .leading) {
              Capsule().fill(Color.white.opacity(0.28))
              Capsule()
                .fill(TheaterTheme.accentBlue)
                .frame(width: max(geo.size.width * progress.progressFraction, 4))
            }
          }
          .frame(height: 3.5)
          .padding(7)
        }
      }
      .frame(width: thumbWidth, height: thumbWidth * 9 / 16)
      .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))

      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline) {
          Text("E\(episode.episodeNumber) · \(episode.name)")
            .font(.system(size: 14.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(2)
          Spacer(minLength: 8)
          if let runtime = episode.runtimeMinutes, runtime > 0 {
            Text("\(runtime)m")
              .font(.caption.monospacedDigit())
              .foregroundStyle(.white.opacity(0.55))
          }
        }

        if let overview = episode.overview {
          Text(overview)
            .font(.system(size: 12.5))
            .foregroundStyle(.white.opacity(0.62))
            .lineLimit(2)
        }

        HStack(spacing: 8) {
          Button {
            Task { await quickPlayEpisode(episode, detail: detail) }
          } label: {
            Label("Play", systemImage: "play.fill")
          }
          .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
          .disabled(isResolvingQuickEpisode)

          Button {
            activeEpisodeForPicker = episode
            Task { await resolveEpisodeSources(for: detail, episode: episode) }
          } label: {
            Label("Sources", systemImage: "server.rack")
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))

          Spacer()
        }
        .padding(.top, 2)
      }
    }
    .padding(12)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
  }

  // MARK: - Cast & Recommendations

  private func castSection(_ cast: [CastMember]) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      CinemaSectionHeader(title: "Cast & Crew")

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 16) {
          ForEach(cast) { person in
            Button {
              onSelectPerson(person.id)
            } label: {
              VStack(spacing: 7) {
                RelayImageView(path: person.profilePath, size: .w185, placeholderSymbol: "person.fill")
                  .frame(width: 82, height: 82)
                  .clipShape(Circle())
                  .overlay(Circle().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 1))
                Text(person.name)
                  .font(.system(size: 12, weight: .semibold, design: .rounded))
                  .foregroundStyle(.white)
                  .lineLimit(1)
                if let character = person.character {
                  Text(character)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.52))
                    .lineLimit(1)
                }
              }
              .frame(width: 96)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 2)
      }
    }
  }

  private func recommendationsSection(_ items: [MediaSummary]) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      CinemaSectionHeader(title: "More Like This")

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
        .padding(.vertical, 4)
      }
    }
  }

  // MARK: - Data & Playback Actions

  private func loadDetail() async {
    isLoading = true
    errorMessage = nil
    quickPlayAlertMessage = nil
    seasonDetail = nil
    defer { isLoading = false }

    do {
      let loaded = try await container.catalogProvider.fetchDetail(for: mediaID)
      detail = loaded
      let entry = try? container.store.watchlistEntry(for: loaded.canonicalID)
      preferredSourceID = entry?.preferredSourceID
      isInWatchlist = entry?.isInWatchlist ?? false
      refreshLocalProgress()

      if loaded.canonicalID.kind == .movie {
        await resolveMovieSources(for: loaded)
      } else if loaded.canonicalID.kind == .tv {
        let lastPlayedSeason = progressByKey.values
          .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
          .first?.seasonNumber
        let initialSeason = lastPlayedSeason
          ?? loaded.seasons.first(where: { $0.seasonNumber > 0 })?.seasonNumber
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

  private func refreshLocalProgress() {
    guard let list = try? container.store.allProgress(for: mediaID) else { return }
    progressByKey = Dictionary(uniqueKeysWithValues: list.map { ($0.progressKey, $0) })
  }

  private func recommendedTVEpisode(for detail: MediaDetail) -> EpisodeDetail? {
    guard let episodes = seasonDetail?.episodes, !episodes.isEmpty else { return nil }
    // 优先找本季正在观看但未看完的集
    if let inProgress = episodes.first(where: { ep in
      let key = detail.canonicalID.progressKey(season: ep.seasonNumber, episode: ep.episodeNumber)
      if let p = progressByKey[key] { return !p.isWatched && p.positionSeconds > 5 }
      return false
    }) {
      return inProgress
    }
    // 其次找本季第一集未看的集
    if let firstUnwatched = episodes.first(where: { ep in
      let key = detail.canonicalID.progressKey(season: ep.seasonNumber, episode: ep.episodeNumber)
      return progressByKey[key]?.isWatched != true
    }) {
      return firstUnwatched
    }
    return episodes.first
  }

  private func loadSeason(tvID: Int, seasonNumber: Int) async {
    isLoadingSeason = true
    defer { isLoadingSeason = false }
    seasonDetail = try? await container.catalogProvider.fetchSeasonDetail(
      tvID: tvID,
      seasonNumber: seasonNumber
    )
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

  private func quickPlayEpisode(_ episode: EpisodeDetail, detail: MediaDetail) async {
    isResolvingQuickEpisode = true
    quickPlayAlertMessage = nil
    defer { isResolvingQuickEpisode = false }

    let pairs = await container.loadEnabledSourceCredentials()
    guard !pairs.isEmpty else {
      quickPlayAlertMessage = "No enabled Emby sources. Add a server in Sources first."
      return
    }
    sourceNames = Dictionary(uniqueKeysWithValues: pairs.map { ($0.config.id, $0.config.displayName) })
    let seq = await container.sourceAggregator.resolveStreams(
      context: detail.lookupContext,
      season: episode.seasonNumber,
      episode: episode.episodeNumber,
      sources: pairs,
      preferredSourceID: preferredSourceID
    )
    var finalStreams: [ResolvedStream] = []
    for await snap in seq {
      finalStreams = snap.streams
      if snap.isFinished { break }
    }
    guard let best = finalStreams.first else {
      quickPlayAlertMessage = "No matching stream found for S\(episode.seasonNumber)·E\(episode.episodeNumber)."
      return
    }
    let request = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: episode.seasonNumber,
      episodeNumber: episode.episodeNumber,
      episodeTitle: episode.name,
      seasonEpisodes: seasonDetail?.episodes ?? [episode],
      initialStream: best,
      availableStreams: finalStreams
    )
    presentPlayer(request)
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
    let request = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: nil,
      episodeNumber: nil,
      episodeTitle: nil,
      initialStream: stream,
      availableStreams: allStreams
    )
    presentPlayer(request)
  }

  private func launchEpisodePlayback(_ stream: ResolvedStream, detail: MediaDetail, episode: EpisodeDetail) {
    let allStreams = episodeSourceSnapshot?.streams ?? [stream]
    let request = PlaybackLaunchRequest(
      media: detail,
      seasonNumber: episode.seasonNumber,
      episodeNumber: episode.episodeNumber,
      episodeTitle: episode.name,
      seasonEpisodes: seasonDetail?.episodes ?? [episode],
      initialStream: stream,
      availableStreams: allStreams
    )
    presentPlayer(request)
  }

  private func presentPlayer(_ request: PlaybackLaunchRequest) {
    #if os(macOS)
    let id = container.registerPlaybackRequest(request)
    openWindow(id: "theater-player", value: id)
    #else
    activePlayback = request
    #endif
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
}
