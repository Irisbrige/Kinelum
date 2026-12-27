import SwiftUI

/// 单页分集切片（默认每页最多 20 集，避免超长单季一次性渲染导致页面卡死）
nonisolated struct EpisodePage: Identifiable, Hashable, Sendable {
  let index: Int
  let episodes: [EpisodeDetail]
  let rangeLabel: String

  var id: Int { index }
}

nonisolated enum EpisodePagination {
  static let defaultPageSize = 20

  static func pages(
    for episodes: [EpisodeDetail],
    pageSize: Int = defaultPageSize
  ) -> [EpisodePage] {
    guard !episodes.isEmpty else { return [] }
    let size = max(1, pageSize)
    var result: [EpisodePage] = []
    result.reserveCapacity((episodes.count + size - 1) / size)

    var start = 0
    var pageIndex = 0
    while start < episodes.count {
      let end = min(start + size, episodes.count)
      let slice = Array(episodes[start..<end])
      let label: String
      if let first = slice.first, let last = slice.last, first.episodeNumber != last.episodeNumber {
        label = "\(first.episodeNumber)–\(last.episodeNumber)"
      } else if let first = slice.first {
        label = "\(first.episodeNumber)"
      } else {
        label = "\(start + 1)–\(end)"
      }
      result.append(EpisodePage(index: pageIndex, episodes: slice, rangeLabel: label))
      start = end
      pageIndex += 1
    }
    return result
  }

  static func pageIndex(
    containing episodeID: EpisodeDetail.ID,
    in pages: [EpisodePage]
  ) -> Int? {
    pages.first(where: { page in
      page.episodes.contains(where: { $0.id == episodeID })
    })?.index
  }
}

/// 分集分页切换栏（与季切换栏保持一致的视觉语言；使用 LazyHStack 支持百页级超长剧集秒开）
struct EpisodePageTabBar: View {
  static var barHeight: CGFloat {
    #if os(macOS)
    28
    #else
    34
    #endif
  }

  let pages: [EpisodePage]
  let activePageIndex: Int
  let onSelectPage: (Int) -> Void

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .center, spacing: tabSpacing) {
          ForEach(pages) { page in
            let isSelected = page.index == activePageIndex
            #if os(macOS)
            GalleryTextTabButton(title: page.rangeLabel, isActive: isSelected) {
              onSelectPage(page.index)
            }
            .id(page.index)
            #else
            Button {
              onSelectPage(page.index)
            } label: {
              Text(page.rangeLabel)
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(isSelected ? TheaterTheme.canvasTop : TheaterTheme.textPrimary.opacity(0.84))
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(
                  Capsule()
                    .fill(isSelected ? TheaterTheme.textPrimary : TheaterTheme.surfaceCard)
                    .overlay(
                      Capsule().strokeBorder(isSelected ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                    )
                )
            }
            .buttonStyle(.plain)
            .id(page.index)
            #endif
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: Self.barHeight, alignment: .center)
      }
      .frame(height: Self.barHeight)
      .onAppear {
        if pages.indices.contains(activePageIndex) {
          proxy.scrollTo(activePageIndex, anchor: .center)
        }
      }
      .onChange(of: activePageIndex) { _, newIndex in
        withAnimation(.easeOut(duration: 0.22)) {
          proxy.scrollTo(newIndex, anchor: .center)
        }
      }
    }
    .frame(height: Self.barHeight)
  }

  private var tabSpacing: CGFloat {
    #if os(macOS)
    14
    #else
    8
    #endif
  }
}

/// 横向分集卡片（点击选中并在下方展开内联播放源；再次点击已选中卡片直接开始播放）
struct EpisodeCarouselCard: View {
  @Environment(\.theaterAccent) private var theaterAccent
  @Environment(\.colorScheme) private var colorScheme

  let episode: EpisodeDetail
  let fallbackBackdropPath: String?
  let progress: WatchProgress?
  let sourceSummary: EpisodeSourceSummary
  let isSelected: Bool
  let isBusyPlaying: Bool
  var showsOverview: Bool = true
  let onTap: () -> Void
  let onPlayNow: () -> Void
  let onToggleWatched: (Bool) -> Void

  @State private var isHovered = false

  static var cardWidth: CGFloat {
    #if os(macOS)
    212
    #else
    176
    #endif
  }

  static var thumbnailHeight: CGFloat {
    #if os(macOS)
    119
    #else
    99
    #endif
  }

  static func hasOverview(_ episode: EpisodeDetail) -> Bool {
    guard let overview = episode.overview else { return false }
    return !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  static func pageHasOverview(_ episodes: [EpisodeDetail]) -> Bool {
    episodes.contains(where: hasOverview)
  }

  static func textAreaHeight(showsOverview: Bool) -> CGFloat {
    if showsOverview {
      #if os(macOS)
      76
      #else
      70
      #endif
    } else {
      #if os(macOS)
      40
      #else
      38
      #endif
    }
  }

  static func cardHeight(showsOverview: Bool) -> CGFloat {
    thumbnailHeight + 8 + textAreaHeight(showsOverview: showsOverview)
  }

  static let carouselVerticalPadding: CGFloat = 10

  static func carouselHeight(showsOverview: Bool) -> CGFloat {
    cardHeight(showsOverview: showsOverview) + carouselVerticalPadding * 2
  }

  private var resolvedCardHeight: CGFloat {
    Self.cardHeight(showsOverview: showsOverview)
  }

  private var resolvedTextAreaHeight: CGFloat {
    Self.textAreaHeight(showsOverview: showsOverview)
  }

  var body: some View {
    Button(action: onTap) {
      VStack(alignment: .leading, spacing: 8) {
        thumbnailView
        metadataView
      }
      .frame(width: Self.cardWidth, height: resolvedCardHeight, alignment: .topLeading)
      .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      #if os(macOS)
      withAnimation(.easeOut(duration: 0.14)) {
        isHovered = hovering
      }
      #endif
    }
    .help(tooltipText)
    .contextMenu {
      Button(action: onPlayNow) {
        Label(L10n.t("Play"), systemImage: "play.fill")
      }

      Divider()

      if progress?.isWatched == true {
        Button {
          onToggleWatched(false)
        } label: {
          Label(L10n.t("Mark as Unwatched"), systemImage: "eye.slash")
        }
      } else {
        Button {
          onToggleWatched(true)
        } label: {
          Label(L10n.t("Mark as Watched"), systemImage: "checkmark.circle")
        }
      }
    }
    .accessibilityLabel(accessibilityTitle)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var thumbnailView: some View {
    ZStack {
      RelayImageView(
        path: episode.stillPath ?? fallbackBackdropPath,
        size: .w500,
        placeholderSymbol: "play.rectangle"
      )
      .frame(width: Self.cardWidth, height: Self.thumbnailHeight)
      .clipped()

      if isSelected || isHovered {
        Color.black.opacity(isSelected ? 0.28 : 0.16)
      }

      if isSelected {
        ZStack {
          Circle()
            .fill(Color.black.opacity(0.56))
            .frame(width: 38, height: 38)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))

          if isBusyPlaying {
            ProgressView()
              .controlSize(.small)
              .tint(.white)
          } else {
            Image(systemName: "play.fill")
              .font(.system(size: 13.5, weight: .semibold))
              .foregroundStyle(.white)
              .offset(x: 1.2)
          }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.92)))
      }

      if progress?.isWatched == true {
        VStack {
          HStack {
            Spacer()
            Image(systemName: "checkmark")
              .font(.system(size: 9.5, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 20, height: 20)
              .background(TheaterTheme.successGreen.opacity(0.92), in: Circle())
              .padding(7)
          }
          Spacer()
        }
      }

      if let progress, !progress.isWatched, progress.positionSeconds > 5 {
        VStack {
          Spacer()
          GeometryReader { geo in
            ZStack(alignment: .leading) {
              Rectangle().fill(Color.white.opacity(0.28))
              Rectangle()
                .fill(Color.white.opacity(0.96))
                .frame(width: max(geo.size.width * progress.progressFraction, 4))
            }
          }
          .frame(height: 3)
        }
      }
    }
    .frame(width: Self.cardWidth, height: Self.thumbnailHeight)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(
          isSelected
            ? theaterAccent
            : (isHovered ? TheaterTheme.borderStrong : TheaterTheme.borderSubtle),
          lineWidth: isSelected ? 2 : 0.6
        )
    )
    .shadow(
      color: isSelected
        ? theaterAccent.opacity(colorScheme == .dark ? 0.26 : 0.18)
        : (isHovered ? TheaterTheme.hoverShadowColor.opacity(0.42) : .clear),
      radius: isSelected ? 7 : 5,
      y: isSelected ? 2.5 : 2
    )
  }

  private var metadataView: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 6) {
        Text("E\(episode.episodeNumber)")
          .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium).monospacedDigit())
          .foregroundStyle(isSelected ? theaterAccent : TheaterTheme.textSecondary)

        if let runtime = episode.runtimeMinutes, runtime > 0 {
          Text("\(runtime)m")
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(TheaterTheme.textTertiary)
        }

        Spacer(minLength: 4)

        sourceBadge
      }

      Text(episode.name)
        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
        .foregroundStyle(TheaterTheme.textPrimary)
        .lineLimit(1)

      if showsOverview, let overview = episode.overview, !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        Text(overview)
          .font(.system(size: 11.5))
          .lineSpacing(2)
          .foregroundStyle(TheaterTheme.textSecondary)
          .lineLimit(2)
      }
    }
    .frame(width: Self.cardWidth, height: resolvedTextAreaHeight, alignment: .topLeading)
  }

  @ViewBuilder
  private var sourceBadge: some View {
    switch sourceSummary {
    case let .available(count, bestBadge):
      HStack(spacing: 3) {
        if let bestBadge {
          Text(bestBadge)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(isSelected ? theaterAccent : TheaterTheme.textSecondary)
        } else {
          Text(L10n.format("%lld src", count))
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(TheaterTheme.textTertiary)
        }
      }
    case .loading:
      ProgressView().controlSize(.mini)
    case .unavailable:
      Text(L10n.t("No source"))
        .font(.system(size: 10))
        .foregroundStyle(TheaterTheme.textTertiary)
    case .idle:
      EmptyView()
    }
  }

  private var tooltipText: String {
    let base = "S\(episode.seasonNumber) · E\(episode.episodeNumber) \(episode.name)"
    return isSelected ? "\(base) — \(L10n.t("Click again to play"))" : base
  }

  private var accessibilityTitle: String {
    "E\(episode.episodeNumber) \(episode.name)"
  }
}

nonisolated enum EpisodeSourceSummary: Equatable, Sendable {
  case idle
  case loading
  case available(count: Int, bestBadge: String?)
  case unavailable

  static func from(episodeNumber: Int, snapshot: SeasonSourceResolutionSnapshot?) -> Self {
    guard let snapshot else { return .idle }
    let streams = snapshot.streamsByEpisode[episodeNumber] ?? []
    if !streams.isEmpty {
      let best = streams[0]
      let badge = [best.resolutionBadge, best.hdrFormat]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
      return .available(count: streams.count, bestBadge: badge.isEmpty ? nil : badge)
    }
    if !snapshot.isFinished {
      return .loading
    }
    if !snapshot.sourceStates.isEmpty {
      return .unavailable
    }
    return .idle
  }
}
