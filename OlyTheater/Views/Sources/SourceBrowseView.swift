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
    28
    #endif
  }

  private var libraryColumns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 16)]
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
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
          } else if parentID == nil {
            CinemaSectionHeader(
              title: source.displayName,
              subtitle: L10n.format("%lld libraries", items.count)
            )

            LazyVGrid(columns: libraryColumns, spacing: 14) {
              ForEach(items) { item in
                libraryCard(item)
              }
            }
          } else {
            CinemaSectionHeader(
              title: navigationTitleText,
              subtitle: L10n.format("%lld items", items.count)
            )

            VStack(spacing: 10) {
              ForEach(items) { item in
                browseRow(item)
              }
            }
          }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 20)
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

  private func libraryCard(_ item: SourceBrowseItem) -> some View {
    Button {
      onOpenContainer(item)
    } label: {
      VStack(alignment: .leading, spacing: 10) {
        ZStack(alignment: .bottomLeading) {
          SourceItemImageView(
            url: item.imageURL,
            headers: item.imageHeaders,
            placeholderSymbol: "folder.fill"
          )
          .frame(height: 112)

          LinearGradient(
            colors: [.clear, .black.opacity(0.75)],
            startPoint: .top,
            endPoint: .bottom
          )

          HStack {
            Text(item.title)
              .font(.system(size: 15, weight: .bold, design: .rounded))
              .foregroundStyle(.white)
              .lineLimit(1)
            Spacer()
            Image(systemName: "chevron.right")
              .font(.caption.weight(.bold))
              .foregroundStyle(.white.opacity(0.8))
          }
          .padding(12)
        }
        .frame(height: 112)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.9)
        )
      }
    }
    .buttonStyle(.plain)
  }

  private func browseRow(_ item: SourceBrowseItem) -> some View {
    HStack(spacing: 14) {
      Button {
        handlePrimaryTap(item)
      } label: {
        HStack(spacing: 14) {
          SourceItemImageView(
            url: item.imageURL,
            headers: item.imageHeaders,
            placeholderSymbol: iconName(for: item.kind)
          )
          .frame(width: 62, height: item.kind == .episode || item.kind == .video ? 44 : 84)
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.7))

          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
              Text(item.title)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
                .lineLimit(2)

              if item.canonicalID != nil {
                CinemaSpecBadge(text: "TMDB", tint: theaterAccent)
              }
            }

            HStack(spacing: 8) {
              if let subtitle = item.subtitle {
                Text(subtitle)
                  .font(.caption)
                  .foregroundStyle(TheaterTheme.textSecondary)
              }
              if let stream = item.streams.first {
                if let res = stream.resolutionBadge {
                  CinemaSpecBadge(text: res, tint: res == "4K" ? TheaterTheme.cinemaGold : TheaterTheme.textSecondary)
                }
                if let hdr = stream.hdrFormat {
                  CinemaSpecBadge(text: hdr, tint: TheaterTheme.dolbyPurple)
                }
                if let codec = stream.videoCodec {
                  CinemaSpecBadge(text: codec, tint: TheaterTheme.textSecondary)
                }
              }
            }

            if let overview = item.overview {
              Text(overview)
                .font(.caption)
                .foregroundStyle(TheaterTheme.textTertiary)
                .lineLimit(2)
            }
          }

          Spacer(minLength: 8)

          if item.isContainer {
            Image(systemName: "chevron.right")
              .font(.caption.weight(.semibold))
              .foregroundStyle(TheaterTheme.textTertiary)
          }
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
    .contextMenu {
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
  }

  private var unauthorizedView: some View {
    VStack(spacing: 14) {
      Image(systemName: "lock.trianglebadge.exclamationmark.fill")
        .font(.system(size: 38))
        .foregroundStyle(.red)
      Text(L10n.t("Authentication expired (401)"))
        .font(.headline)
        .foregroundStyle(TheaterTheme.textPrimary)
      Text(L10n.t("Sign in again to continue browsing this source."))
        .font(.callout)
        .foregroundStyle(TheaterTheme.textSecondary)
      Button(L10n.t("Re-Login")) {
        reauthMode = .edit(source, focusReauth: true)
      }
      .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
    }
    .frame(maxWidth: .infinity, minHeight: 300)
    .padding(24)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private func errorView(_ message: String) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle")
        .font(.largeTitle)
        .foregroundStyle(TheaterTheme.hdrAmber)
      Text(message)
        .font(.callout)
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

  private func iconName(for kind: SourceBrowseItemKind) -> String {
    switch kind {
    case .library, .folder: "folder.fill"
    case .movie: "film"
    case .series, .season: "tv"
    case .episode, .video: "play.rectangle.fill"
    }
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
