import SwiftUI

struct DiscoverGridView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let kind: MediaKind
  var kindBinding: Binding<MediaKind>? = nil
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var genres: [MediaGenre] = []
  @State private var selectedGenreID: Int?
  @State private var sortBy: String = "popularity.desc"
  @State private var playableOnly = false
  @State private var items: [MediaSummary] = []
  @State private var currentPage = 1
  @State private var totalPages = 1
  @State private var isLoading = false
  @State private var errorMessage: String?

  private var cardWidth: CGFloat {
    #if os(iOS)
    112
    #else
    160
    #endif
  }

  private var columns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 158, maximum: 184), spacing: 20)]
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
        VStack(alignment: .leading, spacing: 20) {
          filterBar

          if let errorMessage, items.isEmpty {
            VStack(spacing: 12) {
              Text(errorMessage)
                .font(.callout)
                .foregroundStyle(TheaterTheme.textSecondary)
                .textSelection(.enabled)
              Button(L10n.t("Retry")) {
                Task { await reload() }
              }
              .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
            }
            .frame(maxWidth: .infinity, minHeight: 260)
          } else {
            LazyVGrid(columns: columns, spacing: 22) {
              ForEach(displayedItems) { item in
                Button {
                  onSelectMedia(item.canonicalID)
                } label: {
                  PosterCardView(
                    item: item,
                    width: cardWidth,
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

            if playableOnly && displayedItems.isEmpty && !isLoading {
              ContentUnavailableView(
                L10n.t("No Playable Titles in Current Filter"),
                systemImage: "play.slash",
                description: Text(L10n.t("Try clearing genre filters, loading more pages, or syncing your playable index in Sources."))
              )
              .frame(maxWidth: .infinity, minHeight: 220)
            }

            if isLoading {
              ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
          }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 18)
      }
    }
    .navigationTitle(kindBinding != nil ? L10n.t("Catalog") : (kind == .movie ? L10n.t("Movies") : L10n.t("TV Shows")))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: "\(kind.rawValue)-\(appLanguageRaw)") {
      await loadGenresAndInitial()
    }
    .onChange(of: selectedGenreID) {
      Task { await reload() }
    }
    .onChange(of: sortBy) {
      Task { await reload() }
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
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await reload() }
    }
  }

  private var displayedItems: [MediaSummary] {
    guard playableOnly else { return items }
    return items.filter { container.isMediaPlayable($0.canonicalID) }
  }

  private var filterBar: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        if let kindBinding {
          HStack(spacing: 4) {
            mediaKindPill(title: L10n.t("Movies"), target: .movie, binding: kindBinding)
            mediaKindPill(title: L10n.t("TV Shows"), target: .tv, binding: kindBinding)
          }
          .padding(3)
          .background(TheaterTheme.surfaceCard, in: Capsule())
          .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
        }

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            sortPill(title: L10n.t("Popular"), value: "popularity.desc")
            sortPill(title: L10n.t("Top Rated"), value: "vote_average.desc")
            sortPill(
              title: L10n.t("Newest"),
              value: kind == .movie ? "primary_release_date.desc" : "first_air_date.desc"
            )
            if !container.playableCanonicalKeys.isEmpty {
              Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                  playableOnly.toggle()
                }
              } label: {
                HStack(spacing: 5) {
                  Image(systemName: playableOnly ? "checkmark.circle.fill" : "play.circle")
                    .font(.system(size: 11.5, weight: .semibold))
                  Text(L10n.t("Playable Only"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(playableOnly ? .white : TheaterTheme.successGreen)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                  Capsule()
                    .fill(playableOnly ? TheaterTheme.successGreen : TheaterTheme.surfaceCard)
                    .overlay(
                      Capsule()
                        .strokeBorder(
                          playableOnly ? Color.white.opacity(0.25) : TheaterTheme.successGreen.opacity(0.45),
                          lineWidth: 0.85
                        )
                    )
                )
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

      if !genres.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            genreChip(title: L10n.t("All Genres"), genreID: nil)
            ForEach(genres) { genre in
              genreChip(title: genre.name, genreID: genre.id)
            }
          }
        }
      }
    }
  }

  private func mediaKindPill(title: String, target: MediaKind, binding: Binding<MediaKind>) -> some View {
    let active = binding.wrappedValue == target
    return Button {
      withAnimation(.easeInOut(duration: 0.18)) {
        binding.wrappedValue = target
      }
    } label: {
      Text(title)
        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
        .foregroundStyle(active ? Color.white : TheaterTheme.textSecondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(active ? theaterAccent : .clear, in: Capsule())
    }
    .buttonStyle(.plain)
  }

  private func sortPill(title: String, value: String) -> some View {
    let active = sortBy == value
    return Button {
      sortBy = value
    } label: {
      Text(title)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(active ? .white : TheaterTheme.textSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
          Capsule()
            .fill(active ? theaterAccent : TheaterTheme.surfaceCard)
            .overlay(
              Capsule()
                .strokeBorder(active ? Color.white.opacity(0.25) : TheaterTheme.borderSubtle, lineWidth: 0.8)
            )
        )
    }
    .buttonStyle(.plain)
  }

  private func genreChip(title: String, genreID: Int?) -> some View {
    let isSelected = selectedGenreID == genreID
    return Button {
      selectedGenreID = genreID
    } label: {
      Text(title)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .padding(.horizontal, 11)
        .padding(.vertical, 5.5)
        .background(
          Capsule()
            .fill(isSelected ? TheaterTheme.textPrimary : TheaterTheme.surfaceCard)
            .overlay(
              Capsule()
                .strokeBorder(isSelected ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
            )
        )
        .foregroundStyle(isSelected ? TheaterTheme.canvasTop : TheaterTheme.textPrimary.opacity(0.84))
    }
    .buttonStyle(.plain)
  }

  private func loadGenresAndInitial() async {
    selectedGenreID = nil
    sortBy = "popularity.desc"
    if let loadedGenres = try? await container.catalogProvider.fetchGenres(kind: kind) {
      genres = loadedGenres
    }
    await reload()
  }

  private func reload() async {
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

  /// 开启「仅看可播」时最多连续向后拉取 5 页以填满海报墙，避免筛选后页面稀疏
  private func ensurePlayableItemsLoaded(targetMinimum: Int = 12) async {
    var extraPagesFetched = 0
    while playableOnly && displayedItems.count < targetMinimum && currentPage < totalPages && extraPagesFetched < 5 {
      await fetchPage(currentPage + 1, append: true)
      extraPagesFetched += 1
    }
  }

  private func fetchPage(_ page: Int, append: Bool) async {
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    let filter = DiscoverFilter(
      kind: kind,
      sortBy: sortBy,
      genreIDs: selectedGenreID.map { [$0] } ?? [],
      minVoteAverage: sortBy == "vote_average.desc" ? 6.5 : nil,
      page: page
    )
    do {
      let result = try await container.catalogProvider.discover(filter)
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
      errorMessage = error.localizedDescription
    }
  }
}
