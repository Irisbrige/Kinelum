import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
  case home
  case movies
  case tvShows
  case lists
  case search
  case sources

  var id: String { rawValue }

  var title: String {
    switch self {
    case .home: "Home"
    case .movies: "Movies"
    case .tvShows: "TV Shows"
    case .lists: "Watchlist"
    case .search: "Search"
    case .sources: "Sources"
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
    }
  }
}

enum CatalogRoute: Hashable {
  case media(CanonicalMediaID)
  case person(Int)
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
  @State private var selection: SidebarSection = .home
  @State private var path = NavigationPath()

  var body: some View {
    NavigationSplitView {
      ZStack {
        Color(red: 0.045, green: 0.050, blue: 0.078)
          .ignoresSafeArea()

        VStack(alignment: .leading, spacing: 18) {
          // 顶部品牌标识
          HStack(spacing: 10) {
            ZStack {
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                  LinearGradient(
                    colors: [TheaterTheme.accentBlue, TheaterTheme.dolbyPurple],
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
                .foregroundStyle(.white)
              Text("Cinema Hub")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
            }
            Spacer()
          }
          .padding(.horizontal, 14)
          .padding(.top, 12)

          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
              sidebarGroup(title: "DISCOVER", items: [.home, .search])
              sidebarGroup(title: "CATALOG", items: [.movies, .tvShows, .lists])
              sidebarGroup(title: "MEDIA SOURCES", items: [.sources])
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
    .tint(TheaterTheme.accentBlue)
    .onChange(of: selection) {
      path = NavigationPath()
    }
  }

  private func sidebarGroup(title: String, items: [SidebarSection]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
        .tracking(0.8)
        .foregroundStyle(.white.opacity(0.38))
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
              .foregroundStyle(isSelected ? .white : .white.opacity(0.62))
            Text(item.title)
              .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium, design: .rounded))
              .foregroundStyle(isSelected ? .white : .white.opacity(0.75))
            Spacer()
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .fill(
                isSelected
                  ? LinearGradient(
                      colors: [TheaterTheme.accentBlue.opacity(0.85), TheaterTheme.accentBlue.opacity(0.55)],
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
      GlobalSearchView(onSelectMedia: { path.append(CatalogRoute.media($0)) })
    case .lists:
      WatchlistView(onSelectMedia: { path.append(CatalogRoute.media($0)) })
    case .sources:
      SourcesManagementView()
    }
  }

  @ViewBuilder
  private func routeDestination(_ route: CatalogRoute) -> some View {
    switch route {
    case let .media(mediaID):
      MediaDetailView(
        mediaID: mediaID,
        onSelectMedia: { path.append(CatalogRoute.media($0)) },
        onSelectPerson: { path.append(CatalogRoute.person($0)) }
      )
    case let .person(personID):
      PersonDetailView(
        personID: personID,
        onSelectMedia: { path.append(CatalogRoute.media($0)) }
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
  @State private var activeTab: IOSTab = .home
  @State private var homePath = NavigationPath()
  @State private var catalogPath = NavigationPath()
  @State private var watchlistPath = NavigationPath()
  @State private var searchPath = NavigationPath()
  @State private var catalogKind: MediaKind = .movie
  @State private var showingSettings = false

  var body: some View {
    TabView(selection: $activeTab) {
      Tab("Home", systemImage: "sparkles.tv", value: IOSTab.home) {
        NavigationStack(path: $homePath) {
          HomeView(onSelectMedia: { homePath.append(CatalogRoute.media($0)) })
            .toolbar { settingsToolbarButton }
            .navigationDestination(for: CatalogRoute.self) { route in
              routeDestination(route, path: $homePath)
            }
        }
      }

      Tab("Catalog", systemImage: "film.stack", value: IOSTab.catalog) {
        NavigationStack(path: $catalogPath) {
          DiscoverGridView(
            kind: catalogKind,
            kindBinding: $catalogKind,
            onSelectMedia: { catalogPath.append(CatalogRoute.media($0)) }
          )
          .navigationDestination(for: CatalogRoute.self) { route in
            routeDestination(route, path: $catalogPath)
          }
        }
      }

      Tab("Watchlist", systemImage: "bookmark.fill", value: IOSTab.watchlist) {
        NavigationStack(path: $watchlistPath) {
          WatchlistView(onSelectMedia: { watchlistPath.append(CatalogRoute.media($0)) })
            .navigationDestination(for: CatalogRoute.self) { route in
              routeDestination(route, path: $watchlistPath)
            }
        }
      }

      Tab("Search", systemImage: "magnifyingglass", value: IOSTab.search) {
        NavigationStack(path: $searchPath) {
          GlobalSearchView(onSelectMedia: { searchPath.append(CatalogRoute.media($0)) })
            .navigationDestination(for: CatalogRoute.self) { route in
              routeDestination(route, path: $searchPath)
            }
        }
      }

      Tab("Sources", systemImage: "server.rack", value: IOSTab.sources) {
        NavigationStack {
          SourcesManagementView()
            .toolbar { settingsToolbarButton }
        }
      }
    }
    .tint(TheaterTheme.accentBlue)
    .toolbarBackground(.ultraThinMaterial, for: .tabBar)
    .sheet(isPresented: $showingSettings) {
      NavigationStack {
        SettingsWindowView()
          .toolbar {
            ToolbarItem(placement: .confirmationAction) {
              Button("Done") { showingSettings = false }
            }
          }
      }
      .preferredColorScheme(.dark)
    }
  }

  private var settingsToolbarButton: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Button {
        showingSettings = true
      } label: {
        Image(systemName: "gearshape.fill")
          .foregroundStyle(.white.opacity(0.85))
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
        onSelectPerson: { path.wrappedValue.append(CatalogRoute.person($0)) }
      )
    case let .person(personID):
      PersonDetailView(
        personID: personID,
        onSelectMedia: { path.wrappedValue.append(CatalogRoute.media($0)) }
      )
    }
  }
}
#endif
