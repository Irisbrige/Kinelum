import SwiftUI

struct DiscoverGridView: View {
  private enum DiscoverSortOption: String, CaseIterable, Identifiable {
    case popular
    case topRated
    case newest
    case upcoming

    var id: String { rawValue }

    var title: String {
      switch self {
      case .popular: L10n.t("Popular")
      case .topRated: L10n.t("Top Rated")
      case .newest: L10n.t("Newest")
      case .upcoming: L10n.t("Upcoming")
      }
    }

    func apiSortBy(for kind: MediaKind) -> String {
      switch self {
      case .popular, .upcoming:
        return "popularity.desc"
      case .topRated:
        return "vote_average.desc"
      case .newest:
        return kind == .movie ? "primary_release_date.desc" : "first_air_date.desc"
      }
    }
  }

  private enum DiscoverEraFilter: String, CaseIterable, Identifiable {
    case all
    case currentYear
    case lastYear
    case decade2020s
    case decade2010s
    case decade2000s
    case decade1990s
    case classic

    var id: String { rawValue }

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

    var yearParameter: Int? {
      switch self {
      case .currentYear: Self.thisYear
      case .lastYear: Self.thisYear - 1
      default: nil
      }
    }

    var dateRange: (gte: String?, lte: String?) {
      switch self {
      case .all, .currentYear, .lastYear:
        return (nil, nil)
      case .decade2020s:
        return ("2020-01-01", "2029-12-31")
      case .decade2010s:
        return ("2010-01-01", "2019-12-31")
      case .decade2000s:
        return ("2000-01-01", "2009-12-31")
      case .decade1990s:
        return ("1990-01-01", "1999-12-31")
      case .classic:
        return (nil, "1989-12-31")
      }
    }
  }

  private enum DiscoverLanguageFilter: String, CaseIterable, Identifiable {
    case all
    case zh
    case en
    case ja
    case ko
    case fr
    case es

    var id: String { rawValue }

    var title: String {
      switch self {
      case .all: L10n.t("All Languages")
      case .zh: L10n.t("Chinese")
      case .en: L10n.t("English")
      case .ja: L10n.t("Japanese")
      case .ko: L10n.t("Korean")
      case .fr: L10n.t("French")
      case .es: L10n.t("Spanish")
      }
    }

    var isoCode: String? {
      self == .all ? nil : rawValue
    }
  }

  private enum DiscoverNetworkFilter: Int, CaseIterable, Identifiable {
    case all = 0
    case netflix = 213
    case appleTV = 2552
    case hbo = 49
    case disneyPlus = 2739
    case primeVideo = 1024
    case bbc = 4

    var id: Int { rawValue }

    var title: String {
      switch self {
      case .all: L10n.t("All Networks")
      case .netflix: "Netflix"
      case .appleTV: "Apple TV+"
      case .hbo: "HBO"
      case .disneyPlus: "Disney+"
      case .primeVideo: "Prime Video"
      case .bbc: "BBC"
      }
    }

    var networkIDs: [Int] {
      self == .all ? [] : [rawValue]
    }
  }

  private enum DiscoverRatingFilter: String, CaseIterable, Identifiable {
    case all
    case seven
    case eight
    case eightFive

    var id: String { rawValue }

    var title: String {
      switch self {
      case .all: L10n.t("Any Rating")
      case .seven: "7.0+"
      case .eight: "8.0+"
      case .eightFive: "8.5+"
      }
    }

    var minVoteAverage: Double? {
      switch self {
      case .all: nil
      case .seven: 7.0
      case .eight: 8.0
      case .eightFive: 8.5
      }
    }
  }

  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let kind: MediaKind
  var kindBinding: Binding<MediaKind>? = nil
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var genres: [MediaGenre] = []
  @State private var selectedGenreIDs: Set<Int> = []
  @State private var sortOption: DiscoverSortOption = .popular
  @State private var selectedEra: DiscoverEraFilter = .all
  @State private var selectedLanguage: DiscoverLanguageFilter = .all
  @State private var selectedNetwork: DiscoverNetworkFilter = .all
  @State private var selectedRating: DiscoverRatingFilter = .all
  @State private var playableOnly = false
  @State private var items: [MediaSummary] = []
  @State private var currentPage = 1
  @State private var totalPages = 1
  @State private var isLoading = false
  @State private var errorMessage: String?
  @State private var loadedKind: MediaKind?
  @State private var fetchTask: Task<Void, Never>?

  private static let isoDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
  }()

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

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    36
    #endif
  }

  private var hasActiveFilters: Bool {
    !selectedGenreIDs.isEmpty
      || sortOption != .popular
      || selectedEra != .all
      || selectedLanguage != .all
      || (kind == .tv && selectedNetwork != .all)
      || selectedRating != .all
      || playableOnly
  }

  private var filterSignature: String {
    let genrePart = selectedGenreIDs.sorted().map(String.init).joined(separator: ",")
    let networkPart = kind == .tv ? String(selectedNetwork.rawValue) : "0"
    return "\(sortOption.rawValue)|\(selectedEra.rawValue)|\(selectedLanguage.rawValue)|\(networkPart)|\(selectedRating.rawValue)|\(genrePart)"
  }

  private var selectedGenreMenuTitle: String {
    guard !selectedGenreIDs.isEmpty else { return L10n.t("All Genres") }
    let names = genres.filter { selectedGenreIDs.contains($0.id) }.map(\.name)
    if names.count == 1, let first = names.first {
      return first
    }
    return "\(names.first ?? L10n.t("All Genres")) +\(max(names.count - 1, 0))"
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 28) {
          #if os(macOS)
          macGalleryHeader
          #else
          iosFilterBar
          #endif

          if let errorMessage, items.isEmpty {
            VStack(spacing: 12) {
              Text(errorMessage)
                .font(.callout)
                .foregroundStyle(TheaterTheme.textSecondary)
                .textSelection(.enabled)
              Button(L10n.t("Retry")) {
                scheduleReload()
              }
              .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
            }
            .frame(maxWidth: .infinity, minHeight: 260)
          } else {
            LazyVGrid(columns: columns, spacing: 28) {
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

            if displayedItems.isEmpty && !isLoading {
              if playableOnly {
                ContentUnavailableView(
                  L10n.t("No Playable Titles in Current Filter"),
                  systemImage: "play.slash",
                  description: Text(L10n.t("Try clearing genre filters, loading more pages, or syncing your playable index in Sources."))
                )
                .frame(maxWidth: .infinity, minHeight: 220)
              } else if hasActiveFilters {
                ContentUnavailableView(
                  L10n.t("No Titles Match Current Filters"),
                  systemImage: "line.3.horizontal.decrease.circle",
                  description: Text(L10n.t("Try broadening your genre, year, language, or rating filters."))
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
        .padding(.horizontal, horizontalPadding)
        #if os(macOS)
        .padding(.top, 26)
        .padding(.bottom, 48)
        #else
        .padding(.vertical, 18)
        #endif
      }
    }
    .navigationTitle(kindBinding != nil ? L10n.t("Catalog") : (kind == .movie ? L10n.t("Movies") : L10n.t("TV Shows")))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: "\(kind.rawValue)-\(appLanguageRaw)") {
      await loadGenresAndInitial()
    }
    .onChange(of: filterSignature) { _, _ in
      guard loadedKind == kind else { return }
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
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      scheduleReload()
    }
    .onDisappear {
      fetchTask?.cancel()
    }
  }

  private var displayedItems: [MediaSummary] {
    guard playableOnly else { return items }
    return items.filter { container.isMediaPlayable($0.canonicalID) }
  }

  // MARK: - macOS「静谧画廊」单行纯文字内联筛选页头

  #if os(macOS)
  private var macGalleryHeader: some View {
    MacGalleryPageHeader(title: kind == .movie ? L10n.t("Movies") : L10n.t("TV Shows")) {
      HStack(spacing: 16) {
        HStack(spacing: 14) {
          ForEach(DiscoverSortOption.allCases) { option in
            GalleryTextTabButton(
              title: option.title,
              isActive: sortOption == option
            ) {
              sortOption = option
              if option == .upcoming {
                selectedEra = .all
              }
            }
          }
        }

        Rectangle()
          .fill(TheaterTheme.borderSubtle)
          .frame(width: 0.5, height: 13)

        if !genres.isEmpty {
          Menu {
            Button {
              selectedGenreIDs.removeAll()
            } label: {
              if selectedGenreIDs.isEmpty {
                Label(L10n.t("All Genres"), systemImage: "checkmark")
              } else {
                Text(L10n.t("All Genres"))
              }
            }

            Divider()

            ForEach(genres) { genre in
              Button {
                if selectedGenreIDs.contains(genre.id) {
                  selectedGenreIDs.remove(genre.id)
                } else {
                  selectedGenreIDs.insert(genre.id)
                }
              } label: {
                if selectedGenreIDs.contains(genre.id) {
                  Label(genre.name, systemImage: "checkmark")
                } else {
                  Text(genre.name)
                }
              }
            }
          } label: {
            GalleryInlineMenuLabel(
              title: selectedGenreMenuTitle,
              isActive: !selectedGenreIDs.isEmpty
            )
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
        }

        Menu {
          ForEach(DiscoverEraFilter.allCases) { era in
            Button {
              selectedEra = era
              if era != .all && sortOption == .upcoming {
                sortOption = .popular
              }
            } label: {
              if selectedEra == era {
                Label(era.title, systemImage: "checkmark")
              } else {
                Text(era.title)
              }
            }
          }
        } label: {
          GalleryInlineMenuLabel(title: selectedEra.title, isActive: selectedEra != .all)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        Menu {
          ForEach(DiscoverLanguageFilter.allCases) { lang in
            Button {
              selectedLanguage = lang
            } label: {
              if selectedLanguage == lang {
                Label(lang.title, systemImage: "checkmark")
              } else {
                Text(lang.title)
              }
            }
          }
        } label: {
          GalleryInlineMenuLabel(title: selectedLanguage.title, isActive: selectedLanguage != .all)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        if kind == .tv {
          Menu {
            ForEach(DiscoverNetworkFilter.allCases) { network in
              Button {
                selectedNetwork = network
              } label: {
                if selectedNetwork == network {
                  Label(network.title, systemImage: "checkmark")
                } else {
                  Text(network.title)
                }
              }
            }
          } label: {
            GalleryInlineMenuLabel(title: selectedNetwork.title, isActive: selectedNetwork != .all)
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
        }

        Menu {
          ForEach(DiscoverRatingFilter.allCases) { rating in
            Button {
              selectedRating = rating
            } label: {
              if selectedRating == rating {
                Label(rating.title, systemImage: "checkmark")
              } else {
                Text(rating.title)
              }
            }
          }
        } label: {
          GalleryInlineMenuLabel(title: selectedRating.title, isActive: selectedRating != .all)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        if !container.playableCanonicalKeys.isEmpty {
          GalleryTextTabButton(
            title: L10n.t("Playable Only"),
            leadingDotColor: TheaterTheme.successGreen,
            isActive: playableOnly
          ) {
            withAnimation(.easeInOut(duration: 0.16)) {
              playableOnly.toggle()
            }
          }
        }

        if hasActiveFilters {
          Button(L10n.t("Reset Filters")) {
            resetAllFilters()
          }
          .font(.system(size: 12, weight: .regular))
          .foregroundStyle(TheaterTheme.textTertiary)
          .buttonStyle(.plain)
        }
      }
      .padding(.trailing, 40)
    }
  }
  #endif

  // MARK: - iOS Compact Filter Bar

  #if !os(macOS)
  private var iosFilterBar: some View {
    VStack(alignment: .leading, spacing: 11) {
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
            ForEach(DiscoverSortOption.allCases) { option in
              sortPill(option)
            }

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

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          Menu {
            ForEach(DiscoverEraFilter.allCases) { era in
              Button {
                selectedEra = era
                if era != .all && sortOption == .upcoming {
                  sortOption = .popular
                }
              } label: {
                if selectedEra == era {
                  Label(era.title, systemImage: "checkmark")
                } else {
                  Text(era.title)
                }
              }
            }
          } label: {
            filterMenuPill(icon: "calendar", title: selectedEra.title, isActive: selectedEra != .all)
          }
          .buttonStyle(.plain)

          Menu {
            ForEach(DiscoverLanguageFilter.allCases) { lang in
              Button {
                selectedLanguage = lang
              } label: {
                if selectedLanguage == lang {
                  Label(lang.title, systemImage: "checkmark")
                } else {
                  Text(lang.title)
                }
              }
            }
          } label: {
            filterMenuPill(icon: "globe", title: selectedLanguage.title, isActive: selectedLanguage != .all)
          }
          .buttonStyle(.plain)

          if kind == .tv {
            Menu {
              ForEach(DiscoverNetworkFilter.allCases) { network in
                Button {
                  selectedNetwork = network
                } label: {
                  if selectedNetwork == network {
                    Label(network.title, systemImage: "checkmark")
                  } else {
                    Text(network.title)
                  }
                }
              }
            } label: {
              filterMenuPill(icon: "tv", title: selectedNetwork.title, isActive: selectedNetwork != .all)
            }
            .buttonStyle(.plain)
          }

          Menu {
            ForEach(DiscoverRatingFilter.allCases) { rating in
              Button {
                selectedRating = rating
              } label: {
                if selectedRating == rating {
                  Label(rating.title, systemImage: "checkmark")
                } else {
                  Text(rating.title)
                }
              }
            }
          } label: {
            filterMenuPill(icon: "star.fill", title: selectedRating.title, isActive: selectedRating != .all)
          }
          .buttonStyle(.plain)

          if hasActiveFilters {
            Button {
              resetAllFilters()
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "xmark.circle.fill")
                  .font(.system(size: 11, weight: .semibold))
                Text(L10n.t("Reset Filters"))
                  .font(.system(size: 11.5, weight: .semibold, design: .rounded))
              }
              .foregroundStyle(TheaterTheme.textSecondary)
              .padding(.horizontal, 10)
              .padding(.vertical, 5.5)
              .background(TheaterTheme.surfaceCard, in: Capsule())
              .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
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

  private func filterMenuPill(icon: String, title: String, isActive: Bool) -> some View {
    HStack(spacing: 5) {
      Image(systemName: icon)
        .font(.system(size: 10.5, weight: .semibold))
      Text(title)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
      Image(systemName: "chevron.down")
        .font(.system(size: 9, weight: .bold))
        .opacity(0.75)
    }
    .foregroundStyle(isActive ? .white : TheaterTheme.textSecondary)
    .padding(.horizontal, 11)
    .padding(.vertical, 6)
    .background(
      Capsule()
        .fill(isActive ? theaterAccent : TheaterTheme.surfaceCard)
        .overlay(
          Capsule()
            .strokeBorder(isActive ? Color.white.opacity(0.25) : TheaterTheme.borderSubtle, lineWidth: 0.8)
        )
    )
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

  private func sortPill(_ option: DiscoverSortOption) -> some View {
    let active = sortOption == option
    return Button {
      sortOption = option
      if option == .upcoming {
        selectedEra = .all
      }
    } label: {
      Text(option.title)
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
    let isSelected: Bool = {
      if let genreID {
        return selectedGenreIDs.contains(genreID)
      }
      return selectedGenreIDs.isEmpty
    }()
    return Button {
      if let genreID {
        if selectedGenreIDs.contains(genreID) {
          selectedGenreIDs.remove(genreID)
        } else {
          selectedGenreIDs.insert(genreID)
        }
      } else {
        selectedGenreIDs.removeAll()
      }
    } label: {
      HStack(spacing: 4) {
        if genreID != nil && isSelected {
          Image(systemName: "checkmark")
            .font(.system(size: 9.5, weight: .bold))
        }
        Text(title)
          .font(.system(size: 12, weight: .medium, design: .rounded))
      }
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
  #endif

  // MARK: - Data Loading

  private func resetAllFilters() {
    selectedGenreIDs.removeAll()
    sortOption = .popular
    selectedEra = .all
    selectedLanguage = .all
    selectedNetwork = .all
    selectedRating = .all
    playableOnly = false
  }

  private func loadGenresAndInitial() async {
    loadedKind = nil
    selectedGenreIDs.removeAll()
    if kind == .movie {
      selectedNetwork = .all
    }
    if let loadedGenres = try? await container.catalogProvider.fetchGenres(kind: kind) {
      genres = loadedGenres
    }
    loadedKind = kind
    await reload()
  }

  private func scheduleReload() {
    fetchTask?.cancel()
    fetchTask = Task {
      await reload()
    }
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

  private func ensurePlayableItemsLoaded(targetMinimum: Int = 12) async {
    var extraPagesFetched = 0
    while playableOnly && displayedItems.count < targetMinimum && currentPage < totalPages && extraPagesFetched < 5 {
      guard !Task.isCancelled else { return }
      await fetchPage(currentPage + 1, append: true)
      extraPagesFetched += 1
    }
  }

  private func buildFilter(page: Int) -> DiscoverFilter {
    let todayString = Self.isoDateFormatter.string(from: .now)
    var year = selectedEra.yearParameter
    var gte = selectedEra.dateRange.gte
    var lte = selectedEra.dateRange.lte

    if sortOption == .upcoming {
      year = nil
      gte = todayString
      lte = nil
    } else if sortOption == .newest && selectedEra == .all {
      lte = todayString
    }

    let minVote: Double?
    if let explicit = selectedRating.minVoteAverage {
      minVote = explicit
    } else if sortOption == .topRated {
      minVote = 6.5
    } else {
      minVote = nil
    }

    return DiscoverFilter(
      kind: kind,
      sortBy: sortOption.apiSortBy(for: kind),
      genreIDs: Array(selectedGenreIDs).sorted(),
      year: year,
      releaseDateGte: gte,
      releaseDateLte: lte,
      originalLanguage: selectedLanguage.isoCode,
      networkIDs: kind == .tv ? selectedNetwork.networkIDs : [],
      minVoteAverage: minVote,
      page: page
    )
  }

  private func fetchPage(_ page: Int, append: Bool) async {
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    let filter = buildFilter(page: page)
    do {
      let result = try await container.catalogProvider.discover(filter)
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
}
