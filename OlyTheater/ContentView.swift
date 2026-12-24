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
    case .lists: "bookmark"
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
  @State private var selection: SidebarSection? = .home
  @State private var path = NavigationPath()

  var body: some View {
    NavigationSplitView {
      List(SidebarSection.allCases, selection: $selection) { section in
        Label(section.title, systemImage: section.systemImage)
          .tag(section)
      }
      .navigationSplitViewColumnWidth(min: 180, ideal: 210)
    } detail: {
      NavigationStack(path: $path) {
        rootView(for: selection ?? .home)
          .navigationDestination(for: CatalogRoute.self) { route in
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
    }
    .onChange(of: selection) {
      path = NavigationPath()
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
}
