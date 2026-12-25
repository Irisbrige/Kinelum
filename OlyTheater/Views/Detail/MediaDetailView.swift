import OlyPlaybackModel
import SwiftUI

struct MediaDetailView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  @Environment(\.openURL) private var openURL
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  #endif
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #endif

  let mediaID: CanonicalMediaID
  let onSelectMedia: (CanonicalMediaID) -> Void
  let onSelectPerson: (Int) -> Void
  var onSelectCollection: ((Int) -> Void)? = nil

  @State private var detail: MediaDetail?
  @State private var selectedSeasonNumber: Int?
  @State private var seasonDetail: SeasonDetail?
  @State private var seasonSourceSnapshot: SeasonSourceResolutionSnapshot?
  @State private var movieSourceSnapshot: SourceResolutionSnapshot?
  @State private var sourceNames: [UUID: String] = [:]
  @State private var preferredSourceID: UUID?
  @State private var progressByKey: [String: WatchProgress] = [:]
  @State private var activeEpisodeForPicker: EpisodeDetail?
  @State private var episodeSourceSnapshot: SourceResolutionSnapshot?
  @State private var reauthSourceMode: EmbySourceEditorSheet.Mode?
  @State private var isResolvingQuickEpisode = false
  @State private var quickPlayAlertMessage: String?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif
  @State private var isInWatchlist = false
  @State private var isFavorite = false
  @State private var isLoading = false
  @State private var isLoadingSeason = false
  @State private var errorMessage: String?
  @State private var isNavBarOverHero = true

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  private var isOverImmersiveHero: Bool {
    detail != nil && isNavBarOverHero
  }

  private var heroHeight: CGFloat {
    #if os(iOS)
    horizontalSizeClass == .compact ? 540 : 520
    #else
    520
    #endif
  }

  private var topFallbackPadding: CGFloat {
    #if os(iOS)
    104
    #else
    72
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
                    .foregroundStyle(TheaterTheme.textPrimary)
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
                  onRefresh: { Task { await resolveMovieSources(for: detail, forceRefresh: true) } },
                  onReauthenticateSource: { openReauthSheet(for: $0) }
                )
              }

              if !detail.directorsOrCreators.isEmpty {
                directorsOrCreatorsSection(detail)
              }

              if let overview = detail.overview {
                VStack(alignment: .leading, spacing: 10) {
                  CinemaSectionHeader(title: L10n.t("Synopsis"))
                  Text(overview)
                    .font(.system(size: 14.5))
                    .lineSpacing(4)
                    .foregroundStyle(TheaterTheme.textSecondary)
                }
              }

              if let collection = detail.collection, onSelectCollection != nil {
                collectionBannerCard(collection)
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
            ProgressView()
            Text(L10n.t("Loading title details..."))
              .font(.callout)
              .foregroundStyle(TheaterTheme.textSecondary)
          }
          .frame(maxWidth: .infinity, minHeight: 360)
          .padding(.top, topFallbackPadding)
        } else if let errorMessage {
          ContentUnavailableView(
            L10n.t("Unable to Load Details"),
            systemImage: "exclamationmark.triangle",
            description: Text(errorMessage)
          )
          .padding(.top, topFallbackPadding)
        }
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
    }
    #if os(iOS)
    .navigationTitle(isOverImmersiveHero ? "" : (detail?.title ?? ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    .toolbarColorScheme(isOverImmersiveHero ? .dark : nil, for: .navigationBar)
    #else
    .navigationTitle(detail?.title ?? "")
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    #endif
    .task(id: "\(mediaID.storageKey)-\(appLanguageRaw)") {
      await loadDetail()
    }
    .onChange(of: container.watchDataRevision) { _, _ in
      refreshLocalProgress()
      if let loaded = detail {
        let entry = try? container.store.watchlistEntry(for: loaded.canonicalID)
        isInWatchlist = entry?.isInWatchlist ?? false
        isFavorite = entry?.isFavorite ?? false
        preferredSourceID = entry?.preferredSourceID
      }
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await loadDetail() }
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
                  Task { await resolveEpisodeSources(for: detail, episode: episode, forceRefresh: true) }
                }
              },
              onReauthenticateSource: { openReauthSheet(for: $0) }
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
            Button(L10n.t("Close")) { activeEpisodeForPicker = nil }
          }
        }
      }
      .preferredColorScheme(appearanceMode.preferredColorScheme)
      #if os(macOS)
      .frame(minWidth: 540, minHeight: 400)
      #endif
    }
    .sheet(item: $reauthSourceMode) { mode in
      EmbySourceEditorSheet(mode: mode) {
        if let detail {
          Task {
            if detail.canonicalID.kind == .movie {
              await resolveMovieSources(for: detail, forceRefresh: true)
            } else if let season = selectedSeasonNumber {
              await resolveSeasonSources(for: detail, seasonNumber: season, forceRefresh: true)
              if let ep = activeEpisodeForPicker {
                await resolveEpisodeSources(for: detail, episode: ep, forceRefresh: true)
              }
            }
          }
        }
      }
      .preferredColorScheme(appearanceMode.preferredColorScheme)
    }
    #if os(iOS)
    .fullScreenCover(item: $activePlayback) { request in
      TheaterPlayerView(launchRequest: request, container: container)
        .environment(container)
        .preferredColorScheme(.dark)
        .onDisappear {
          refreshLocalProgress()
        }
    }
    #endif
  }

  // MARK: - Hero Header

  private func heroImageSpec(for detail: MediaDetail) -> (path: String?, size: CatalogImageSize) {
    #if os(iOS)
    if horizontalSizeClass == .compact {
      if let poster = detail.posterPath {
        return (poster, .w780)
      }
      return (detail.backdropPath, .w1280)
    }
    #endif
    return (detail.backdropPath ?? detail.posterPath, .w1280)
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

  private func heroHeader(_ detail: MediaDetail) -> some View {
    let imageSpec = heroImageSpec(for: detail)

    return GeometryReader { proxy in
      let minY = proxy.frame(in: .scrollView).minY
      let pullDown = max(0, minY)
      let stretchedHeight = heroHeight + pullDown
      let scale = stretchedHeight / heroHeight
      let width = proxy.size.width

      ZStack(alignment: .bottomLeading) {
        RelayImageView(path: imageSpec.path, size: imageSpec.size)
          .frame(width: width, height: heroHeight)
          .scaleEffect(scale, anchor: .bottom)

        immersiveTopScrim
        immersiveBottomScrim
          .frame(height: heroHeight)
        #if os(macOS)
        TheaterTheme.horizontalHeroScrim
        #else
        if horizontalSizeClass == .regular {
          TheaterTheme.horizontalHeroScrim
        }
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
            RelayImageView(
              path: logoPath,
              size: .w500,
              contentMode: .fit,
              placeholderSymbol: "sparkles.tv",
              showsPlaceholderBackground: false,
              alignment: .leading
            )
            .frame(maxWidth: 320, maxHeight: 84, alignment: .leading)
            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
          } else {
            Text(detail.title)
              .font(.system(size: heroTitleSize, weight: .heavy, design: .rounded))
              .foregroundStyle(.white)
              .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
          }

          if let tagline = detail.tagline {
            Text(tagline)
              .font(.system(size: 13.5, weight: .medium).italic())
              .foregroundStyle(.white.opacity(0.78))
              .lineLimit(2)
          }

          // 元数据与类型胶囊行（在深色 Hero 遮罩上始终保持亮色高对比）
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              if let rating = detail.voteAverage, rating > 0 {
                CinemaSpecBadge(text: "★ \(String(format: "%.1f", rating))", tint: Color(red: 0.98, green: 0.78, blue: 0.32))
              }
              if let year = detail.releaseYear {
                CinemaSpecBadge(text: String(year), tint: .white)
              }
              if let runtime = detail.runtimeMinutes, runtime > 0 {
                CinemaSpecBadge(text: "\(runtime) MIN", tint: .white)
              }
              ForEach(detail.genres.prefix(4)) { genre in
                CinemaSpecBadge(text: genre.name, tint: Color(red: 0.45, green: 0.72, blue: 1.0))
              }
            }
          }

          // 主操作按钮行
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
              primaryActionButton(for: detail)

              Button {
                toggleWatchlist(detail: detail)
              } label: {
                Label(
                  isInWatchlist ? L10n.t("Saved") : L10n.t("Watchlist"),
                  systemImage: isInWatchlist ? "bookmark.fill" : "bookmark"
                )
              }
              .buttonStyle(CinemaGlassButtonStyle(isActive: isInWatchlist, onBackdrop: true))

              Button {
                toggleFavorite(detail: detail)
              } label: {
                Label(
                  isFavorite ? L10n.t("Favorited") : L10n.t("Favorite"),
                  systemImage: isFavorite ? "heart.fill" : "heart"
                )
              }
              .buttonStyle(CinemaGlassButtonStyle(isActive: isFavorite, onBackdrop: true))

              if detail.canonicalID.kind == .movie {
                let movieWatched = progressByKey[detail.canonicalID.progressKey()]?.isWatched == true
                Button {
                  toggleMovieWatched(detail: detail)
                } label: {
                  Label(
                    movieWatched ? L10n.t("Watched") : L10n.t("Mark as Watched"),
                    systemImage: movieWatched ? "checkmark.circle.fill" : "checkmark.circle"
                  )
                }
                .buttonStyle(CinemaGlassButtonStyle(isActive: movieWatched, onBackdrop: true))
              }

              if let trailerURL = detail.trailers.first(where: { $0.watchURL != nil })?.watchURL {
                Button {
                  openURL(trailerURL)
                } label: {
                  Label(L10n.t("Trailer"), systemImage: "play.rectangle")
                }
                .buttonStyle(CinemaGlassButtonStyle(onBackdrop: true))
              }
            }
          }
          .padding(.top, 4)
        }
        Spacer(minLength: 0)
      }
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, 26)
      }
      .frame(width: width, height: stretchedHeight)
      .clipped()
      .offset(y: -pullDown)
    }
    .frame(maxWidth: .infinity)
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
            Label(
              L10n.format("Resume · %@", MediaMetadata.formatTime(savedProgress.positionSeconds)),
              systemImage: "play.fill"
            )
          } else {
            Label(L10n.format("Play · %@", best.sourceName), systemImage: "play.fill")
          }
        }
        .buttonStyle(CinemaPrimaryButtonStyle(onBackdrop: true))
      } else if movieSourceSnapshot?.isFinished == false {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small).tint(.black)
          Text(L10n.t("Finding Sources..."))
        }
        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
        .foregroundStyle(.black)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.84), in: Capsule())
      } else {
        Button {
          Task { await resolveMovieSources(for: detail) }
        } label: {
          Label(L10n.t("Retry Sources"), systemImage: "arrow.clockwise")
        }
        .buttonStyle(CinemaGlassButtonStyle(onBackdrop: true))
      }
    } else if let targetEpisode = recommendedTVEpisode(for: detail) {
      let epProgress = progressByKey[detail.canonicalID.progressKey(season: targetEpisode.seasonNumber, episode: targetEpisode.episodeNumber)]
      Button {
        Task { await quickPlayEpisode(targetEpisode, detail: detail) }
      } label: {
        if isResolvingQuickEpisode {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(.black)
            Text(L10n.format("Loading S%lld·E%lld...", targetEpisode.seasonNumber, targetEpisode.episodeNumber))
          }
        } else if let epProgress, !epProgress.isWatched, epProgress.positionSeconds > 5 {
          Label(
            L10n.format("Resume S%lld·E%lld", targetEpisode.seasonNumber, targetEpisode.episodeNumber),
            systemImage: "play.fill"
          )
        } else {
          Label(
            L10n.format("Play S%lld·E%lld", targetEpisode.seasonNumber, targetEpisode.episodeNumber),
            systemImage: "play.fill"
          )
        }
      }
      .buttonStyle(CinemaPrimaryButtonStyle(onBackdrop: true))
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
      HStack(spacing: 10) {
        CinemaSectionHeader(
          title: L10n.t("Episodes"),
          subtitle: seasonDetail.map { L10n.format("%lld episodes", $0.episodes.count) }
        )

        if let snap = seasonSourceSnapshot, !snap.isFinished {
          ProgressView().controlSize(.small)
        }

        Spacer()

        if let season = selectedSeasonNumber {
          Button {
            Task { await resolveSeasonSources(for: detail, seasonNumber: season, forceRefresh: true) }
          } label: {
            Label(L10n.t("Refresh"), systemImage: "arrow.clockwise")
              .labelStyle(.iconOnly)
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
        }
      }

      if let snap = seasonSourceSnapshot,
         snap.sourceStates.values.contains(.unauthorized)
      {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(
              snap.sourceStates.filter { $0.value == .unauthorized }.map(\.key).sorted(by: { $0.uuidString < $1.uuidString }),
              id: \.self
            ) { id in
              let name = sourceNames[id] ?? L10n.t("Sources")
              Button {
                openReauthSheet(for: id)
              } label: {
                HStack(spacing: 6) {
                  Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.red)
                  Text(L10n.format("%@ · auth expired", name))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                  Text(L10n.t("Re-Login"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.red.opacity(0.85), in: Capsule())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.red.opacity(0.12), in: Capsule())
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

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
                .foregroundStyle(isSelected ? TheaterTheme.canvasTop : TheaterTheme.textPrimary.opacity(0.84))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                  Capsule()
                    .fill(isSelected ? TheaterTheme.textPrimary : TheaterTheme.surfaceCard)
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
                .fill(theaterAccent)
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
            .foregroundStyle(TheaterTheme.textPrimary)
            .lineLimit(2)
          Spacer(minLength: 8)
          if let runtime = episode.runtimeMinutes, runtime > 0 {
            Text("\(runtime)m")
              .font(.caption.monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
          }
        }

        if let overview = episode.overview {
          Text(overview)
            .font(.system(size: 12.5))
            .foregroundStyle(TheaterTheme.textSecondary)
            .lineLimit(2)
        }

        HStack(spacing: 8) {
          Button {
            Task { await quickPlayEpisode(episode, detail: detail) }
          } label: {
            Label(L10n.t("Play"), systemImage: "play.fill")
          }
          .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
          .disabled(isResolvingQuickEpisode)

          Button {
            activeEpisodeForPicker = episode
            if let snap = seasonSourceSnapshot, snap.isFinished,
               let cachedStreams = snap.streamsByEpisode[episode.episodeNumber]
            {
              episodeSourceSnapshot = SourceResolutionSnapshot(
                streams: cachedStreams,
                sourceStates: snap.sourceStates,
                isFinished: true
              )
            } else {
              Task { await resolveEpisodeSources(for: detail, episode: episode) }
            }
          } label: {
            Label(L10n.t("Sources"), systemImage: "server.rack")
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))

          episodeSourceBadge(for: episode)

          Spacer()
        }
        .padding(.top, 2)
      }
    }
    .padding(12)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
    .contextMenu {
      Button {
        Task { await quickPlayEpisode(episode, detail: detail) }
      } label: {
        Label(L10n.t("Play"), systemImage: "play.fill")
      }

      Button {
        activeEpisodeForPicker = episode
        if let snap = seasonSourceSnapshot, snap.isFinished,
           let cachedStreams = snap.streamsByEpisode[episode.episodeNumber]
        {
          episodeSourceSnapshot = SourceResolutionSnapshot(
            streams: cachedStreams,
            sourceStates: snap.sourceStates,
            isFinished: true
          )
        } else {
          Task { await resolveEpisodeSources(for: detail, episode: episode) }
        }
      } label: {
        Label(L10n.t("Sources"), systemImage: "server.rack")
      }

      Divider()

      if progress?.isWatched == true {
        Button {
          markEpisodeWatched(episode, detail: detail, watched: false)
        } label: {
          Label(L10n.t("Mark as Unwatched"), systemImage: "eye.slash")
        }
      } else {
        Button {
          markEpisodeWatched(episode, detail: detail, watched: true)
        } label: {
          Label(L10n.t("Mark as Watched"), systemImage: "checkmark.circle")
        }
      }
    }
  }

  @ViewBuilder
  private func episodeSourceBadge(for episode: EpisodeDetail) -> some View {
    if let snap = seasonSourceSnapshot {
      let streams = snap.streamsByEpisode[episode.episodeNumber] ?? []
      if !streams.isEmpty {
        let best = streams[0]
        let spec = [best.resolutionBadge, best.hdrFormat].compactMap { $0 }.joined(separator: " ")
        let label = spec.isEmpty
          ? L10n.format("%lld src", streams.count)
          : "\(L10n.format("%lld src", streams.count)) · \(spec)"
        CinemaSpecBadge(text: label, tint: TheaterTheme.successGreen)
      } else if !snap.isFinished {
        ProgressView().controlSize(.mini)
      } else if !snap.sourceStates.isEmpty {
        CinemaSpecBadge(text: L10n.t("No source"), tint: TheaterTheme.textTertiary)
      }
    }
  }

  // MARK: - Directors / Creators, Collection, Cast & Recommendations

  private func directorsOrCreatorsSection(_ detail: MediaDetail) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(detail.canonicalID.kind == .movie ? L10n.t("Directed by") : L10n.t("Created by"))
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(TheaterTheme.textTertiary)
        .textCase(.uppercase)

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(detail.directorsOrCreators) { member in
            Button {
              onSelectPerson(member.id)
            } label: {
              HStack(spacing: 8) {
                RelayImageView(path: member.profilePath, size: .w185, placeholderSymbol: "person.fill")
                  .frame(width: 28, height: 28)
                  .clipShape(Circle())
                  .overlay(Circle().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))

                Text(member.name)
                  .font(.system(size: 13, weight: .semibold, design: .rounded))
                  .foregroundStyle(TheaterTheme.textPrimary)

                Image(systemName: "chevron.right")
                  .font(.system(size: 10, weight: .semibold))
                  .foregroundStyle(TheaterTheme.textTertiary)
              }
              .padding(.leading, 6)
              .padding(.trailing, 11)
              .padding(.vertical, 5)
              .background(TheaterTheme.surfaceCard, in: Capsule())
              .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
  }

  private func collectionBannerCard(_ collection: CollectionSummary) -> some View {
    Button {
      onSelectCollection?(collection.id)
    } label: {
      ZStack(alignment: .leading) {
        RelayImageView(
          path: collection.backdropPath ?? collection.posterPath,
          size: .w780,
          placeholderSymbol: "film.stack"
        )
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .clipped()

        LinearGradient(
          colors: [.black.opacity(0.84), .black.opacity(0.45), .black.opacity(0.25)],
          startPoint: .leading,
          endPoint: .trailing
        )

        HStack(spacing: 14) {
          if let poster = collection.posterPath {
            RelayImageView(path: poster, size: .w185, placeholderSymbol: "film.stack")
              .frame(width: 54, height: 80)
              .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
              .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
          }

          VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("Part of Collection"))
              .font(.system(size: 11, weight: .bold, design: .rounded))
              .foregroundStyle(TheaterTheme.cinemaGold)
              .textCase(.uppercase)
            Text(collection.name)
              .font(.system(size: 17, weight: .bold, design: .rounded))
              .foregroundStyle(.white)
              .lineLimit(2)
          }

          Spacer()

          Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(9)
            .background(.white.opacity(0.16), in: Circle())
        }
        .padding(.horizontal, 16)
      }
      .frame(height: 112)
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.9)
      )
      .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private func castSection(_ cast: [CastMember]) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      CinemaSectionHeader(title: L10n.t("Cast & Crew"))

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
                  .foregroundStyle(TheaterTheme.textPrimary)
                  .lineLimit(1)
                if let character = person.character {
                  Text(character)
                    .font(.caption2)
                    .foregroundStyle(TheaterTheme.textTertiary)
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
      CinemaSectionHeader(title: L10n.t("More Like This"))

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 16) {
          ForEach(items) { item in
            Button {
              onSelectMedia(item.canonicalID)
            } label: {
              PosterCardView(
                item: item,
                width: 136,
                isPlayable: container.isMediaPlayable(item.canonicalID)
              )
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
      isFavorite = entry?.isFavorite ?? false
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
    if let inProgress = episodes.first(where: { ep in
      let key = detail.canonicalID.progressKey(season: ep.seasonNumber, episode: ep.episodeNumber)
      if let p = progressByKey[key] { return !p.isWatched && p.positionSeconds > 5 }
      return false
    }) {
      return inProgress
    }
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
    seasonSourceSnapshot = nil
    defer { isLoadingSeason = false }
    seasonDetail = try? await container.catalogProvider.fetchSeasonDetail(
      tvID: tvID,
      seasonNumber: seasonNumber
    )
    if let detail {
      await resolveSeasonSources(for: detail, seasonNumber: seasonNumber, forceRefresh: false)
    }
  }

  private func resolveSeasonSources(for detail: MediaDetail, seasonNumber: Int, forceRefresh: Bool = false) async {
    let pairs = await container.loadEnabledSourceCredentials()
    sourceNames = Dictionary(uniqueKeysWithValues: pairs.map { ($0.config.id, $0.config.displayName) })
    let stream = await container.sourceAggregator.resolveSeasonStreams(
      context: detail.lookupContext,
      season: seasonNumber,
      sources: pairs,
      preferredSourceID: preferredSourceID,
      forceRefresh: forceRefresh
    )
    for await snapshot in stream {
      guard !Task.isCancelled else { break }
      seasonSourceSnapshot = snapshot
    }
  }

  private func resolveMovieSources(for detail: MediaDetail, forceRefresh: Bool = false) async {
    let pairs = await container.loadEnabledSourceCredentials()
    sourceNames = Dictionary(uniqueKeysWithValues: pairs.map { ($0.config.id, $0.config.displayName) })
    let stream = await container.sourceAggregator.resolveStreams(
      context: detail.lookupContext,
      sources: pairs,
      preferredSourceID: preferredSourceID,
      forceRefresh: forceRefresh
    )
    for await snapshot in stream {
      guard !Task.isCancelled else { break }
      movieSourceSnapshot = snapshot
    }
  }

  private func resolveEpisodeSources(for detail: MediaDetail, episode: EpisodeDetail, forceRefresh: Bool = false) async {
    episodeSourceSnapshot = nil
    let pairs = await container.loadEnabledSourceCredentials()
    sourceNames = Dictionary(uniqueKeysWithValues: pairs.map { ($0.config.id, $0.config.displayName) })
    let stream = await container.sourceAggregator.resolveStreams(
      context: detail.lookupContext,
      season: episode.seasonNumber,
      episode: episode.episodeNumber,
      sources: pairs,
      preferredSourceID: preferredSourceID,
      forceRefresh: forceRefresh
    )
    for await snapshot in stream {
      guard !Task.isCancelled else { break }
      episodeSourceSnapshot = snapshot
    }
  }

  private func quickPlayEpisode(_ episode: EpisodeDetail, detail: MediaDetail) async {
    quickPlayAlertMessage = nil

    // 优先复用整季批量预解析结果（0ms 秒开）
    if let cached = seasonSourceSnapshot?.streamsByEpisode[episode.episodeNumber],
       let best = cached.first
    {
      let request = PlaybackLaunchRequest(
        media: detail,
        seasonNumber: episode.seasonNumber,
        episodeNumber: episode.episodeNumber,
        episodeTitle: episode.name,
        seasonEpisodes: seasonDetail?.episodes ?? [episode],
        initialStream: best,
        availableStreams: cached
      )
      presentPlayer(request)
      return
    }

    isResolvingQuickEpisode = true
    defer { isResolvingQuickEpisode = false }

    let pairs = await container.loadEnabledSourceCredentials()
    guard !pairs.isEmpty else {
      quickPlayAlertMessage = L10n.t("No enabled Emby sources. Add a server in Sources first.")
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
      quickPlayAlertMessage = L10n.format("No matching stream found for S%lld·E%lld.", episode.seasonNumber, episode.episodeNumber)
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

  private func openReauthSheet(for sourceID: UUID) {
    guard let config = (try? container.store.fetchSources())?.first(where: { $0.id == sourceID }) else {
      return
    }
    reauthSourceMode = .edit(config, focusReauth: true)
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
    openWindow(id: TheaterWindowID.player, value: id)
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
    container.notifyWatchDataChanged()
  }

  private func toggleFavorite(detail: MediaDetail) {
    let next = !isFavorite
    isFavorite = next
    _ = try? container.store.setFavorite(
      next,
      for: detail.canonicalID,
      titleSnapshot: detail.title,
      posterPathSnapshot: detail.posterPath
    )
    container.notifyWatchDataChanged()
  }

  private func toggleMovieWatched(detail: MediaDetail) {
    let isCurrentlyWatched = progressByKey[detail.canonicalID.progressKey()]?.isWatched == true
    if isCurrentlyWatched {
      try? container.store.markUnwatched(canonicalID: detail.canonicalID)
    } else {
      _ = try? container.store.markWatched(
        canonicalID: detail.canonicalID,
        titleSnapshot: detail.title,
        backdropPathSnapshot: detail.backdropPath,
        posterPathSnapshot: detail.posterPath
      )
    }
    refreshLocalProgress()
    container.notifyWatchDataChanged()
  }

  private func markEpisodeWatched(_ episode: EpisodeDetail, detail: MediaDetail, watched: Bool) {
    if watched {
      _ = try? container.store.markWatched(
        canonicalID: detail.canonicalID,
        season: episode.seasonNumber,
        episode: episode.episodeNumber,
        titleSnapshot: detail.title,
        episodeTitleSnapshot: episode.name,
        backdropPathSnapshot: episode.stillPath ?? detail.backdropPath,
        posterPathSnapshot: detail.posterPath
      )
    } else {
      try? container.store.markUnwatched(
        canonicalID: detail.canonicalID,
        season: episode.seasonNumber,
        episode: episode.episodeNumber
      )
    }
    refreshLocalProgress()
    container.notifyWatchDataChanged()
  }
}
