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
  let navigationTitleText: String
  let onSelectMedia: (CanonicalMediaID) -> Void
  let onOpenContainer: (SourceBrowseItem) -> Void

  @State private var items: [SourceBrowseItem] = []
  @State private var isLoading = false
  @State private var isUnauthorized = false
  @State private var errorMessage: String?
  @State private var reauthMode: EmbySourceEditorSheet.Mode?
  #if os(iOS)
  @State private var activePlayback: PlaybackLaunchRequest?
  #endif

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
            subtitle: items.isEmpty
              ? nil
              : (parentID == nil
                  ? L10n.format("%lld libraries", items.count)
                  : L10n.format("%lld items", items.count))
          )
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
            ContentUnavailableView(
              L10n.t("Empty Folder"),
              systemImage: "folder",
              description: Text(L10n.t("No items found in this location."))
            )
            .frame(maxWidth: .infinity, minHeight: 300)
          } else {
            #if !os(macOS)
            CinemaSectionHeader(
              title: parentID == nil ? source.displayName : navigationTitleText,
              subtitle: parentID == nil
                ? L10n.format("%lld libraries", items.count)
                : L10n.format("%lld items", items.count)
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
              }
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
    .task(id: "\(source.id.uuidString)-\(parentID ?? "root")") {
      await loadItems()
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      Task { await loadItems() }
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

  private func loadItems() async {
    isLoading = true
    isUnauthorized = false
    errorMessage = nil
    defer { isLoading = false }

    guard let provider = container.sourceRegistry.provider(for: source.kind),
          let secret = try? await container.store.loadSecret(for: source.id)
    else {
      isUnauthorized = true
      return
    }
    do {
      items = try await provider.browseItems(parentID: parentID, config: source, secret: secret)
      try? container.store.updateSourceLastConnected(id: source.id, date: .now)
    } catch let authError as any MediaSourceAuthClassifiable where authError.isAuthenticationExpired {
      isUnauthorized = true
    } catch {
      errorMessage = error.localizedDescription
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
