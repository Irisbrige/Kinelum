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
  @State private var showingHeroSourcePopover = false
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
    450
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
    36
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        if let detail {
          VStack(alignment: .leading, spacing: 32) {
            heroHeader(detail)

            #if os(macOS)
            macDetailBody(detail)
              .padding(.horizontal, horizontalPadding)
              .padding(.bottom, 56)
            #else
            iosDetailBody(detail)
              .padding(.horizontal, horizontalPadding)
              .padding(.bottom, 40)
            #endif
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
            .padding(24)
          }
        }
        .navigationTitle("S\(episode.seasonNumber) · E\(episode.episodeNumber) \(episode.name)")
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
      .frame(minWidth: 520, minHeight: 380)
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

  // MARK: - macOS Desktop 2-Column Editorial Layout

  #if os(macOS)
  private func macDetailBody(_ detail: MediaDetail) -> some View {
    HStack(alignment: .top, spacing: 52) {
      // 主内容列（片源 / 分集 / 合理阅读列宽简介 / 演职员 / 推荐）
      VStack(alignment: .leading, spacing: 38) {
        if let quickPlayAlertMessage {
          HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
              .foregroundStyle(TheaterTheme.hdrAmber)
            Text(quickPlayAlertMessage)
              .font(.system(size: 12.5))
              .foregroundStyle(TheaterTheme.textPrimary)
            Spacer()
          }
          .padding(14)
          .gallerySculptedSurface(cornerRadius: 12)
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

        if detail.canonicalID.kind == .tv, !detail.seasons.isEmpty {
          seasonsSection(detail)
        }

        if let overview = detail.overview {
          VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(title: L10n.t("Synopsis"))
            Text(overview)
              .font(.system(size: 14.5, weight: .regular))
              .lineSpacing(6)
              .foregroundStyle(TheaterTheme.textSecondary)
              .frame(maxWidth: 640, alignment: .leading)
          }
        }

        if !detail.cast.isEmpty {
          castSection(detail.cast)
        }

        if !detail.recommendations.isEmpty {
          recommendationsSection(detail.recommendations)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      // 右侧静谧信息侧栏（导演 / 规格 / 状态 / 合集）
      macMetadataSidebar(detail)
        .frame(width: 236, alignment: .leading)
    }
  }

  private func macMetadataSidebar(_ detail: MediaDetail) -> some View {
    VStack(alignment: .leading, spacing: 22) {
      if !detail.directorsOrCreators.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text(detail.canonicalID.kind == .movie ? L10n.t("Directed by") : L10n.t("Created by"))
            .font(.system(size: 11, weight: .medium))
            .tracking(0.5)
            .foregroundStyle(TheaterTheme.textTertiary)

          VStack(alignment: .leading, spacing: 6) {
            ForEach(detail.directorsOrCreators) { member in
              Button {
                onSelectPerson(member.id)
              } label: {
                HStack(spacing: 8) {
                  RelayImageView(path: member.profilePath, size: .w185, placeholderSymbol: "person.fill")
                    .frame(width: 24, height: 24)
                    .clipShape(Circle())
                  Text(member.name)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(TheaterTheme.textPrimary)
                    .lineLimit(1)
                  Spacer(minLength: 4)
                  Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(TheaterTheme.textTertiary)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

      if let bestSpec = bestAvailableSpecSummary(for: detail) {
        macMetaKeyValue(label: L10n.t("Best Quality"), value: bestSpec)
      }

      if let status = detail.status, !status.isEmpty {
        macMetaKeyValue(label: L10n.t("Status"), value: status)
      }

      if !detail.genres.isEmpty {
        macMetaKeyValue(
          label: L10n.t("All Genres"),
          value: detail.genres.map(\.name).joined(separator: " · ")
        )
      }

      if let collection = detail.collection, onSelectCollection != nil {
        Button {
          onSelectCollection?(collection.id)
        } label: {
          HStack(spacing: 12) {
            if let poster = collection.posterPath {
              RelayImageView(path: poster, size: .w185, placeholderSymbol: "film.stack")
                .frame(width: 44, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 4) {
              Text(L10n.t("Part of Collection"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(TheaterTheme.textTertiary)
              Text(collection.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TheaterTheme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(TheaterTheme.textTertiary)
          }
          .padding(12)
          .gallerySculptedSurface(cornerRadius: 13)
          .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.top, 4)
  }

  private func macMetaKeyValue(label: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label)
        .font(.system(size: 11, weight: .medium))
        .tracking(0.5)
        .foregroundStyle(TheaterTheme.textTertiary)
      Text(value)
        .font(.system(size: 13, weight: .regular))
        .foregroundStyle(TheaterTheme.textPrimary)
        .lineSpacing(3)
    }
  }

  private func bestAvailableSpecSummary(for detail: MediaDetail) -> String? {
    let topStream: ResolvedStream?
    if detail.canonicalID.kind == .movie {
      topStream = movieSourceSnapshot?.streams.first
    } else {
      topStream = seasonSourceSnapshot?.streamsByEpisode.values.first?.first
    }
    guard let topStream else { return nil }
    let parts = [topStream.resolutionBadge, topStream.hdrFormat, topStream.audioSummary]
      .compactMap { $0 }
      .filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
  #endif

  #if !os(macOS)
  private func iosDetailBody(_ detail: MediaDetail) -> some View {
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
  }
  #endif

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
        .init(color: .black.opacity(0.36), location: 0.0),
        .init(color: .black.opacity(0.14), location: 0.16),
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
        .init(color: .clear, location: 0.36),
        .init(color: .black.opacity(0.36), location: 0.62),
        .init(color: .black.opacity(0.76), location: 0.84),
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

        VStack(alignment: .leading, spacing: 11) {
          #if os(macOS)
          if let original = detail.originalTitle, original != detail.title {
            Text(original.uppercased())
              .font(.system(size: 11, weight: .medium))
              .tracking(1.6)
              .foregroundStyle(Color.white.opacity(0.64))
              .lineLimit(1)
          }

          if let logoPath = detail.logoPath {
            RelayImageView(
              path: logoPath,
              size: .w500,
              contentMode: .fit,
              placeholderSymbol: "film",
              showsPlaceholderBackground: false,
              alignment: .leading
            )
            .frame(maxWidth: 340, maxHeight: 84, alignment: .leading)
            .shadow(color: .black.opacity(0.42), radius: 10, y: 4)
          } else {
            Text(detail.title)
              .font(.system(size: heroTitleSize, weight: .medium))
              .tracking(-0.8)
              .foregroundStyle(.white)
              .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
          }

          if let tagline = detail.tagline, !tagline.isEmpty {
            Text(tagline)
              .font(.system(size: 13.5, weight: .regular))
              .foregroundStyle(Color.white.opacity(0.74))
              .lineLimit(1)
          }

          // 静谧内联元数据行（纯文字中点分隔，无彩色描边胶囊堆砌）
          HStack(spacing: 8) {
            if let year = detail.releaseYear {
              Text(String(year))
            }
            if !detail.genres.isEmpty {
              Text("·").opacity(0.42)
              Text(detail.genres.prefix(3).map(\.name).joined(separator: " / "))
            }
            if let runtime = detail.runtimeMinutes, runtime > 0 {
              Text("·").opacity(0.42)
              Text("\(runtime) min")
            }
            if let rating = detail.voteAverage, rating > 0 {
              Text("·").opacity(0.42)
              Text("★ \(String(format: "%.1f", rating))")
            }
            if let best = movieSourceSnapshot?.streams.first {
              let spec = [best.resolutionBadge, best.hdrFormat].compactMap { $0 }.joined(separator: " ")
              if !spec.isEmpty {
                CinemaSpecBadge(text: spec, onBackdrop: true)
              }
            }
          }
          .font(.system(size: 13, weight: .regular).monospacedDigit())
          .foregroundStyle(Color.white.opacity(0.80))
          #else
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
          #endif

          // 主操作按钮行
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
              Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 16, height: 16)
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true, isActive: isFavorite, onBackdrop: true))
            .help(isFavorite ? L10n.t("Favorited") : L10n.t("Favorite"))

            if detail.canonicalID.kind == .movie {
              let movieWatched = progressByKey[detail.canonicalID.progressKey()]?.isWatched == true
              Button {
                toggleMovieWatched(detail: detail)
              } label: {
                Image(systemName: movieWatched ? "checkmark.circle.fill" : "checkmark.circle")
                  .font(.system(size: 13.5, weight: .medium))
                  .frame(width: 16, height: 16)
              }
              .buttonStyle(CinemaGlassButtonStyle(compact: true, isActive: movieWatched, onBackdrop: true))
              .help(movieWatched ? L10n.t("Watched") : L10n.t("Mark as Watched"))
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
          .padding(.top, 6)
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, 32)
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
      if let streams = movieSourceSnapshot?.streams, let best = streams.first {
        let playTitle: String = {
          if let savedProgress, !savedProgress.isWatched, savedProgress.positionSeconds > 5 {
            return L10n.format("Resume · %@", MediaMetadata.formatTime(savedProgress.positionSeconds))
          }
          return L10n.format("Play · %@", best.sourceName)
        }()

        #if os(macOS)
        if streams.count > 1 {
          // 「静谧画廊」标志性双段式雕塑播放按钮：左半直接播，右半 ⌄ 弹出通透选源浮层
          HStack(spacing: 0) {
            Button {
              launchMoviePlayback(best, detail: detail)
            } label: {
              HStack(spacing: 7) {
                Image(systemName: "play.fill")
                  .font(.system(size: 11.5, weight: .semibold))
                Text(playTitle)
                  .font(.system(size: 13.5, weight: .medium))
              }
              .foregroundStyle(Color(red: 0.08, green: 0.08, blue: 0.10))
              .padding(.leading, 18)
              .padding(.trailing, 14)
              .frame(height: 38)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
              .fill(Color.black.opacity(0.14))
              .frame(width: 0.5, height: 18)

            Button {
              showingHeroSourcePopover.toggle()
            } label: {
              Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.82))
                .padding(.leading, 11)
                .padding(.trailing, 14)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("Switch Source"))
            .popover(isPresented: $showingHeroSourcePopover, arrowEdge: .bottom) {
              MacHeroSourcePopoverView(
                streams: streams,
                preferredSourceID: preferredSourceID,
                onPlayStream: { stream in
                  showingHeroSourcePopover = false
                  launchMoviePlayback(stream, detail: detail)
                },
                onTogglePreferredSource: { sourceID in
                  togglePreferredSource(sourceID, detail: detail)
                }
              )
            }
          }
          .background(Capsule().fill(Color.white.opacity(0.95)))
          .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        } else {
          Button {
            launchMoviePlayback(best, detail: detail)
          } label: {
            Label(playTitle, systemImage: "play.fill")
          }
          .buttonStyle(CinemaPrimaryButtonStyle(onBackdrop: true))
        }
        #else
        Button {
          launchMoviePlayback(best, detail: detail)
        } label: {
          Label(playTitle, systemImage: "play.fill")
        }
        .buttonStyle(CinemaPrimaryButtonStyle(onBackdrop: true))
        #endif
      } else if movieSourceSnapshot?.isFinished == false {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small).tint(.black)
          Text(L10n.t("Finding Sources..."))
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.black)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.86), in: Capsule())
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
    40
    #endif
  }

  // MARK: - Seasons & Episodes

  private func seasonsSection(_ detail: MediaDetail) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        CinemaSectionHeader(
          title: L10n.t("Episodes"),
          subtitle: seasonDetail.map { L10n.format("%lld episodes", $0.episodes.count) }
        )

        if let snap = seasonSourceSnapshot, !snap.isFinished {
          ProgressView().controlSize(.small)
        }

        if let season = selectedSeasonNumber {
          Button {
            Task { await resolveSeasonSources(for: detail, seasonNumber: season, forceRefresh: true) }
          } label: {
            Image(systemName: "arrow.clockwise")
              .font(.system(size: 12))
              .foregroundStyle(TheaterTheme.textTertiary)
              .padding(6)
          }
          .buttonStyle(.plain)
          .help(L10n.t("Refresh"))
        }
      }

      if let snap = seasonSourceSnapshot,
         snap.sourceStates.values.contains(.unauthorized)
      {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 12) {
            ForEach(
              snap.sourceStates.filter { $0.value == .unauthorized }.map(\.key).sorted(by: { $0.uuidString < $1.uuidString }),
              id: \.self
            ) { id in
              let name = sourceNames[id] ?? L10n.t("Sources")
              Button {
                openReauthSheet(for: id)
              } label: {
                HStack(spacing: 6) {
                  Circle().fill(Color.red).frame(width: 6, height: 6)
                  Text(L10n.format("%@ · auth expired", name))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.red)
                  Text(L10n.t("Re-Login"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.red)
                    .underline()
                }
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

      // 季切换栏（macOS 采用纯文字内联标签，iOS 保持轻胶囊）
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 16) {
          ForEach(detail.seasons) { season in
            let isSelected = (selectedSeasonNumber ?? detail.seasons.first?.seasonNumber) == season.seasonNumber
            #if os(macOS)
            GalleryTextTabButton(title: season.name, isActive: isSelected) {
              selectedSeasonNumber = season.seasonNumber
            }
            #else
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
            #endif
          }
        }
      }

      if isLoadingSeason {
        ProgressView()
          .frame(maxWidth: .infinity, minHeight: 100)
      } else if let episodes = seasonDetail?.episodes {
        VStack(spacing: 0) {
          ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
            episodeRow(episode, detail: detail)
            if index < episodes.count - 1 {
              GalleryHairline()
            }
          }
        }
      }
    }
  }

  private func episodeRow(_ episode: EpisodeDetail, detail: MediaDetail) -> some View {
    let key = detail.canonicalID.progressKey(season: episode.seasonNumber, episode: episode.episodeNumber)
    let progress = progressByKey[key]
    let thumbWidth: CGFloat = {
      #if os(iOS)
      132
      #else
      176
      #endif
    }()

    return HStack(alignment: .center, spacing: 16) {
      Button {
        Task { await quickPlayEpisode(episode, detail: detail) }
      } label: {
        ZStack(alignment: .bottomLeading) {
          RelayImageView(path: episode.stillPath ?? detail.backdropPath, size: .w780, placeholderSymbol: "play.rectangle")
            .frame(width: thumbWidth, height: thumbWidth * 9 / 16)

          if let progress, !progress.isWatched, progress.positionSeconds > 5 {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.24))
                Rectangle()
                  .fill(Color.white.opacity(0.94))
                  .frame(width: max(geo.size.width * progress.progressFraction, 4))
              }
            }
            .frame(height: 2.5)
          }
        }
        .frame(width: thumbWidth, height: thumbWidth * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.5)
        )
      }
      .buttonStyle(.plain)

      VStack(alignment: .leading, spacing: 5) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("\(episode.episodeNumber). \(episode.name)")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(TheaterTheme.textPrimary)
            .lineLimit(1)

          if let runtime = episode.runtimeMinutes, runtime > 0 {
            Text("\(runtime)m")
              .font(.system(size: 11.5).monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
          }

          if progress?.isWatched == true {
            Image(systemName: "checkmark")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(TheaterTheme.successGreen)
          }

          Spacer(minLength: 8)
        }

        if let overview = episode.overview, !overview.isEmpty {
          Text(overview)
            .font(.system(size: 12.5))
            .lineSpacing(3)
            .foregroundStyle(TheaterTheme.textSecondary)
            .lineLimit(2)
        }

        episodeSourceLabel(for: episode)
      }

      HStack(spacing: 8) {
        Button {
          Task { await quickPlayEpisode(episode, detail: detail) }
        } label: {
          Label(L10n.t("Play"), systemImage: "play.fill")
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))
        .disabled(isResolvingQuickEpisode)

        Button {
          openEpisodeSourcePicker(episode, detail: detail)
        } label: {
          Image(systemName: "ellipsis")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(TheaterTheme.textSecondary)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(L10n.t("Sources"))
      }
    }
    .padding(.vertical, 14)
    .contextMenu {
      Button {
        Task { await quickPlayEpisode(episode, detail: detail) }
      } label: {
        Label(L10n.t("Play"), systemImage: "play.fill")
      }

      Button {
        openEpisodeSourcePicker(episode, detail: detail)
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

  private func openEpisodeSourcePicker(_ episode: EpisodeDetail, detail: MediaDetail) {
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
  }

  @ViewBuilder
  private func episodeSourceLabel(for episode: EpisodeDetail) -> some View {
    if let snap = seasonSourceSnapshot {
      let streams = snap.streamsByEpisode[episode.episodeNumber] ?? []
      if !streams.isEmpty {
        let best = streams[0]
        let spec = [best.resolutionBadge, best.hdrFormat].compactMap { $0 }.joined(separator: " ")
        let label = spec.isEmpty
          ? L10n.format("%lld src", streams.count)
          : "\(L10n.format("%lld src", streams.count)) · \(spec)"
        Text(label)
          .font(.system(size: 11.5, weight: .regular).monospacedDigit())
          .foregroundStyle(TheaterTheme.textTertiary)
      } else if !snap.isFinished {
        ProgressView().controlSize(.mini)
      } else if !snap.sourceStates.isEmpty {
        Text(L10n.t("No source"))
          .font(.system(size: 11.5))
          .foregroundStyle(TheaterTheme.textTertiary)
      }
    }
  }

  // MARK: - Cast, Recommendations & iOS Helpers

  #if !os(macOS)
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
  #endif

  private func castSection(_ cast: [CastMember]) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      CinemaSectionHeader(title: L10n.t("Cast & Crew"))

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 18) {
          ForEach(cast) { person in
            Button {
              onSelectPerson(person.id)
            } label: {
              VStack(spacing: 8) {
                RelayImageView(path: person.profilePath, size: .w185, placeholderSymbol: "person.fill")
                  .frame(width: 74, height: 74)
                  .clipShape(Circle())
                  .overlay(Circle().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.6))
                Text(person.name)
                  .font(.system(size: 12.5, weight: .medium))
                  .foregroundStyle(TheaterTheme.textPrimary)
                  .lineLimit(1)
                if let character = person.character {
                  Text(character)
                    .font(.system(size: 11))
                    .foregroundStyle(TheaterTheme.textTertiary)
                    .lineLimit(1)
                }
              }
              .frame(width: 88)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 2)
      }
    }
  }

  private func recommendationsSection(_ items: [MediaSummary]) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      CinemaSectionHeader(title: L10n.t("More Like This"))

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 20) {
          ForEach(items) { item in
            Button {
              onSelectMedia(item.canonicalID)
            } label: {
              PosterCardView(
                item: item,
                width: 156,
                isPlayable: container.isMediaPlayable(item.canonicalID)
              )
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 8)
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
