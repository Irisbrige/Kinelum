import SwiftUI

/// 首页各分类对应的可导航列表标识
nonisolated enum HomeCategory: Hashable, Sendable {
  case continueWatching
  case trending
  case movieList(category: String, titleKey: String, subtitleKey: String)
  case tvList(category: String, titleKey: String, subtitleKey: String)
  case discover(id: String, title: String, subtitleKey: String, isLocalizedTitle: Bool, filter: DiscoverFilter)

  var title: String {
    switch self {
    case .continueWatching:
      L10n.t("Continue Watching")
    case .trending:
      L10n.t("Trending This Week")
    case let .movieList(_, titleKey, _), let .tvList(_, titleKey, _):
      L10n.t(titleKey)
    case let .discover(_, title, _, isLocalizedTitle, _):
      isLocalizedTitle ? L10n.t(title) : title
    }
  }

  var subtitle: String {
    switch self {
    case .continueWatching:
      L10n.t("Synced Across Sources")
    case .trending:
      L10n.t("Global Top Picks")
    case let .movieList(_, _, subtitleKey), let .tvList(_, _, subtitleKey), let .discover(_, _, subtitleKey, _, _):
      L10n.t(subtitleKey)
    }
  }

  var isContinueWatching: Bool {
    if case .continueWatching = self { return true }
    return false
  }
}

/// 首页分类点击「更多」后进入的完整网格列表页
struct HomeCategoryListView: View {
  @Environment(AppContainer.self) private var container
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #endif
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  let category: HomeCategory
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var items: [MediaSummary] = []
  @State private var continueWatchingItems: [WatchProgress] = []
  @State private var currentPage = 1
  @State private var totalPages = 1
  @State private var isLoading = false
  @State private var playableOnly = false
  @State private var errorMessage: String?
  @State private var quickPlayAlertMessage: String?
  @State private var fetchTask: Task<Void, Never>?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif

  private var posterWidth: CGFloat {
    #if os(iOS)
    112
    #else
    178
    #endif
  }

  private var posterColumns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 176, maximum: 204), spacing: 24)]
    #endif
  }

  private var continueCardWidth: CGFloat {
    #if os(iOS)
    248
    #else
    316
    #endif
  }

  private var continueColumns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: 16)]
    #else
    [GridItem(.adaptive(minimum: 296, maximum: 360), spacing: 22)]
    #endif
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    36
    #endif
  }

  private var displayedItems: [MediaSummary] {
    guard playableOnly else { return items }
    return items.filter { container.isMediaPlayable($0.canonicalID) }
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 28) {
          #if os(macOS)
          MacGalleryPageHeader(title: category.title, subtitle: category.subtitle) {
            if !category.isContinueWatching && !container.playableCanonicalKeys.isEmpty {
              GalleryTextTabButton(
                title: L10n.t("Playable Only"),
                leadingDotColor: TheaterTheme.successGreen,
                isActive: playableOnly
              ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                  playableOnly.toggle()
                }
              }
              .padding(.trailing, 40)
            }
          }
          #endif

          if category.isContinueWatching {
            continueWatchingContent
          } else {
            catalogGridContent
          }
        }
        .padding(.horizontal, horizontalPadding)
        #if os(macOS)
        .padding(.top, 26)
        .padding(.bottom, 48)
        #else
        .padding(.vertical, 18)
        #endif
      }
      .refreshable {
        await reload(force: true)
      }
    }
    .navigationTitle(category.title)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: "\(category.hashValue)-\(appLanguageRaw)") {
      scheduleReload()
    }
    .onChange(of: playableOnly) { _, active in
      if active {
        Task { await ensurePlayableItemsLoaded() }
      }
    }
    .onChange(of: container.playableCanonicalKeys) { _, keys in
      if keys.isEmpty && playableOnly {
        playableOnly = false
      }
    }
    .onChange(of: container.watchDataRevision) { _, _ in
      if category.isContinueWatching {
        let snapshot = container.cachedContinueWatching(limit: 100)
        if continueWatchingItems != snapshot {
          continueWatchingItems = snapshot
        }
        scheduleReload()
      }
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      scheduleReload(force: true)
    }
    .onDisappear {
      fetchTask?.cancel()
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

  @ViewBuilder
  private var continueWatchingContent: some View {
    if continueWatchingItems.isEmpty && isLoading {
      ProgressView()
        .frame(maxWidth: .infinity, minHeight: 260)
    } else if continueWatchingItems.isEmpty {
      ContentUnavailableView(
        L10n.t("Continue Watching"),
        systemImage: "play.tv",
        description: Text(L10n.t("No items found in this location."))
      )
      .frame(maxWidth: .infinity, minHeight: 260)
    } else {
      LazyVGrid(columns: continueColumns, spacing: 24) {
        ForEach(continueWatchingItems) { item in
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
    }
  }

  @ViewBuilder
  private var catalogGridContent: some View {
    if let errorMessage, items.isEmpty {
      VStack(spacing: 12) {
        Text(L10n.t("Unable to Load Catalog"))
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(errorMessage)
          .font(.callout)
          .foregroundStyle(TheaterTheme.textSecondary)
          .multilineTextAlignment(.center)
          .textSelection(.enabled)
        Button(L10n.t("Retry")) {
          scheduleReload()
        }
        .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
      }
      .frame(maxWidth: .infinity, minHeight: 260)
    } else {
      LazyVGrid(columns: posterColumns, spacing: 28) {
        ForEach(displayedItems) { item in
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
          .onAppear {
            if item.id == displayedItems.last?.id, currentPage < totalPages, !isLoading {
              Task { await loadNextPage() }
            }
          }
        }
      }

      if displayedItems.isEmpty && !isLoading {
        if playableOnly {
          ContentUnavailableView(
            L10n.t("No Playable Titles in Current Filter"),
            systemImage: "play.slash",
            description: Text(L10n.t("Try clearing genre filters, loading more pages, or syncing your playable index in Sources."))
          )
          .frame(maxWidth: .infinity, minHeight: 220)
        } else {
          ContentUnavailableView(
            category.title,
            systemImage: "film.stack",
            description: Text(L10n.t("No items found in this location."))
          )
          .frame(maxWidth: .infinity, minHeight: 220)
        }
      }

      if isLoading {
        ProgressView()
          .frame(maxWidth: .infinity)
          .padding(.vertical, 24)
      }
    }
  }

  // MARK: - Data Loading

  private func scheduleReload(force: Bool = false) {
    fetchTask?.cancel()
    fetchTask = Task {
      await reload(force: force)
    }
  }

  private func reload(force: Bool = false) async {
    if category.isContinueWatching {
      let snapshot = container.cachedContinueWatching(limit: 100)
      if continueWatchingItems != snapshot {
        continueWatchingItems = snapshot
      }
      isLoading = continueWatchingItems.isEmpty
      defer { isLoading = false }
      let merged = await container.loadMergedContinueWatching(limit: 100, force: force) { updated in
        if continueWatchingItems != updated {
          continueWatchingItems = updated
        }
        if !updated.isEmpty {
          isLoading = false
        }
      }
      if !Task.isCancelled && continueWatchingItems != merged {
        continueWatchingItems = merged
      }
      return
    }

    currentPage = 1
    totalPages = 1
    items = []
    await fetchPage(1, append: false)
    if playableOnly {
      await ensurePlayableItemsLoaded()
    }
  }

  private func loadNextPage() async {
    let beforeCount = displayedItems.count
    await fetchPage(currentPage + 1, append: true)
    if playableOnly {
      await ensurePlayableItemsLoaded(targetMinimum: beforeCount + 12)
    }
  }

  private func ensurePlayableItemsLoaded(targetMinimum: Int = 12) async {
    var extraPagesFetched = 0
    while playableOnly && displayedItems.count < targetMinimum && currentPage < totalPages && extraPagesFetched < 5 {
      guard !Task.isCancelled else { return }
      await fetchPage(currentPage + 1, append: true)
      extraPagesFetched += 1
    }
  }

  private func fetchPage(_ page: Int, append: Bool) async {
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    let provider = container.catalogProvider
    do {
      let result: PagedMediaResult
      switch category {
      case .continueWatching:
        return
      case .trending:
        result = try await provider.fetchTrending(kind: nil, timeWindow: "week", page: page)
      case let .movieList(listCategory, _, _):
        result = try await provider.fetchMovieList(category: listCategory, page: page)
      case let .tvList(listCategory, _, _):
        result = try await provider.fetchTVList(category: listCategory, page: page)
      case let .discover(_, _, _, _, filter):
        var pageFilter = filter
        pageFilter.page = page
        result = try await provider.discover(pageFilter)
      }
      guard !Task.isCancelled else { return }
      currentPage = result.page
      totalPages = result.totalPages
      if append {
        var existing = Set(items.map(\.id))
        let fresh = result.items.filter { existing.insert($0.id).inserted }
        items.append(contentsOf: fresh)
      } else {
        items = result.items
      }
    } catch {
      guard !Task.isCancelled else { return }
      errorMessage = error.localizedDescription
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
}
