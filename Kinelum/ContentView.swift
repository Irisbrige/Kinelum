#if os(macOS)
import AppKit
#endif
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
    case .home: "house"
    case .movies: "film"
    case .tvShows: "tv"
    case .lists: "bookmark"
    case .search: "magnifyingglass"
    case .sources: "server.rack"
    case .settings: "gearshape"
    }
  }

  var activeSystemImage: String {
    switch self {
    case .home: "house.fill"
    case .movies: "film.fill"
    case .tvShows: "tv.fill"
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
  case categoryList(HomeCategory)
  case sourceBrowse(source: MediaSourceConfig, parentID: String?, title: String, parentKind: SourceBrowseItemKind? = nil)
  #if os(iOS)
  case sources
  #endif
}

struct ContentView: View {
  var body: some View {
    #if os(iOS)
    IOSRootTabView()
    #else
    MacGalleryRootView()
    #endif
  }
}

#if os(macOS)
private struct MacRouteEntry: Identifiable, Equatable {
  let id = UUID()
  let route: CatalogRoute
}

/// 「静谧画廊」macOS 主窗口：左侧 64pt 纤细悬浮图标轨 + 95% 全出血无框画布 + 独立偏好设置窗
private struct MacGalleryRootView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  @Environment(\.openSettings) private var openSettings
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @State private var selection: SidebarSection = .home
  @State private var routeStack: [MacRouteEntry] = []

  private let primaryRailSections: [SidebarSection] = [.home, .movies, .tvShows, .lists, .sources]

  private var pushAnimation: Animation {
    reduceMotion
      ? .easeOut(duration: 0.14)
      : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.28)
  }

  private var popAnimation: Animation {
    reduceMotion
      ? .easeOut(duration: 0.12)
      : .timingCurve(0.25, 0.9, 0.35, 1.0, duration: 0.22)
  }

  private var routeTransition: AnyTransition {
    if reduceMotion {
      return .opacity
    }
    return .opacity.combined(with: .offset(x: 28))
  }

  private var isHeroUnderTopEdge: Bool {
    routeStack.isEmpty && selection == .home
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack(alignment: .leading) {
      TheaterCanvasBackground()

      HStack(spacing: 0) {
        Color.clear
          .frame(width: 84)

        ZStack(alignment: .top) {
          stageStack

          floatingStageControls
        }
      }

      // 悬浮于最上层的 64pt 纤细画廊图标轨（顶部预留 macOS 三色窗口按钮区域，避免遮挡）
      floatingRail
        .padding(.leading, 8)
        .padding(.top, 28)
        .padding(.bottom, 8)
        .zIndex(50)
    }
    .ignoresSafeArea(edges: .top)
    .background(MacGalleryWindowConfigurator())
    .tint(theaterAccent)
    .onChange(of: selection) {
      routeStack.removeAll()
    }
    .focusedSceneValue(
      \.theaterBrowseActions,
      TheaterBrowseActions(
        selectSection: { section in
          if section == .settings {
            openSettings()
          } else {
            selectSection(section)
          }
        },
        focusSearch: {
          popToRoot(animated: false)
          selection = .search
        },
        openAddSource: {
          popToRoot(animated: false)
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

  // MARK: - Stage Navigation Stack (Quiet Gallery Transition)

  private var stageStack: some View {
    let isRootCovered = !routeStack.isEmpty

    return ZStack {
      rootView(for: selection)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
          coveredScrim
            .opacity(isRootCovered ? 1 : 0)
            .allowsHitTesting(false)
        }
        .offset(x: isRootCovered && !reduceMotion ? -18 : 0)
        .allowsHitTesting(!isRootCovered)
        .accessibilityHidden(isRootCovered)
        .zIndex(0)

      ForEach(Array(routeStack.enumerated()), id: \.element.id) { index, entry in
        let isTop = index == routeStack.count - 1
        let isCovered = !isTop

        routeDestination(entry.route)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(TheaterCanvasBackground())
          .overlay(alignment: .leading) {
            // 仅在推入/返回滑移期间露出的柔和边缘层次，静止时位于裁剪边界之外
            if !reduceMotion {
              LinearGradient(
                colors: [
                  .clear,
                  Color.black.opacity(colorScheme == .dark ? 0.24 : 0.065),
                ],
                startPoint: .leading,
                endPoint: .trailing
              )
              .frame(width: 20)
              .offset(x: -20)
              .allowsHitTesting(false)
            }
          }
          .overlay {
            coveredScrim
              .opacity(isCovered ? 1 : 0)
              .allowsHitTesting(false)
          }
          .offset(x: isCovered && !reduceMotion ? -18 : 0)
          .allowsHitTesting(isTop)
          .accessibilityHidden(isCovered)
          .transition(routeTransition)
          .zIndex(Double(index + 1))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
  }

  private var coveredScrim: some View {
    Color.black.opacity(colorScheme == .dark ? 0.16 : 0.04)
  }

  private func pushRoute(_ route: CatalogRoute) {
    guard routeStack.last?.route != route else { return }
    if routeStack.isEmpty && selection == .search {
      NSApp.keyWindow?.makeFirstResponder(nil)
    }
    withAnimation(pushAnimation) {
      routeStack.append(MacRouteEntry(route: route))
    }
  }

  private func popRoute() {
    guard !routeStack.isEmpty else { return }
    withAnimation(popAnimation) {
      _ = routeStack.removeLast()
    }
  }

  private func popToRoot(animated: Bool) {
    guard !routeStack.isEmpty else { return }
    if animated {
      withAnimation(popAnimation) {
        routeStack.removeAll()
      }
    } else {
      routeStack.removeAll()
    }
  }

  private func selectSection(_ section: SidebarSection) {
    if selection == section {
      popToRoot(animated: true)
    } else {
      routeStack.removeAll()
      selection = section
    }
  }

  // MARK: - 64pt Slim Floating Rail

  private var floatingRail: some View {
    VStack(spacing: 6) {
      ForEach(primaryRailSections) { section in
        MacGalleryRailButton(
          title: section.title,
          systemImage: selection == section ? section.activeSystemImage : section.systemImage,
          isSelected: selection == section
        ) {
          selectSection(section)
        }
      }

      Spacer(minLength: 12)

      GalleryHairline()
        .padding(.horizontal, 14)
        .padding(.bottom, 4)

      MacGalleryRailButton(
        title: L10n.t("Search"),
        systemImage: "magnifyingglass",
        isSelected: selection == .search
      ) {
        selectSection(.search)
      }

      MacGalleryRailButton(
        title: L10n.t("Settings"),
        systemImage: "gearshape",
        isSelected: false
      ) {
        openSettings()
      }
    }
    .padding(.vertical, 12)
    .frame(width: 64)
    .frame(maxHeight: .infinity)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .fill(
            colorScheme == .dark
              ? Color(red: 0.11, green: 0.12, blue: 0.14).opacity(0.68)
              : Color.white.opacity(0.76)
          )
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(
          colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.06),
          lineWidth: 0.6
        )
    )
    .shadow(
      color: colorScheme == .dark ? .black.opacity(0.32) : Color(red: 0.06, green: 0.09, blue: 0.15).opacity(0.08),
      radius: 20,
      y: 8
    )
  }

  // MARK: - Floating Top Corner Controls

  private var floatingStageControls: some View {
    let overBackdrop = isHeroUnderTopEdge || !routeStack.isEmpty
    return HStack(spacing: 10) {
      if !routeStack.isEmpty {
        Button {
          popRoute()
        } label: {
          Image(systemName: "chevron.left")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(overBackdrop ? Color.white.opacity(0.94) : TheaterTheme.textPrimary)
            .frame(width: 34, height: 34)
            .background {
              ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(
                  overBackdrop
                    ? Color.black.opacity(0.36)
                    : (colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.84))
                )
              }
            }
            .overlay(
              Circle().strokeBorder(
                overBackdrop ? Color.white.opacity(0.22) : TheaterTheme.borderSubtle,
                lineWidth: 0.6
              )
            )
            .shadow(color: .black.opacity(overBackdrop ? 0.25 : 0.08), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("[", modifiers: .command)
        .help(L10n.t("Back"))
        .transition(.opacity)
      }

      Spacer()

      if selection != .search {
        Button {
          popToRoot(animated: false)
          selection = .search
        } label: {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(overBackdrop ? Color.white.opacity(0.92) : TheaterTheme.textSecondary)
            .frame(width: 34, height: 34)
            .background {
              ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(
                  overBackdrop
                    ? Color.black.opacity(0.34)
                    : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.84))
                )
              }
            }
            .overlay(
              Circle().strokeBorder(
                overBackdrop ? Color.white.opacity(0.20) : TheaterTheme.borderSubtle,
                lineWidth: 0.6
              )
            )
            .shadow(color: .black.opacity(overBackdrop ? 0.22 : 0.07), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .help(L10n.t("Search"))
      }
    }
    .padding(.horizontal, 24)
    .padding(.top, 14)
    .animation(.easeOut(duration: 0.2), value: overBackdrop)
  }

  // MARK: - Routes

  @ViewBuilder
  private func rootView(for section: SidebarSection) -> some View {
    switch section {
    case .home:
      HomeView(
        onSelectMedia: { pushRoute(.media($0)) },
        onSelectCategory: { pushRoute(.categoryList($0)) }
      )
    case .movies:
      DiscoverGridView(kind: .movie, onSelectMedia: { pushRoute(.media($0)) })
    case .tvShows:
      DiscoverGridView(kind: .tv, onSelectMedia: { pushRoute(.media($0)) })
    case .search:
      GlobalSearchView(
        onSelectMedia: { pushRoute(.media($0)) },
        onSelectPerson: { pushRoute(.person($0)) },
        onBrowseSourceItem: { source, parentID, title in
          pushRoute(.sourceBrowse(source: source, parentID: parentID, title: title))
        }
      )
    case .lists:
      WatchlistView(onSelectMedia: { pushRoute(.media($0)) })
    case .sources:
      SourcesManagementView(onBrowseSource: { source in
        pushRoute(.sourceBrowse(source: source, parentID: nil, title: source.displayName))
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
        onSelectMedia: { pushRoute(.media($0)) },
        onSelectPerson: { pushRoute(.person($0)) },
        onSelectCollection: { pushRoute(.collection($0)) }
      )
    case let .person(personID):
      PersonDetailView(
        personID: personID,
        onSelectMedia: { pushRoute(.media($0)) }
      )
    case let .collection(collectionID):
      CollectionDetailView(
        collectionID: collectionID,
        onSelectMedia: { pushRoute(.media($0)) }
      )
    case let .categoryList(category):
      HomeCategoryListView(
        category: category,
        onSelectMedia: { pushRoute(.media($0)) }
      )
    case let .sourceBrowse(source, parentID, title, parentKind):
      SourceBrowseView(
        source: source,
        parentID: parentID,
        parentKind: parentKind,
        navigationTitleText: title,
        onSelectMedia: { pushRoute(.media($0)) },
        onOpenContainer: { item in
          pushRoute(
            .sourceBrowse(
              source: source,
              parentID: item.remoteItemID,
              title: item.title,
              parentKind: item.kind
            )
          )
        }
      )
    }
  }
}

private struct MacGalleryRailButton: View {
  @Environment(\.colorScheme) private var colorScheme
  let title: String
  let systemImage: String
  let isSelected: Bool
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: 16.5, weight: isSelected ? .medium : .regular))
        .foregroundStyle(
          isSelected
            ? TheaterTheme.textPrimary
            : (isHovered ? TheaterTheme.textPrimary.opacity(0.84) : TheaterTheme.textSecondary)
        )
        .frame(width: 42, height: 42)
        .background {
          if isSelected {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
              .fill(
                colorScheme == .dark
                  ? Color.white.opacity(0.11)
                  : Color.white
              )
              .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                  .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.06),
                    lineWidth: 0.6
                  )
              )
              .shadow(
                color: colorScheme == .dark ? .black.opacity(0.22) : Color.black.opacity(0.07),
                radius: 8,
                y: 3
              )
          } else if isHovered {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
              .fill(
                colorScheme == .dark
                  ? Color.white.opacity(0.065)
                  : Color.black.opacity(0.045)
              )
          }
        }
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.14)) {
        isHovered = hovering
      }
    }
    .overlay(alignment: .leading) {
      if isHovered {
        Text(title)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
          .fixedSize()
          .padding(.horizontal, 10)
          .padding(.vertical, 5.5)
          .background {
            ZStack {
              RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.ultraThinMaterial)
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.14, green: 0.15, blue: 0.17).opacity(0.88) : Color.white.opacity(0.94))
            }
          }
          .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.6)
          )
          .shadow(color: TheaterTheme.shadowColor, radius: 10, y: 4)
          .offset(x: 52)
          .allowsHitTesting(false)
          .transition(.opacity.combined(with: .offset(x: -4)))
      }
    }
    .accessibilityLabel(title)
  }
}

private struct MacGalleryWindowConfigurator: NSViewRepresentable {
  func makeNSView(context: Context) -> ConfigView {
    ConfigView()
  }

  func updateNSView(_ nsView: ConfigView, context: Context) {}

  final class ConfigView: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.titlebarSeparatorStyle = .none
      window.styleMask.insert(.fullSizeContentView)
      window.backgroundColor = .clear
      window.standardWindowButton(.closeButton)?.isHidden = false
      window.standardWindowButton(.miniaturizeButton)?.isHidden = false
      window.standardWindowButton(.zoomButton)?.isHidden = false
    }
  }
}
#endif

#if os(iOS)
private enum IOSTab: Hashable {
  case home
  case catalog
  case watchlist
  case settings
  case search
}

private struct IOSRootTabView: View {
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @State private var activeTab: IOSTab = .home
  @State private var homePath = NavigationPath()
  @State private var catalogPath = NavigationPath()
  @State private var watchlistPath = NavigationPath()
  @State private var settingsPath = NavigationPath()
  @State private var searchPath = NavigationPath()
  @State private var catalogKind: MediaKind = .movie

  var body: some View {
    let _ = appLanguageRaw

    TabView(selection: $activeTab) {
      Tab(L10n.t("Home"), systemImage: "sparkles.tv", value: IOSTab.home) {
        NavigationStack(path: $homePath) {
          HomeView(
            onSelectMedia: { homePath.append(CatalogRoute.media($0)) },
            onSelectCategory: { homePath.append(CatalogRoute.categoryList($0)) }
          )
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
          .navigationDestination(for: CatalogRoute.self) { route in
            routeDestination(route, path: $catalogPath)
          }
        }
      }

      Tab(L10n.t("Watchlist"), systemImage: "bookmark.fill", value: IOSTab.watchlist) {
        NavigationStack(path: $watchlistPath) {
          WatchlistView(onSelectMedia: { watchlistPath.append(CatalogRoute.media($0)) })
            .navigationDestination(for: CatalogRoute.self) { route in
              routeDestination(route, path: $watchlistPath)
            }
        }
      }

      Tab(L10n.t("Settings"), systemImage: "gearshape.fill", value: IOSTab.settings) {
        NavigationStack(path: $settingsPath) {
          SettingsWindowView()
            .navigationDestination(for: CatalogRoute.self) { route in
              routeDestination(route, path: $settingsPath)
            }
        }
      }

      Tab(L10n.t("Search"), systemImage: "magnifyingglass", value: IOSTab.search, role: .search) {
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
    }
    .tabViewSearchActivation(.searchTabSelection)
    .tint(theaterAccent)
  }

  @ViewBuilder
  private func routeDestination(_ route: CatalogRoute, path: Binding<NavigationPath>) -> some View {
    Group {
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
      case let .categoryList(category):
        HomeCategoryListView(
          category: category,
          onSelectMedia: { path.wrappedValue.append(CatalogRoute.media($0)) }
        )
      case let .sourceBrowse(source, parentID, title, parentKind):
        SourceBrowseView(
          source: source,
          parentID: parentID,
          parentKind: parentKind,
          navigationTitleText: title,
          onSelectMedia: { path.wrappedValue.append(CatalogRoute.media($0)) },
          onOpenContainer: { item in
            path.wrappedValue.append(
              CatalogRoute.sourceBrowse(
                source: source,
                parentID: item.remoteItemID,
                title: item.title,
                parentKind: item.kind
              )
            )
          }
        )
      case .sources:
        SourcesManagementView(onBrowseSource: { source in
          path.wrappedValue.append(CatalogRoute.sourceBrowse(source: source, parentID: nil, title: source.displayName))
        })
      }
    }
    .hidesBottomBarWhenPushed()
  }
}
#endif
