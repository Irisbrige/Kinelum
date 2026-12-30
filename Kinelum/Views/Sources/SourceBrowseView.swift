import SwiftUI

/// 协议无关的播放源原始目录直览视图（支持逐层浏览媒体库/文件夹/剧集/分集，以及未刮削视频直接起播）
struct SourceBrowseView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #endif
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode

  let source: MediaSourceConfig
  let parentID: String?
  var parentKind: SourceBrowseItemKind? = nil
  let navigationTitleText: String
  let onSelectMedia: (CanonicalMediaID) -> Void
  let onOpenContainer: (SourceBrowseItem) -> Void

  private let pageSize = 100

  @State private var items: [SourceBrowseItem] = []
  @State private var availableGenres: [String] = []
  @State private var filter = SourceBrowseFilter.default
  @State private var seenItemIDs = Set<String>()
  @State private var nextStartIndex = 0
  @State private var totalCount: Int?
  @State private var hasMore = false
  @State private var isLoading = false
  @State private var isLoadingMore = false
  @State private var isUnauthorized = false
  @State private var errorMessage: String?
  @State private var loadMoreErrorMessage: String?
  @State private var loadGeneration = 0
  @State private var loadTask: Task<Void, Never>?
  @State private var loadedScopeKey: String?
  @State private var reauthMode: EmbySourceEditorSheet.Mode?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif

  private var scopeKey: String {
    "\(source.id.uuidString)-\(parentID ?? "root")"
  }

  private var canFilter: Bool {
    parentID != nil
  }

  private var isLibraryOrFolder: Bool {
    parentKind == nil || parentKind == .library || parentKind == .folder
  }

  private var headerSubtitle: String? {
    guard !items.isEmpty else { return nil }
    if parentID == nil {
      return L10n.format("%lld libraries", items.count)
    }
    if let totalCount, totalCount > 0 {
      return L10n.format("%lld items", totalCount)
    }
    return L10n.format("%lld items", items.count)
  }

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    36
    #endif
  }

  private var cardWidth: CGFloat {
    #if os(iOS)
    112
    #else
    178
    #endif
  }

  private var columns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 176, maximum: 204), spacing: 24)]
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 28) {
          #if os(macOS)
          MacGalleryPageHeader(
            title: parentID == nil ? source.displayName : navigationTitleText,
            subtitle: headerSubtitle
          ) {
            if canFilter {
              macFilterControls
            }
          }
          #else
          if canFilter {
            iosFilterBar
          }
          #endif

          if isLoading && items.isEmpty {
            ProgressView(L10n.t("Loading library items..."))
              .foregroundStyle(TheaterTheme.textSecondary)
              .frame(maxWidth: .infinity, minHeight: 300)
          } else if isUnauthorized {
            unauthorizedView
          } else if let errorMessage, items.isEmpty {
            errorView(errorMessage)
          } else if items.isEmpty {
            if filter.hasActiveFilters {
              ContentUnavailableView {
                Label(L10n.t("No Titles Match Current Filters"), systemImage: "line.3.horizontal.decrease.circle")
              } description: {
                Text(L10n.t("Try resetting your filters."))
              } actions: {
                Button(L10n.t("Reset Filters")) {
                  filter = .default
                }
                .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
              }
              .frame(maxWidth: .infinity, minHeight: 300)
            } else {
              ContentUnavailableView(
                L10n.t("Empty Folder"),
                systemImage: "folder",
                description: Text(L10n.t("No items found in this location."))
              )
              .frame(maxWidth: .infinity, minHeight: 300)
            }
          } else {
            #if !os(macOS)
            CinemaSectionHeader(
              title: parentID == nil ? source.displayName : navigationTitleText,
              subtitle: headerSubtitle
            )
            #endif

            LazyVGrid(columns: columns, spacing: 28) {
              ForEach(items) { item in
                Button {
                  handlePrimaryTap(item)
                } label: {
                  SourceBrowseCardView(item: item, width: cardWidth)
                }
                .buttonStyle(.plain)
                .contextMenu {
                  contextMenuItems(for: item)
                }
                .onAppear {
                  if item.id == items.last?.id,
                     hasMore,
                     !isLoading,
                     !isLoadingMore,
                     loadMoreErrorMessage == nil
                  {
                    Task { await loadMoreItems() }
                  }
                }
              }
            }

            if isLoadingMore {
              ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else if let loadMoreErrorMessage {
              VStack(spacing: 10) {
                Text(loadMoreErrorMessage)
                  .font(.system(size: 12.5))
                  .foregroundStyle(TheaterTheme.textSecondary)
                  .multilineTextAlignment(.center)
                Button(L10n.t("Retry")) {
                  Task { await loadMoreItems() }
                }
                .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 20)
            }
          }
        }
        .padding(.horizontal, horizontalPadding)
        #if os(macOS)
        .padding(.top, 26)
        .padding(.bottom, 48)
        #else
        .padding(.vertical, 20)
        #endif
      }
      .refreshable {
        await loadItems()
      }
    }
    .navigationTitle(navigationTitleText)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: scopeKey) {
      let currentScope = scopeKey
      let isNewScope = loadedScopeKey != currentScope
      if isNewScope {
        loadedScopeKey = currentScope
        availableGenres = []
        filter = .default
        resetListState()
      }
      await loadItems()
      if isNewScope, canFilter, isLibraryOrFolder {
        await loadGenres()
      }
    }
    .onChange(of: filter) { _, _ in
      guard loadedScopeKey == scopeKey else { return }
      scheduleReload(clearExistingItems: true)
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      scheduleReload(clearExistingItems: false)
    }
    .onDisappear {
      loadTask?.cancel()
    }
    .sheet(item: $reauthMode) { mode in
      EmbySourceEditorSheet(mode: mode) {
        Task { await loadItems() }
      }
      .preferredColorScheme(appearanceMode.preferredColorScheme)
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
  private func contextMenuItems(for item: SourceBrowseItem) -> some View {
    if item.isPlayable {
      Button {
        launchDirectPlayback(for: item)
      } label: {
        Label(L10n.t("Play from This Source"), systemImage: "play.fill")
      }
    }
    if let canonicalID = item.canonicalID {
      Button {
        onSelectMedia(canonicalID)
      } label: {
        Label(L10n.t("View Details"), systemImage: "info.circle")
      }
    }
    if item.isContainer {
      Button {
        onOpenContainer(item)
      } label: {
        Label(L10n.t("Open Folder"), systemImage: "folder")
      }
    }
  }

  private var unauthorizedView: some View {
    VStack(spacing: 12) {
      Image(systemName: "lock")
        .font(.system(size: 28, weight: .light))
        .foregroundStyle(.red)
      Text(L10n.t("Authentication expired (401)"))
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(TheaterTheme.textPrimary)
      Text(L10n.t("Sign in again to continue browsing this source."))
        .font(.system(size: 13))
        .foregroundStyle(TheaterTheme.textSecondary)
      Button(L10n.t("Re-Login")) {
        reauthMode = .edit(source, focusReauth: true)
      }
      .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
    }
    .frame(maxWidth: .infinity, minHeight: 280)
    .padding(24)
    .gallerySculptedSurface(cornerRadius: 16)
  }

  private func errorView(_ message: String) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 28, weight: .light))
        .foregroundStyle(TheaterTheme.hdrAmber)
      Text(message)
        .font(.system(size: 13))
        .foregroundStyle(TheaterTheme.textSecondary)
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
      Button(L10n.t("Retry")) {
        Task { await loadItems() }
      }
      .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
    }
    .frame(maxWidth: .infinity, minHeight: 280)
  }

  private func handlePrimaryTap(_ item: SourceBrowseItem) {
    if let canonicalID = item.canonicalID, (item.kind == .movie || item.kind == .series) {
      onSelectMedia(canonicalID)
      return
    }
    if item.isContainer {
      onOpenContainer(item)
      return
    }
    if item.isPlayable {
      launchDirectPlayback(for: item)
    }
  }

  private func launchDirectPlayback(for item: SourceBrowseItem) {
    guard let request = PlaybackLaunchRequest.direct(from: item) else { return }
    #if os(macOS)
    let id = container.registerPlaybackRequest(request)
    openWindow(id: TheaterWindowID.player, value: id)
    #else
    activePlayback = request
    #endif
  }

  // MARK: - Filter Controls

  #if os(macOS)
  private var macFilterControls: some View {
    HStack(spacing: 16) {
      Menu {
        ForEach(source.kind.supportedBrowseSorts) { option in
          Button {
            filter.sort = option
          } label: {
            if filter.sort == option {
              Label(option.title, systemImage: "checkmark")
            } else {
              Text(option.title)
            }
          }
        }
      } label: {
        GalleryInlineMenuLabel(
          title: filter.sort.title,
          isActive: filter.sort != .defaultOrder
        )
      }
      .menuStyle(.borderlessButton)
      .fixedSize()

      Rectangle()
        .fill(TheaterTheme.borderSubtle)
        .frame(width: 0.5, height: 13)

      if isLibraryOrFolder, !availableGenres.isEmpty {
        Menu {
          Button {
            filter.genre = nil
          } label: {
            if filter.genre == nil {
              Label(L10n.t("All Genres"), systemImage: "checkmark")
            } else {
              Text(L10n.t("All Genres"))
            }
          }

          Divider()

          ForEach(availableGenres, id: \.self) { genre in
            Button {
              filter.genre = genre
            } label: {
              if filter.genre == genre {
                Label(genre, systemImage: "checkmark")
              } else {
                Text(genre)
              }
            }
          }
        } label: {
          GalleryInlineMenuLabel(
            title: filter.genre ?? L10n.t("All Genres"),
            isActive: filter.genre != nil
          )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
      }

      if isLibraryOrFolder && (source.kind.supportsBrowseEraFilter || source.kind.supportsBrowseRatingFilter) {
        if source.kind.supportsBrowseEraFilter {
          Menu {
            ForEach(SourceBrowseEraFilter.allCases) { era in
              Button {
                filter.era = era
              } label: {
                if filter.era == era {
                  Label(era.title, systemImage: "checkmark")
                } else {
                  Text(era.title)
                }
              }
            }
          } label: {
            GalleryInlineMenuLabel(
              title: filter.era.title,
              isActive: filter.era != .all
            )
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
        }

        if source.kind.supportsBrowseRatingFilter {
          Menu {
            ForEach(SourceBrowseRatingFilter.allCases) { rating in
              Button {
                filter.rating = rating
              } label: {
                if filter.rating == rating {
                  Label(rating.title, systemImage: "checkmark")
                } else {
                  Text(rating.title)
                }
              }
            }
          } label: {
            GalleryInlineMenuLabel(
              title: filter.rating.title,
              isActive: filter.rating != .all
            )
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
        }
      }

      Menu {
        ForEach(SourceBrowseWatchFilter.allCases) { state in
          Button {
            filter.watchState = state
          } label: {
            if filter.watchState == state {
              Label(state.title, systemImage: "checkmark")
            } else {
              Text(state.title)
            }
          }
        }
      } label: {
        GalleryInlineMenuLabel(
          title: filter.watchState.title,
          isActive: filter.watchState != .all
        )
      }
      .menuStyle(.borderlessButton)
      .fixedSize()

      if filter.hasActiveFilters {
        Button(L10n.t("Reset Filters")) {
          filter = .default
        }
        .font(.system(size: 12, weight: .regular))
        .foregroundStyle(TheaterTheme.textTertiary)
        .buttonStyle(.plain)
      }
    }
    .padding(.trailing, 40)
  }
  #endif

  #if !os(macOS)
  private var iosFilterBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        Menu {
          ForEach(source.kind.supportedBrowseSorts) { option in
            Button {
              filter.sort = option
            } label: {
              if filter.sort == option {
                Label(option.title, systemImage: "checkmark")
              } else {
                Text(option.title)
              }
            }
          }
        } label: {
          browseFilterPill(
            icon: "arrow.up.arrow.down",
            title: filter.sort.title,
            isActive: filter.sort != .defaultOrder
          )
        }
        .buttonStyle(.plain)

        Menu {
          ForEach(SourceBrowseWatchFilter.allCases) { state in
            Button {
              filter.watchState = state
            } label: {
              if filter.watchState == state {
                Label(state.title, systemImage: "checkmark")
              } else {
                Text(state.title)
              }
            }
          }
        } label: {
          browseFilterPill(
            icon: "eye",
            title: filter.watchState.title,
            isActive: filter.watchState != .all
          )
        }
        .buttonStyle(.plain)

        if isLibraryOrFolder, !availableGenres.isEmpty {
          Menu {
            Button {
              filter.genre = nil
            } label: {
              if filter.genre == nil {
                Label(L10n.t("All Genres"), systemImage: "checkmark")
              } else {
                Text(L10n.t("All Genres"))
              }
            }
            Divider()
            ForEach(availableGenres, id: \.self) { genre in
              Button {
                filter.genre = genre
              } label: {
                if filter.genre == genre {
                  Label(genre, systemImage: "checkmark")
                } else {
                  Text(genre)
                }
              }
            }
          } label: {
            browseFilterPill(
              icon: "theatermasks",
              title: filter.genre ?? L10n.t("All Genres"),
              isActive: filter.genre != nil
            )
          }
          .buttonStyle(.plain)
        }

        if isLibraryOrFolder && (source.kind.supportsBrowseEraFilter || source.kind.supportsBrowseRatingFilter) {
          if source.kind.supportsBrowseEraFilter {
            Menu {
              ForEach(SourceBrowseEraFilter.allCases) { era in
                Button {
                  filter.era = era
                } label: {
                  if filter.era == era {
                    Label(era.title, systemImage: "checkmark")
                  } else {
                    Text(era.title)
                  }
                }
              }
            } label: {
              browseFilterPill(
                icon: "calendar",
                title: filter.era.title,
                isActive: filter.era != .all
              )
            }
            .buttonStyle(.plain)
          }

          if source.kind.supportsBrowseRatingFilter {
            Menu {
              ForEach(SourceBrowseRatingFilter.allCases) { rating in
                Button {
                  filter.rating = rating
                } label: {
                  if filter.rating == rating {
                    Label(rating.title, systemImage: "checkmark")
                  } else {
                    Text(rating.title)
                  }
                }
              }
            } label: {
              browseFilterPill(
                icon: "star",
                title: filter.rating.title,
                isActive: filter.rating != .all
              )
            }
            .buttonStyle(.plain)
          }
        }

        if filter.hasActiveFilters {
          Button {
            filter = .default
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
              Text(L10n.t("Reset Filters"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
            }
            .foregroundStyle(TheaterTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(TheaterTheme.surfaceCard, in: Capsule())
            .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.7))
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private func browseFilterPill(icon: String, title: String, isActive: Bool) -> some View {
    HStack(spacing: 5) {
      Image(systemName: icon)
        .font(.system(size: 10.5, weight: .semibold))
      Text(title)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .lineLimit(1)
      Image(systemName: "chevron.down")
        .font(.system(size: 9, weight: .bold))
        .opacity(0.65)
    }
    .foregroundStyle(isActive ? .white : TheaterTheme.textSecondary)
    .padding(.horizontal, 11)
    .padding(.vertical, 6)
    .background(
      Capsule()
        .fill(isActive ? theaterAccent : TheaterTheme.surfaceCard)
        .overlay(
          Capsule()
            .strokeBorder(isActive ? Color.white.opacity(0.24) : TheaterTheme.borderSubtle, lineWidth: 0.8)
        )
    )
  }
  #endif

  // MARK: - Data Loading

  private func resetListState() {
    items = []
    seenItemIDs = []
    nextStartIndex = 0
    totalCount = nil
    hasMore = false
    loadMoreErrorMessage = nil
  }

  private func scheduleReload(clearExistingItems: Bool) {
    loadTask?.cancel()
    if clearExistingItems {
      resetListState()
    }
    loadTask = Task {
      await loadItems()
    }
  }

  private func loadGenres() async {
    let targetScope = scopeKey
    guard let provider = container.sourceRegistry.provider(for: source.kind),
          let secret = try? await container.store.loadSecret(for: source.id)
    else { return }
    guard let genres = try? await provider.fetchBrowseGenres(
      parentID: parentID,
      config: source,
      secret: secret
    ), !Task.isCancelled, loadedScopeKey == targetScope else { return }
    availableGenres = genres
  }

  private func loadItems() async {
    loadGeneration += 1
    let generation = loadGeneration
    let activeFilter = filter
    isLoading = true
    isLoadingMore = false
    isUnauthorized = false
    errorMessage = nil
    loadMoreErrorMessage = nil
    defer {
      if generation == loadGeneration {
        isLoading = false
      }
    }

    guard let provider = container.sourceRegistry.provider(for: source.kind),
          let secret = try? await container.store.loadSecret(for: source.id)
    else {
      guard generation == loadGeneration, !Task.isCancelled else { return }
      isUnauthorized = true
      return
    }
    do {
      let page = try await provider.browseItemsPage(
        parentID: parentID,
        parentKind: parentKind,
        startIndex: 0,
        limit: pageSize,
        filter: activeFilter,
        config: source,
        secret: secret
      )
      guard generation == loadGeneration, !Task.isCancelled else { return }
      var seen = Set<String>()
      var uniqueItems: [SourceBrowseItem] = []
      uniqueItems.reserveCapacity(page.items.count)
      for item in page.items where seen.insert(item.id).inserted {
        uniqueItems.append(item)
      }
      items = uniqueItems
      seenItemIDs = seen
      nextStartIndex = page.startIndex + page.items.count
      totalCount = page.totalCount
      hasMore = !page.items.isEmpty && page.hasMore
      try? container.store.updateSourceLastConnected(id: source.id, date: .now)
    } catch is CancellationError {
      return
    } catch let authError as any MediaSourceAuthClassifiable where authError.isAuthenticationExpired {
      guard generation == loadGeneration, !Task.isCancelled else { return }
      isUnauthorized = true
    } catch {
      guard generation == loadGeneration, !Task.isCancelled else { return }
      errorMessage = error.localizedDescription
    }
  }

  private func loadMoreItems() async {
    guard !isLoading, !isLoadingMore, hasMore else { return }
    let generation = loadGeneration
    let activeFilter = filter
    isLoadingMore = true
    loadMoreErrorMessage = nil
    defer {
      if generation == loadGeneration {
        isLoadingMore = false
      }
    }

    guard let provider = container.sourceRegistry.provider(for: source.kind),
          let secret = try? await container.store.loadSecret(for: source.id)
    else {
      guard generation == loadGeneration, !Task.isCancelled else { return }
      isUnauthorized = true
      return
    }

    var emptyNewPages = 0
    while hasMore, !Task.isCancelled, generation == loadGeneration {
      do {
        let page = try await provider.browseItemsPage(
          parentID: parentID,
          parentKind: parentKind,
          startIndex: nextStartIndex,
          limit: pageSize,
          filter: activeFilter,
          config: source,
          secret: secret
        )
        guard generation == loadGeneration, !Task.isCancelled else { return }
        var appendedCount = 0
        for item in page.items where seenItemIDs.insert(item.id).inserted {
          items.append(item)
          appendedCount += 1
        }
        nextStartIndex = page.startIndex + page.items.count
        if let pageTotal = page.totalCount {
          totalCount = pageTotal
        }
        hasMore = !page.items.isEmpty && page.hasMore

        if appendedCount > 0 || !hasMore {
          break
        }
        emptyNewPages += 1
        if emptyNewPages >= 3 {
          break
        }
      } catch is CancellationError {
        return
      } catch let authError as any MediaSourceAuthClassifiable where authError.isAuthenticationExpired {
        guard generation == loadGeneration, !Task.isCancelled else { return }
        isUnauthorized = true
        break
      } catch {
        guard generation == loadGeneration, !Task.isCancelled else { return }
        loadMoreErrorMessage = error.localizedDescription
        break
      }
    }
  }
}

private extension SourceBrowseSort {
  var title: String {
    switch self {
    case .defaultOrder: L10n.t("Default")
    case .recentlyAdded: L10n.t("Recently Added")
    case .newest: L10n.t("Newest")
    case .topRated: L10n.t("Top Rated")
    case .name: L10n.t("A-Z")
    }
  }
}

private extension SourceBrowseWatchFilter {
  var title: String {
    switch self {
    case .all: L10n.t("All")
    case .unwatched: L10n.t("Unwatched")
    case .watched: L10n.t("Watched")
    case .favorite: L10n.t("Favorite")
    }
  }
}

private extension SourceBrowseEraFilter {
  private static var thisYear: Int {
    Calendar.current.component(.year, from: .now)
  }

  var title: String {
    switch self {
    case .all: L10n.t("All Years")
    case .currentYear: String(Self.thisYear)
    case .lastYear: String(Self.thisYear - 1)
    case .decade2020s: "2020s"
    case .decade2010s: "2010s"
    case .decade2000s: "2000s"
    case .decade1990s: "1990s"
    case .classic: L10n.t("Classic (<1990)")
    }
  }
}

private extension SourceBrowseRatingFilter {
  var title: String {
    switch self {
    case .all: L10n.t("Any Rating")
    case .seven: "7.0+"
    case .eight: "8.0+"
    case .eightFive: "8.5+"
    }
  }
}

/// 与「静谧画廊」电影/剧集海报卡保持一致的播放源直览卡片
private struct SourceBrowseCardView: View {
  @Environment(\.colorScheme) private var colorScheme
  let item: SourceBrowseItem
  let width: CGFloat

  @State private var isHovering = false

  private var isLandscape: Bool {
    item.kind == .episode || item.kind == .video
  }

  private var imageHeight: CGFloat {
    isLandscape ? width * 9.0 / 16.0 : width * 1.5
  }

  private var placeholderSymbol: String {
    switch item.kind {
    case .library, .folder: "folder"
    case .movie: "film"
    case .series, .season: "tv"
    case .episode, .video: "play.rectangle"
    }
  }

  private var metadataText: String? {
    switch item.kind {
    case .library:
      if let subtitle = item.subtitle, let count = Int(subtitle) {
        return L10n.format("%lld items", count)
      }
      return item.subtitle
    case .movie, .series, .season:
      if let year = item.year { return String(year) }
      return item.subtitle
    case .episode, .video, .folder:
      return item.subtitle ?? item.year.map { String($0) }
    }
  }

  private var resolutionBadge: String? {
    item.streams.first?.resolutionBadge
  }

  var body: some View {
    #if os(macOS)
    macCard
    #else
    iosCard
    #endif
  }

  #if os(macOS)
  private var macCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      SourceItemImageView(
        url: item.imageURL,
        headers: item.imageHeaders,
        placeholderSymbol: placeholderSymbol
      )
      .frame(width: width, height: imageHeight)
      .brightness(isHovering ? 0.03 : 0)
      .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .strokeBorder(
            colorScheme == .dark
              ? Color.white.opacity(isHovering ? 0.22 : 0.08)
              : Color.black.opacity(isHovering ? 0.10 : 0.045),
            lineWidth: 0.6
          )
      )
      .shadow(
        color: isHovering ? TheaterTheme.hoverShadowColor : TheaterTheme.shadowColor,
        radius: isHovering ? 22 : 12,
        y: isHovering ? 12 : 6
      )
      .offset(y: isHovering ? -4 : 0)
      .animation(.easeOut(duration: 0.24), value: isHovering)

      VStack(alignment: .leading, spacing: 3) {
        Text(item.title)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
          .lineLimit(1)

        HStack(spacing: 5) {
          if item.isPlayable {
            Circle()
              .fill(TheaterTheme.successGreen)
              .frame(width: 5, height: 5)
          }

          if let metadataText {
            Text(metadataText)
              .font(.system(size: 11.5, weight: .regular).monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
              .lineLimit(1)
          }

          if metadataText != nil, resolutionBadge != nil {
            Text("·")
              .font(.system(size: 11.5))
              .foregroundStyle(TheaterTheme.textTertiary)
          }

          if let resolutionBadge {
            Text(resolutionBadge)
              .font(.system(size: 11.5, weight: .regular).monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
          }

          Spacer(minLength: 0)
        }
      }
      .padding(.horizontal, 1)
    }
    .frame(width: width, alignment: .leading)
    .contentShape(Rectangle())
    .onHover { hovering in
      isHovering = hovering
    }
  }
  #endif

  #if !os(macOS)
  private var iosCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      ZStack(alignment: .bottomLeading) {
        SourceItemImageView(
          url: item.imageURL,
          headers: item.imageHeaders,
          placeholderSymbol: placeholderSymbol
        )
        .frame(width: width, height: imageHeight)

        LinearGradient(
          colors: [.clear, .clear, .black.opacity(0.65)],
          startPoint: .top,
          endPoint: .bottom
        )

        VStack {
          HStack {
            if item.isPlayable {
              HStack(spacing: 3) {
                Circle()
                  .fill(TheaterTheme.successGreen)
                  .frame(width: 6, height: 6)
                Text(L10n.t("Playable"))
                  .font(.system(size: 9.5, weight: .bold, design: .rounded))
                  .foregroundStyle(.white)
              }
              .padding(.horizontal, 6.5)
              .padding(.vertical, 3)
              .background(.black.opacity(0.62), in: Capsule())
              .overlay(Capsule().strokeBorder(TheaterTheme.successGreen.opacity(0.55), lineWidth: 0.7))
              .padding(7)
            }
            Spacer()
          }
          Spacer()
        }

        HStack(spacing: 4) {
          if let kindBadge {
            Text(kindBadge)
              .font(.system(size: 9, weight: .bold, design: .rounded))
              .tracking(0.5)
              .foregroundStyle(.white.opacity(0.92))
              .padding(.horizontal, 6)
              .padding(.vertical, 2.5)
              .background(.black.opacity(0.58), in: Capsule())
              .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
          }
          Spacer(minLength: 4)
          if item.isContainer {
            Image(systemName: "chevron.right")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(.white.opacity(0.92))
              .padding(4)
              .background(.black.opacity(0.55), in: Circle())
          }
        }
        .padding(7)
      }
      .frame(width: width, height: imageHeight)
      .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8)
      )
      .shadow(color: TheaterTheme.shadowColor, radius: 8, y: 4)

      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
          .font(.system(size: 13.5, weight: .semibold, design: .rounded))
          .foregroundStyle(TheaterTheme.textPrimary)
          .lineLimit(1)

        if let metadataText {
          Text(metadataText)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(TheaterTheme.textTertiary)
            .lineLimit(1)
        }
      }
    }
    .frame(width: width, alignment: .leading)
  }

  private var kindBadge: String? {
    switch item.kind {
    case .movie: L10n.t("MOVIE")
    case .series: L10n.t("SERIES")
    default: nil
    }
  }
  #endif
}

extension PlaybackLaunchRequest {
  /// 从源直览/直搜条目构造直出播放请求；无 TMDB ID 的未刮削视频自动标记 isCatalogBacked = false，防止污染本地进度表
  static func direct(from item: SourceBrowseItem) -> PlaybackLaunchRequest? {
    guard let best = item.streams.first else { return nil }
    let hasCatalogID = item.canonicalID != nil
    let resolvedID = item.canonicalID ?? CanonicalMediaID(kind: item.kind == .episode ? .tv : .movie, tmdbID: 0)
    let syntheticDetail = MediaDetail(
      canonicalID: resolvedID,
      imdbID: nil,
      title: item.title,
      originalTitle: nil,
      tagline: nil,
      overview: item.overview,
      posterPath: nil,
      backdropPath: nil,
      logoPath: nil,
      releaseDate: item.year.map { "\($0)-01-01" },
      runtimeMinutes: nil,
      voteAverage: nil,
      status: nil,
      genres: [],
      cast: [],
      seasons: [],
      recommendations: []
    )
    return PlaybackLaunchRequest(
      media: syntheticDetail,
      seasonNumber: item.seasonNumber,
      episodeNumber: item.episodeNumber,
      episodeTitle: item.kind == .episode ? item.title : nil,
      seasonEpisodes: [],
      initialStream: best,
      availableStreams: item.streams,
      isCatalogBacked: hasCatalogID
    )
  }
}
