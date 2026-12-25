import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
  case home
  case movies
  case tvShows
  case lists
  case search
  case sources
  case settings

  var id: String { rawValue }

  var title: String {
    switch self {
    case .home: L10n.t("Home")
    case .movies: L10n.t("Movies")
    case .tvShows: L10n.t("TV Shows")
    case .lists: L10n.t("Watchlist")
    case .search: L10n.t("Search")
    case .sources: L10n.t("Sources")
    case .settings: L10n.t("Settings")
    }
  }

  var systemImage: String {
    switch self {
    case .home: "sparkles.tv"
    case .movies: "film"
    case .tvShows: "tv"
    case .lists: "bookmark.fill"
    case .search: "magnifyingglass"
    case .sources: "server.rack"
    case .settings: "gearshape.fill"
    }
  }
}

enum CatalogRoute: Hashable {
  case media(CanonicalMediaID)
  case person(Int)
  case collection(Int)
  case sourceBrowse(source: MediaSourceConfig, parentID: String?, title: String)
}

struct ContentView: View {
  var body: some View {
    #if os(iOS)
    IOSRootTabView()
    #else
    MacRootSplitView()
    #endif
  }
}

#if os(macOS)
private struct MacRootSplitView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @State private var selection: SidebarSection = .home
  @State private var path = NavigationPath()

  var body: some View {
    let _ = appLanguageRaw

    NavigationSplitView {
      ZStack {
        TheaterTheme.sidebarBackground
          .ignoresSafeArea()

        VStack(alignment: .leading, spacing: 18) {
          // 顶部品牌标识
          HStack(spacing: 10) {
            ZStack {
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                  LinearGradient(
                    colors: [theaterAccent, TheaterTheme.dolbyPurple],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                  )
                )
                .frame(width: 30, height: 30)
              Image(systemName: "play.tv.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 1) {
              Text("OlyTheater")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
              Text(L10n.t("Cinema Hub"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(TheaterTheme.textTertiary)
            }
            Spacer()
          }
          .padding(.horizontal, 14)
          .padding(.top, 12)

          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
              sidebarGroup(title: L10n.t("DISCOVER"), items: [.home, .search])
              sidebarGroup(title: L10n.t("Catalog").uppercased(), items: [.movies, .tvShows, .lists])
              sidebarGroup(title: L10n.t("MEDIA SOURCES"), items: [.sources])
              sidebarGroup(title: L10n.t("PREFERENCES"), items: [.settings])
            }
            .padding(.horizontal, 10)
          }

          Spacer()
        }
      }
      .navigationSplitViewColumnWidth(min: 205, ideal: 226, max: 260)
    } detail: {
      NavigationStack(path: $path) {
        rootView(for: selection)
          .navigationDestination(for: CatalogRoute.self) { route in
            routeDestination(route)
          }
      }
      .background(TheaterCanvasBackground())
    }
    .tint(theaterAccent)
    .onChange(of: selection) {
      path = NavigationPath()
    }
    .focusedSceneValue(
      \.theaterBrowseActions,
      TheaterBrowseActions(
        selectSection: { section in
          selection = section
        },
        focusSearch: {
          selection = .search
        },
        openAddSource: {
          selection = .sources
          Task { @MainActor in
            container.triggerAddSource()
          }
        },
        refreshCurrentView: {
          container.triggerCatalogRefresh()
        }
      )
    )
  }

  private func sidebarGroup(title: String, items: [SidebarSection]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
        .tracking(0.8)
        .foregroundStyle(TheaterTheme.textTertiary)
        .padding(.horizontal, 10)
        .padding(.bottom, 2)

      ForEach(items) { item in
        let isSelected = selection == item
        Button {
          selection = item
        } label: {
          HStack(spacing: 10) {
            Image(systemName: item.systemImage)
              .font(.system(size: 14, weight: .semibold))
              .frame(width: 20)
              .foregroundStyle(isSelected ? .white : TheaterTheme.textSecondary)
            Text(item.title)
              .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium, design: .rounded))
              .foregroundStyle(isSelected ? .white : TheaterTheme.textPrimary.opacity(0.86))
            Spacer()
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .fill(
                isSelected
                  ? LinearGradient(
                      colors: [theaterAccent, theaterAccent.opacity(0.75)],
                      startPoint: .leading,
                      endPoint: .trailing
                    )
                  : LinearGradient(colors: [.clear, .clear], startPoint: .leading, endPoint: .trailing)
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(isSelected ? Color.white.opacity(0.24) : .clear, lineWidth: 0.8)
          )
          .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
      }
    }
  }

  @ViewBuilder
  private func rootView(for section: SidebarSection) -> some View {
    switch section {
    case .home:
      HomeView(onSelectMedia: { path.append(CatalogRoute.media($0)) })
    case .movies:
      DiscoverGridView(kind: .movie, onSelectMedia: { path.append(CatalogRoute.media($0)) })
    case .tvShows:
      DiscoverGridView(kind: .tv, onSelectMedia: { path.append(CatalogRoute.media($0)) })
    case .search:
      GlobalSearchView(
        onSelectMedia: { path.append(CatalogRoute.media($0)) },
        onSelectPerson: { path.append(CatalogRoute.person($0)) },
        onBrowseSourceItem: { source, parentID, title in
          path.append(CatalogRoute.sourceBrowse(source: source, parentID: parentID, title: title))
        }
      )
    case .lists:
      WatchlistView(onSelectMedia: { path.append(CatalogRoute.media($0)) })
    case .sources:
      SourcesManagementView(onBrowseSource: { source in
        path.append(CatalogRoute.sourceBrowse(source: source, parentID: nil, title: source.displayName))
      })
    case .settings:
      SettingsWindowView()
    }
  }

  @ViewBuilder
  private func routeDestination(_ route: CatalogRoute) -> some View {
    switch route {
    case let .media(mediaID):
      MediaDetailView(
        mediaID: mediaID,
        onSelectMedia: { path.append(CatalogRoute.media($0)) },
        onSelectPerson: { path.append(CatalogRoute.person($0)) },
        onSelectCollection: { path.append(CatalogRoute.collection($0)) }
      )
    case let .person(personID):
      PersonDetailView(
        personID: personID,
        onSelectMedia: { path.append(CatalogRoute.media($0)) }
      )
    case let .collection(collectionID):
      CollectionDetailView(
        collectionID: collectionID,
        onSelectMedia: { path.append(CatalogRoute.media($0)) }
      )
    case let .sourceBrowse(source, parentID, title):
      SourceBrowseView(
        source: source,
        parentID: parentID,
        navigationTitleText: title,
        onSelectMedia: { path.append(CatalogRoute.media($0)) },
        onOpenContainer: { item in
          path.append(CatalogRoute.sourceBrowse(source: source, parentID: item.remoteItemID, title: item.title))
        }
      )
    }
  }
}
#endif

#if os(iOS)
private enum IOSTab: Hashable {
  case home
  case catalog
  case watchlist
  case search
  case sources
}

private struct IOSRootTabView: View {
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode
  @State private var activeTab: IOSTab = .home
  @State private var homePath = NavigationPath()
  @State private var catalogPath = NavigationPath()
  @State private var watchlistPath = NavigationPath()
  @State private var searchPath = NavigationPath()
  @State private var sourcesPath = NavigationPath()
  @State private var catalogKind: MediaKind = .movie
  @State private var showingSettings = false

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  var body: some View {
    let _ = appLanguageRaw

    TabView(selection: $activeTab) {
      Tab(L10n.t("Home"), systemImage: "sparkles.tv", value: IOSTab.home) {
        NavigationStack(path: $homePath) {
          HomeView(onSelectMedia: { homePath.append(CatalogRoute.media($0)) })
            .toolbar { settingsToolbarButton }
            .navigationDestination(for: CatalogRoute.self) { route in
              routeDestination(route, path: $homePath)
            }
        }
      }

      Tab(L10n.t("Catalog"), systemImage: "film.stack", value: IOSTab.catalog) {
        NavigationStack(path: $catalogPath) {
          DiscoverGridView(
            kind: catalogKind,
            kindBinding: $catalogKind,
            onSelectMedia: { catalogPath.append(CatalogRoute.media($0)) }
          )
          .toolbar { settingsToolbarButton }
          .navigationDestination(for: CatalogRoute.self) { route in
            routeDestination(route, path: $catalogPath)
          }
        }
      }

      Tab(L10n.t("Watchlist"), systemImage: "bookmark.fill", value: IOSTab.watchlist) {
        NavigationStack(path: $watchlistPath) {
          WatchlistView(onSelectMedia: { watchlistPath.append(CatalogRoute.media($0)) })
            .toolbar { settingsToolbarButton }
            .navigationDestination(for: CatalogRoute.self) { route in
              routeDestination(route, path: $watchlistPath)
            }
        }
      }

      Tab(L10n.t("Search"), systemImage: "magnifyingglass", value: IOSTab.search) {
        NavigationStack(path: $searchPath) {
          GlobalSearchView(
            onSelectMedia: { searchPath.append(CatalogRoute.media($0)) },
            onSelectPerson: { searchPath.append(CatalogRoute.person($0)) },
            onBrowseSourceItem: { source, parentID, title in
              searchPath.append(CatalogRoute.sourceBrowse(source: source, parentID: parentID, title: title))
            }
          )
          .navigationDestination(for: CatalogRoute.self) { route in
            routeDestination(route, path: $searchPath)
          }
        }
      }

      Tab(L10n.t("Sources"), systemImage: "server.rack", value: IOSTab.sources) {
        NavigationStack(path: $sourcesPath) {
          SourcesManagementView(onBrowseSource: { source in
            sourcesPath.append(CatalogRoute.sourceBrowse(source: source, parentID: nil, title: source.displayName))
          })
          .toolbar { settingsToolbarButton }
          .navigationDestination(for: CatalogRoute.self) { route in
            routeDestination(route, path: $sourcesPath)
          }
        }
      }
    }
    .tint(theaterAccent)
    .toolbarBackground(.ultraThinMaterial, for: .tabBar)
    .sheet(isPresented: $showingSettings) {
      NavigationStack {
        SettingsWindowView()
          .toolbar {
            ToolbarItem(placement: .confirmationAction) {
              Button(L10n.t("Done")) { showingSettings = false }
            }
          }
      }
      .environment(\.theaterAccent, theaterAccent)
      .tint(theaterAccent)
      .preferredColorScheme(appearanceMode.preferredColorScheme)
    }
  }

  private var settingsToolbarButton: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Button {
        showingSettings = true
      } label: {
        Image(systemName: "gearshape.fill")
          .foregroundStyle(.primary)
      }
    }
  }

  @ViewBuilder
  private func routeDestination(_ route: CatalogRoute, path: Binding<NavigationPath>) -> some View {
    switch route {
    case let .media(mediaID):
      MediaDetailView(
        mediaID: mediaID,
        onSelectMedia: { path.wrappedValue.append(CatalogRoute.media($0)) },
        onSelectPerson: { path.wrappedValue.append(CatalogRoute.person($0)) },
        onSelectCollection: { path.wrappedValue.append(CatalogRoute.collection($0)) }
      )
    case let .person(personID):
      PersonDetailView(
        personID: personID,
        onSelectMedia: { path.wrappedValue.append(CatalogRoute.media($0)) }
      )
    case let .collection(collectionID):
      CollectionDetailView(
        collectionID: collectionID,
        onSelectMedia: { path.wrappedValue.append(CatalogRoute.media($0)) }
      )
    case let .sourceBrowse(source, parentID, title):
      SourceBrowseView(
        source: source,
        parentID: parentID,
        navigationTitleText: title,
        onSelectMedia: { path.wrappedValue.append(CatalogRoute.media($0)) },
        onOpenContainer: { item in
          path.wrappedValue.append(
            CatalogRoute.sourceBrowse(source: source, parentID: item.remoteItemID, title: item.title)
          )
        }
      )
    }
  }
}
#endif
