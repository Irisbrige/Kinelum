import SwiftUI

struct GlobalSearchView: View {
  private enum SearchMode: String, CaseIterable, Identifiable {
    case catalog
    case sources

    var id: String { rawValue }

    var title: String {
      switch self {
      case .catalog: L10n.t("Global Catalog")
      case .sources: L10n.t("In Sources")
      }
    }
  }

  private enum SearchScope: String, CaseIterable, Identifiable {
    case all
    case media
    case people

    var id: String { rawValue }

    var title: String {
      switch self {
      case .all: L10n.t("All")
      case .media: L10n.t("Movies & TV Shows")
      case .people: L10n.t("People")
      }
    }
  }

  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  #if os(macOS)
  @Environment(\.openWindow) private var openWindow
  #endif
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode
  let onSelectMedia: (CanonicalMediaID) -> Void
  let onSelectPerson: (Int) -> Void
  var onBrowseSourceItem: ((MediaSourceConfig, String?, String) -> Void)? = nil

  @State private var query = ""
  @State private var searchMode: SearchMode = .catalog
  @State private var scope: SearchScope = .all
  @State private var mediaResults: [MediaSummary] = []
  @State private var peopleResults: [PersonSummary] = []
  @State private var currentPage = 1
  @State private var totalPages = 1
  @State private var isLoadingMore = false
  @State private var recentSearches: [String] = []
  @State private var directSnapshot: DirectSourceSearchSnapshot?
  @State private var sourceConfigsByID: [UUID: MediaSourceConfig] = [:]
  @State private var reauthMode: EmbySourceEditorSheet.Mode?
  @State private var isSearching = false
  @State private var errorMessage: String?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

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

  private var personGridColumns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 12)]
    #else
    [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 14)]
    #endif
  }

  private var hasAnyCatalogResult: Bool {
    !mediaResults.isEmpty || !peopleResults.isEmpty
  }

  private var showPeopleSection: Bool {
    !peopleResults.isEmpty && (scope == .all || scope == .people)
  }

  private var showMediaSection: Bool {
    !mediaResults.isEmpty && (scope == .all || scope == .media)
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          modePickerBar

          if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            emptyPromptView
          } else if searchMode == .catalog {
            catalogResultsContent
          } else {
            directSourceResultsContent
          }
        }
        .padding(20)
      }
    }
    .navigationTitle(L10n.t("Search"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .searchable(text: $query, prompt: L10n.t("Search movies, TV shows, people..."))
    .onSubmit(of: .search) {
      recordSearchQuery(query)
    }
    .onAppear {
      recentSearches = SearchHistoryStore.shared.load()
    }
    .task(id: "\(query)-\(searchMode.rawValue)-\(appLanguageRaw)") {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        mediaResults = []
        peopleResults = []
        currentPage = 1
        totalPages = 1
        isLoadingMore = false
        directSnapshot = nil
        errorMessage = nil
        scope = .all
        return
      }
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      if searchMode == .catalog {
        await performCatalogSearch(trimmed)
      } else {
        await performDirectSourceSearch(trimmed)
      }
    }
    .sheet(item: $reauthMode) { mode in
      EmbySourceEditorSheet(mode: mode) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, searchMode == .sources {
          Task { await performDirectSourceSearch(trimmed) }
        }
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

  private var modePickerBar: some View {
    HStack(spacing: 4) {
      ForEach(SearchMode.allCases) { mode in
        let active = searchMode == mode
        Button {
          withAnimation(.easeInOut(duration: 0.16)) {
            searchMode = mode
          }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: mode == .catalog ? "globe" : "server.rack")
              .font(.system(size: 11.5, weight: .semibold))
            Text(mode.title)
              .font(.system(size: 12.5, weight: .semibold, design: .rounded))
          }
          .foregroundStyle(active ? .white : TheaterTheme.textSecondary)
          .padding(.horizontal, 14)
          .padding(.vertical, 7)
          .background(active ? theaterAccent : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(3)
    .background(TheaterTheme.surfaceCard, in: Capsule())
    .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
  }

  private var emptyPromptView: some View {
    VStack(alignment: .leading, spacing: 24) {
      if !recentSearches.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            CinemaSectionHeader(title: L10n.t("Recent Searches"))
            Spacer()
            Button(L10n.t("Clear History")) {
              withAnimation(.easeInOut(duration: 0.16)) {
                recentSearches = SearchHistoryStore.shared.clear()
              }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(TheaterTheme.textSecondary)
            .buttonStyle(.plain)
          }

          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(recentSearches, id: \.self) { term in
                HStack(spacing: 6) {
                  Button {
                    query = term
                  } label: {
                    HStack(spacing: 5) {
                      Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TheaterTheme.textTertiary)
                      Text(term)
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .foregroundStyle(TheaterTheme.textPrimary)
                        .lineLimit(1)
                    }
                  }
                  .buttonStyle(.plain)

                  Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                      recentSearches = SearchHistoryStore.shared.remove(term)
                    }
                  } label: {
                    Image(systemName: "xmark")
                      .font(.system(size: 9.5, weight: .bold))
                      .foregroundStyle(TheaterTheme.textTertiary)
                  }
                  .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(TheaterTheme.surfaceCard, in: Capsule())
                .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
              }
            }
          }
        }
      }

      VStack(spacing: 14) {
        Image(systemName: searchMode == .catalog ? "magnifyingglass.circle.fill" : "server.rack")
          .font(.system(size: 52))
          .foregroundStyle(theaterAccent.opacity(0.85))
        Text(
          searchMode == .catalog
            ? L10n.t("Explore the Global Catalog")
            : L10n.t("Search Connected Sources Directly")
        )
        .font(.title3.weight(.bold))
        .foregroundStyle(TheaterTheme.textPrimary)
        Text(
          searchMode == .catalog
            ? L10n.t("Search movies, TV shows, and people across TMDB, then stream from any of your Emby servers.")
            : L10n.t("Find unscraped videos, concerts, documentaries, or niche titles directly inside your enabled Emby servers.")
        )
        .font(.callout)
        .foregroundStyle(TheaterTheme.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
      }
      .frame(maxWidth: .infinity, minHeight: recentSearches.isEmpty ? 340 : 250)
    }
  }

  @ViewBuilder
  private var catalogResultsContent: some View {
    if isSearching && !hasAnyCatalogResult {
      ProgressView(L10n.t("Searching..."))
        .foregroundStyle(TheaterTheme.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 260)
    } else if let errorMessage {
      VStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle")
          .font(.largeTitle)
          .foregroundStyle(TheaterTheme.hdrAmber)
        Text(errorMessage)
          .font(.callout)
          .foregroundStyle(TheaterTheme.textSecondary)
          .textSelection(.enabled)
      }
      .frame(maxWidth: .infinity, minHeight: 260)
    } else if !hasAnyCatalogResult {
      ContentUnavailableView.search(text: query)
    } else {
      if !peopleResults.isEmpty && !mediaResults.isEmpty {
        scopeFilterBar
      }

      if showPeopleSection {
        VStack(alignment: .leading, spacing: 14) {
          CinemaSectionHeader(
            title: L10n.t("People"),
            subtitle: L10n.format("%lld people", peopleResults.count)
          )

          if scope == .people {
            LazyVGrid(columns: personGridColumns, spacing: 14) {
              ForEach(peopleResults) { person in
                personCard(person)
                  .onAppear {
                    if person.id == peopleResults.last?.id, currentPage < totalPages, !isLoadingMore {
                      Task { await loadNextCatalogPage() }
                    }
                  }
              }
            }
          } else {
            ScrollView(.horizontal, showsIndicators: false) {
              LazyHStack(spacing: 14) {
                ForEach(peopleResults) { person in
                  personCard(person)
                    .frame(width: 240)
                }
              }
              .padding(.vertical, 2)
            }
          }
        }
      }

      if showMediaSection {
        VStack(alignment: .leading, spacing: 14) {
          CinemaSectionHeader(
            title: peopleResults.isEmpty ? L10n.t("Results") : L10n.t("Movies & TV Shows"),
            subtitle: L10n.format("%lld matches", mediaResults.count)
          )
          LazyVGrid(columns: columns, spacing: 22) {
            ForEach(mediaResults) { item in
              Button {
                recordSearchQuery(query)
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
                if item.id == mediaResults.last?.id, currentPage < totalPages, !isLoadingMore {
                  Task { await loadNextCatalogPage() }
                }
              }
            }
          }
        }
      }

      if isLoadingMore {
        ProgressView()
          .frame(maxWidth: .infinity)
          .padding(.vertical, 16)
      }
    }
  }

  @ViewBuilder
  private var directSourceResultsContent: some View {
    if let snap = directSnapshot {
      if !snap.sourceStates.isEmpty {
        directSourceStatusStrip(snap.sourceStates)
      }

      if snap.items.isEmpty && !snap.isFinished {
        ProgressView(L10n.t("Searching..."))
          .foregroundStyle(TheaterTheme.textSecondary)
          .frame(maxWidth: .infinity, minHeight: 240)
      } else if snap.items.isEmpty {
        if snap.sourceStates.isEmpty {
          ContentUnavailableView(
            L10n.t("No Enabled Sources"),
            systemImage: "server.rack",
            description: Text(L10n.t("Add and enable at least one Emby server in Sources to search directly."))
          )
        } else {
          ContentUnavailableView.search(text: query)
        }
      } else {
        CinemaSectionHeader(
          title: L10n.t("Source Results"),
          subtitle: L10n.format("%lld matches", snap.items.count)
        )

        VStack(spacing: 10) {
          ForEach(snap.items) { item in
            directSearchItemRow(item)
          }
        }
      }
    } else if isSearching {
      ProgressView(L10n.t("Searching..."))
        .foregroundStyle(TheaterTheme.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 240)
    }
  }

  private func directSourceStatusStrip(_ states: [UUID: SourceQueryState]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Array(states.keys).sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
          let name = sourceConfigsByID[id]?.displayName ?? L10n.t("Sources")
          let state = states[id] ?? .loading
          if state == .unauthorized, let config = sourceConfigsByID[id] {
            Button {
              reauthMode = .edit(config, focusReauth: true)
            } label: {
              HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.red)
                Text(L10n.format("%@ · auth expired", name))
                  .font(.system(size: 11, weight: .semibold, design: .rounded))
                  .foregroundStyle(.red)
                Text(L10n.t("Re-Login"))
                  .font(.system(size: 10, weight: .bold, design: .rounded))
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
          } else {
            HStack(spacing: 6) {
              Circle()
                .fill(directStateColor(state))
                .frame(width: 7, height: 7)
              Text(directStateText(name: name, state: state))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary.opacity(0.84))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(TheaterTheme.surfaceCard, in: Capsule())
            .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.7))
          }
        }
      }
    }
  }

  private func directSearchItemRow(_ item: SourceBrowseItem) -> some View {
    HStack(spacing: 14) {
      Button {
        handleDirectItemTap(item)
      } label: {
        HStack(spacing: 14) {
          SourceItemImageView(
            url: item.imageURL,
            headers: item.imageHeaders,
            placeholderSymbol: item.kind == .series ? "tv" : "film"
          )
          .frame(width: 58, height: 82)
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.7))

          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
              CinemaSpecBadge(text: item.sourceName, tint: theaterAccent)
              if item.canonicalID != nil {
                CinemaSpecBadge(text: "TMDB", tint: TheaterTheme.successGreen)
              }
              if let stream = item.streams.first, let res = stream.resolutionBadge {
                CinemaSpecBadge(text: res, tint: res == "4K" ? TheaterTheme.cinemaGold : TheaterTheme.textSecondary)
              }
            }

            Text(item.title)
              .font(.system(size: 14.5, weight: .bold, design: .rounded))
              .foregroundStyle(TheaterTheme.textPrimary)
              .lineLimit(2)

            if let subtitle = item.subtitle {
              Text(subtitle)
                .font(.caption)
                .foregroundStyle(TheaterTheme.textSecondary)
                .lineLimit(1)
            }
          }

          Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if item.isPlayable {
        Button {
          launchDirectPlayback(for: item)
        } label: {
          Label(L10n.t("Play"), systemImage: "play.fill")
        }
        .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
      }
    }
    .padding(12)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
  }

  private var scopeFilterBar: some View {
    HStack(spacing: 8) {
      ForEach(SearchScope.allCases) { option in
        let isSelected = scope == option
        Button {
          withAnimation(.easeInOut(duration: 0.16)) {
            scope = option
          }
        } label: {
          Text(option.title)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(isSelected ? .white : TheaterTheme.textSecondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(
              Capsule()
                .fill(isSelected ? theaterAccent : TheaterTheme.surfaceCard)
                .overlay(
                  Capsule()
                    .strokeBorder(isSelected ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                )
            )
        }
        .buttonStyle(.plain)
      }
      Spacer()
    }
  }

  private func personCard(_ person: PersonSummary) -> some View {
    Button {
      recordSearchQuery(query)
      onSelectPerson(person.id)
    } label: {
      HStack(spacing: 12) {
        RelayImageView(path: person.profilePath, size: .w185, placeholderSymbol: "person.fill")
          .frame(width: 58, height: 58)
          .clipShape(Circle())
          .overlay(Circle().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 1))

        VStack(alignment: .leading, spacing: 3) {
          Text(person.name)
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(TheaterTheme.textPrimary)
            .lineLimit(1)

          if let dept = person.knownForDepartment {
            Text(dept)
              .font(.system(size: 11, weight: .semibold, design: .rounded))
              .foregroundStyle(theaterAccent)
              .lineLimit(1)
          }

          if !person.knownForTitles.isEmpty {
            Text(person.knownForTitles.joined(separator: " · "))
              .font(.caption2)
              .foregroundStyle(TheaterTheme.textTertiary)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 0)

        Image(systemName: "chevron.right")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(TheaterTheme.textTertiary)
      }
      .padding(11)
      .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.85))
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private func handleDirectItemTap(_ item: SourceBrowseItem) {
    recordSearchQuery(query)
    if let canonicalID = item.canonicalID {
      onSelectMedia(canonicalID)
      return
    }
    if item.isContainer, let config = sourceConfigsByID[item.sourceID], let onBrowseSourceItem {
      onBrowseSourceItem(config, item.remoteItemID, item.title)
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

  private func directStateColor(_ state: SourceQueryState) -> Color {
    switch state {
    case .loading: TheaterTheme.hdrAmber
    case .found: TheaterTheme.successGreen
    case .notFound: TheaterTheme.textTertiary
    case .unauthorized, .failed: .red
    }
  }

  private func directStateText(name: String, state: SourceQueryState) -> String {
    switch state {
    case .loading: L10n.format("%@ · searching", name)
    case let .found(count): L10n.format("%@ · %lld found", name, count)
    case .notFound: L10n.format("%@ · not found", name)
    case .unauthorized: L10n.format("%@ · auth expired", name)
    case .failed: L10n.format("%@ · offline", name)
    }
  }

  private func recordSearchQuery(_ raw: String) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    recentSearches = SearchHistoryStore.shared.record(trimmed)
  }

  private func performCatalogSearch(_ text: String) async {
    isSearching = true
    errorMessage = nil
    currentPage = 1
    totalPages = 1
    isLoadingMore = false
    defer { isSearching = false }
    do {
      let paged = try await container.catalogProvider.search(query: text, page: 1)
      guard !Task.isCancelled else { return }
      currentPage = paged.page
      totalPages = paged.totalPages
      mediaResults = paged.media
      peopleResults = paged.people
      if peopleResults.isEmpty && scope == .people {
        scope = .all
      } else if mediaResults.isEmpty && scope == .media {
        scope = .all
      }
    } catch {
      guard !Task.isCancelled else { return }
      errorMessage = error.localizedDescription
    }
  }

  private func loadNextCatalogPage() async {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, searchMode == .catalog, !isLoadingMore, currentPage < totalPages else {
      return
    }
    isLoadingMore = true
    defer { isLoadingMore = false }
    do {
      let nextPage = currentPage + 1
      let paged = try await container.catalogProvider.search(query: trimmed, page: nextPage)
      guard !Task.isCancelled else { return }
      currentPage = paged.page
      totalPages = paged.totalPages
      var existingMedia = Set(mediaResults.map(\.id))
      let freshMedia = paged.media.filter { existingMedia.insert($0.id).inserted }
      mediaResults.append(contentsOf: freshMedia)

      var existingPeople = Set(peopleResults.map(\.id))
      let freshPeople = paged.people.filter { existingPeople.insert($0.id).inserted }
      peopleResults.append(contentsOf: freshPeople)
    } catch {
      // 分页加载失败静默保留当前已展示结果，避免覆盖首屏内容
    }
  }

  private func performDirectSourceSearch(_ text: String) async {
    isSearching = true
    defer { isSearching = false }
    let pairs = await container.loadEnabledSourceCredentials()
    sourceConfigsByID = Dictionary(uniqueKeysWithValues: pairs.map { ($0.config.id, $0.config) })
    let seq = await container.sourceAggregator.searchDirectAcrossSources(query: text, sources: pairs)
    for await snap in seq {
      guard !Task.isCancelled else { break }
      directSnapshot = snap
    }
  }
}
