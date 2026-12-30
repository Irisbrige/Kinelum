import SwiftUI

/// 分辨率分类枚举（按清晰度从高到低排序；同一播放源存在多个分辨率时分别归入对应分组）
nonisolated enum StreamResolutionCategory: Int, CaseIterable, Identifiable, Comparable, Sendable {
  case uhd4K = 5
  case qhd2K = 4
  case fhd1080p = 3
  case hd720p = 2
  case sd = 1
  case other = 0

  var id: Int { rawValue }

  static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue < rhs.rawValue
  }

  static func from(_ stream: ResolvedStream) -> Self {
    switch stream.resolutionRank {
    case 4: .uhd4K
    case 3: .qhd2K
    case 2: .fhd1080p
    case 1: .hd720p
    default:
      max(stream.width ?? 0, stream.height ?? 0) > 0 ? .sd : .other
    }
  }

  var title: String {
    switch self {
    case .uhd4K: "4K"
    case .qhd2K: "2K"
    case .fhd1080p: "1080p"
    case .hd720p: "720p"
    case .sd: "SD"
    case .other: L10n.t("Other")
    }
  }
}

nonisolated struct StreamResolutionGroup: Identifiable, Sendable {
  let category: StreamResolutionCategory
  let streams: [ResolvedStream]

  var id: StreamResolutionCategory { category }

  static func group(_ streams: [ResolvedStream]) -> [StreamResolutionGroup] {
    var buckets: [StreamResolutionCategory: [ResolvedStream]] = [:]
    for stream in streams {
      let category = StreamResolutionCategory.from(stream)
      buckets[category, default: []].append(stream)
    }
    return buckets.keys
      .sorted(by: >)
      .map { StreamResolutionGroup(category: $0, streams: buckets[$0] ?? []) }
  }
}

/// 多播放源聚合选线组件（按分辨率分类；详情页采用固定高度横向滚动条带；分集选源弹窗采用竖向分组列表）
struct SourcePickerSection: View {
  enum LayoutMode {
    case horizontal
    case vertical
  }

  static var horizontalCardHeight: CGFloat {
    #if os(macOS)
    78
    #else
    86
    #endif
  }

  static var horizontalStripHeight: CGFloat {
    #if os(macOS)
    horizontalCardHeight + 6
    #else
    horizontalCardHeight + 4
    #endif
  }

  private static var horizontalHeaderHeight: CGFloat {
    #if os(macOS)
    28
    #else
    32
    #endif
  }

  private static let iosSubHeaderHeight: CGFloat = 26

  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let snapshot: SourceResolutionSnapshot?
  let sourceNames: [UUID: String]
  let preferredSourceID: UUID?
  let onPlayStream: (ResolvedStream) -> Void
  let onTogglePreferredSource: (UUID) -> Void
  let onRefresh: () -> Void
  var onReauthenticateSource: ((UUID) -> Void)? = nil
  var contextLabel: String? = nil
  var layout: LayoutMode = .horizontal

  @State private var selectedResolution: StreamResolutionCategory?

  var body: some View {
    let _ = appLanguageRaw
    let allStreams = snapshot?.streams ?? []
    let groups = StreamResolutionGroup.group(allStreams)
    let activeGroup = resolvedActiveGroup(from: groups, allStreams: allStreams)

    VStack(alignment: .leading, spacing: layout == .horizontal ? 10 : 12) {
      headerBar(allStreams: allStreams, groups: groups, activeCategory: activeGroup?.category)
        .frame(height: layout == .horizontal ? Self.horizontalHeaderHeight : nil)

      if layout == .horizontal {
        #if !os(macOS)
        iosHorizontalMetaRow(snapshot: snapshot, groups: groups, activeCategory: activeGroup?.category)
          .frame(height: Self.iosSubHeaderHeight, alignment: .leading)
        #endif

        horizontalContentSlot(
          snapshot: snapshot,
          allStreams: allStreams,
          groups: groups,
          activeGroup: activeGroup
        )
        .frame(height: Self.horizontalStripHeight)
      } else if let snapshot {
        #if os(macOS)
        if shouldShowMacStatusStrip(snapshot) {
          macSourceStatusStrip(snapshot.sourceStates)
        }
        #else
        if !snapshot.sourceStates.isEmpty {
          iosSourceStatusStrip(snapshot.sourceStates)
        }
        #endif

        if allStreams.isEmpty {
          if snapshot.isFinished {
            emptyStateCard(snapshot)
          }
        } else {
          streamsContent(
            allStreams: allStreams,
            groups: groups,
            activeGroup: activeGroup
          )
        }
      }
    }
    .onChange(of: allStreams.map(\.id)) { _, _ in
      if let selected = selectedResolution, !groups.contains(where: { $0.category == selected }) {
        selectedResolution = nil
      }
    }
  }

  @ViewBuilder
  private func horizontalContentSlot(
    snapshot: SourceResolutionSnapshot?,
    allStreams: [ResolvedStream],
    groups: [StreamResolutionGroup],
    activeGroup: StreamResolutionGroup?
  ) -> some View {
    if let snapshot {
      if allStreams.isEmpty {
        if snapshot.isFinished {
          emptyStateCard(snapshot)
        } else {
          loadingPlaceholderStrip(snapshot: snapshot)
        }
      } else {
        streamsContent(
          allStreams: allStreams,
          groups: groups,
          activeGroup: activeGroup
        )
      }
    } else {
      loadingPlaceholderStrip(snapshot: nil)
    }
  }

  private func resolvedActiveGroup(
    from groups: [StreamResolutionGroup],
    allStreams: [ResolvedStream]
  ) -> StreamResolutionGroup? {
    guard !groups.isEmpty else { return nil }
    if let selected = selectedResolution,
       let matched = groups.first(where: { $0.category == selected })
    {
      return matched
    }
    if let topStream = allStreams.first {
      let topCategory = StreamResolutionCategory.from(topStream)
      if let matched = groups.first(where: { $0.category == topCategory }) {
        return matched
      }
    }
    return groups.first
  }

  @ViewBuilder
  private func headerBar(
    allStreams: [ResolvedStream],
    groups: [StreamResolutionGroup],
    activeCategory: StreamResolutionCategory?
  ) -> some View {
    HStack(alignment: .center, spacing: 10) {
      #if os(macOS)
      Text(L10n.t("Available Sources"))
        .font(.system(size: 17.5, weight: .medium))
        .tracking(-0.2)
        .foregroundStyle(TheaterTheme.textPrimary)
        .layoutPriority(1)

      if let contextLabel, !contextLabel.isEmpty {
        Text(contextLabel)
          .font(.system(size: 12, weight: .regular).monospacedDigit())
          .foregroundStyle(TheaterTheme.textTertiary)
          .layoutPriority(1)
      }

      if let snapshot, !snapshot.isFinished {
        ProgressView()
          .controlSize(.small)
          .frame(width: 16, height: 16)
      }

      if layout == .horizontal, !groups.isEmpty {
        if groups.count > 1 {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              ForEach(groups) { group in
                MacResolutionTabChip(
                  title: group.category.title,
                  count: group.streams.count,
                  isActive: activeCategory == group.category
                ) {
                  withAnimation(.easeOut(duration: 0.16)) {
                    selectedResolution = group.category
                  }
                }
              }
            }
            .padding(.leading, 2)
          }
          .frame(height: Self.horizontalHeaderHeight)
        } else if let onlyGroup = groups.first {
          Text(onlyGroup.category.title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(TheaterTheme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(TheaterTheme.surfacePlaceholder, in: Capsule())
            .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.5))
        }
      }

      Spacer(minLength: 8)

      if layout == .horizontal, let snapshot, !allStreams.isEmpty {
        inlineIssueIndicator(for: snapshot)
      }

      if !allStreams.isEmpty {
        Text("\(allStreams.count)")
          .font(.system(size: 12, weight: .regular).monospacedDigit())
          .foregroundStyle(TheaterTheme.textTertiary)
      }

      Button {
        onRefresh()
      } label: {
        Image(systemName: "arrow.clockwise")
          .font(.system(size: 11.5, weight: .regular))
          .foregroundStyle(TheaterTheme.textTertiary)
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(L10n.t("Refresh"))
      #else
      Text(L10n.t("Available Sources"))
        .font(.system(size: 18, weight: .bold, design: .rounded))
        .foregroundStyle(TheaterTheme.textPrimary)

      if let contextLabel, !contextLabel.isEmpty {
        Text(contextLabel)
          .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(TheaterTheme.textSecondary)
      }

      if let snapshot, !snapshot.isFinished {
        ProgressView()
          .controlSize(.small)
      } else if !allStreams.isEmpty {
        let badgeKey = allStreams.count == 1 ? "%lld STREAM" : "%lld STREAMS"
        CinemaSpecBadge(text: L10n.format(badgeKey, allStreams.count), tint: TheaterTheme.successGreen)
      }

      Spacer()

      Button {
        onRefresh()
      } label: {
        Label(L10n.t("Refresh"), systemImage: "arrow.clockwise")
          .labelStyle(.iconOnly)
      }
      .buttonStyle(CinemaGlassButtonStyle(compact: true))
      #endif
    }
  }

  #if os(macOS)
  @ViewBuilder
  private func inlineIssueIndicator(for snapshot: SourceResolutionSnapshot) -> some View {
    let unauthorizedIDs = snapshot.sourceStates
      .filter { $0.value == .unauthorized }
      .map(\.key)
      .sorted(by: { $0.uuidString < $1.uuidString })
    let failedCount = snapshot.sourceStates.values.filter {
      if case .failed = $0 { return true }
      return false
    }.count

    if let firstUnauthorized = unauthorizedIDs.first, let onReauthenticateSource {
      Button {
        onReauthenticateSource(firstUnauthorized)
      } label: {
        HStack(spacing: 4) {
          Circle().fill(Color.red).frame(width: 5, height: 5)
          Text(L10n.t("Re-Login"))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.red)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.red.opacity(0.10), in: Capsule())
      }
      .buttonStyle(.plain)
      .help(L10n.format("%@ · auth expired", sourceNames[firstUnauthorized] ?? L10n.t("Sources")))
    } else if failedCount > 0 {
      HStack(spacing: 4) {
        Circle().fill(Color.red).frame(width: 5, height: 5)
        Text("\(failedCount)")
          .font(.system(size: 11, weight: .medium).monospacedDigit())
          .foregroundStyle(.red)
      }
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background(Color.red.opacity(0.08), in: Capsule())
    }
  }
  #endif

  #if !os(macOS)
  private func shouldShowIOSStatusPill(state: SourceQueryState, groupsEmpty: Bool) -> Bool {
    if groupsEmpty { return true }
    switch state {
    case .loading, .unauthorized, .failed:
      return true
    case .found, .notFound:
      return false
    }
  }

  private func iosHorizontalMetaRow(
    snapshot: SourceResolutionSnapshot?,
    groups: [StreamResolutionGroup],
    activeCategory: StreamResolutionCategory?
  ) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        if !groups.isEmpty {
          ForEach(groups) { group in
            let isSelected = activeCategory == group.category
            Button {
              withAnimation(.easeOut(duration: 0.16)) {
                selectedResolution = group.category
              }
            } label: {
              HStack(spacing: 4) {
                Text(group.category.title)
                  .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                Text("\(group.streams.count)")
                  .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                  .opacity(0.75)
              }
              .foregroundStyle(isSelected ? TheaterTheme.canvasTop : TheaterTheme.textPrimary.opacity(0.84))
              .padding(.horizontal, 10)
              .padding(.vertical, 4)
              .background(
                Capsule()
                  .fill(isSelected ? TheaterTheme.textPrimary : TheaterTheme.surfaceCard)
                  .overlay(
                    Capsule().strokeBorder(isSelected ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                  )
              )
            }
            .buttonStyle(.plain)
          }
        }

        if let snapshot, !snapshot.sourceStates.isEmpty {
          ForEach(Array(snapshot.sourceStates.keys).sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
            let name = sourceNames[id] ?? L10n.t("Sources")
            let state = snapshot.sourceStates[id] ?? .loading
            if shouldShowIOSStatusPill(state: state, groupsEmpty: groups.isEmpty) {
              if state == .unauthorized, let onReauthenticateSource {
                Button {
                  onReauthenticateSource(id)
                } label: {
                  HStack(spacing: 5) {
                    statusDot(for: state)
                    Text(statusText(name: name, state: state))
                      .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                      .foregroundStyle(.red)
                    Text(L10n.t("Re-Login"))
                      .font(.system(size: 10, weight: .bold, design: .rounded))
                      .foregroundStyle(.white)
                      .padding(.horizontal, 5)
                      .padding(.vertical, 1.5)
                      .background(Color.red.opacity(0.85), in: Capsule())
                  }
                  .padding(.horizontal, 8)
                  .padding(.vertical, 3)
                  .background(Color.red.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
              } else {
                HStack(spacing: 5) {
                  statusDot(for: state)
                  Text(statusText(name: name, state: state))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(TheaterTheme.textSecondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(TheaterTheme.surfaceCard, in: Capsule())
                .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.7))
              }
            }
          }
        }
      }
    }
    .frame(height: Self.iosSubHeaderHeight)
  }
  #endif

  private func loadingPlaceholderStrip(snapshot: SourceResolutionSnapshot?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        ProgressView()
          .controlSize(.small)
        Text(L10n.t("Finding Sources..."))
          .font(.system(size: 13))
          .foregroundStyle(TheaterTheme.textTertiary)
      }

      #if os(macOS)
      if let snapshot, !snapshot.sourceStates.isEmpty {
        macSourceStatusStrip(snapshot.sourceStates)
      }
      #endif
    }
    .padding(.horizontal, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: Self.horizontalStripHeight)
    .gallerySculptedSurface(cornerRadius: 12)
  }

  @ViewBuilder
  private func emptyStateCard(_ snapshot: SourceResolutionSnapshot) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Image(systemName: snapshot.sourceStates.isEmpty ? "server.rack" : "magnifyingglass")
          .font(.system(size: 14, weight: .light))
          .foregroundStyle(TheaterTheme.textTertiary)
        Text(
          snapshot.sourceStates.isEmpty
            ? L10n.t("No enabled media sources. Add a server in Sources to start streaming.")
            : L10n.format("No matching stream found across %lld enabled source(s).", snapshot.sourceStates.count)
        )
        .font(.system(size: 13))
        .foregroundStyle(TheaterTheme.textSecondary)
        .lineLimit(1)
      }

      #if os(macOS)
      if layout == .horizontal, shouldShowMacStatusStrip(snapshot) {
        macSourceStatusStrip(snapshot.sourceStates)
      }
      #endif
    }
    .padding(.horizontal, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: layout == .horizontal ? Self.horizontalStripHeight : nil)
    .padding(.vertical, layout == .horizontal ? 0 : 14)
    .gallerySculptedSurface(cornerRadius: 12)
  }

  @ViewBuilder
  private func streamsContent(
    allStreams: [ResolvedStream],
    groups: [StreamResolutionGroup],
    activeGroup: StreamResolutionGroup?
  ) -> some View {
    let topPickStreamID = allStreams.first?.id
    #if os(macOS)
    switch layout {
    case .horizontal:
      if let activeGroup {
        MacHorizontalSourceStrip(
          streams: activeGroup.streams,
          topPickStreamID: topPickStreamID,
          preferredSourceID: preferredSourceID,
          onPlayStream: onPlayStream,
          onTogglePreferredSource: onTogglePreferredSource
        )
        .id(activeGroup.category)
      }
    case .vertical:
      VStack(alignment: .leading, spacing: 18) {
        ForEach(groups) { group in
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              Text(group.category.title)
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(TheaterTheme.textSecondary)
              Text("\(group.streams.count)")
                .font(.system(size: 11, weight: .regular).monospacedDigit())
                .foregroundStyle(TheaterTheme.textTertiary)
            }
            VStack(spacing: 0) {
              ForEach(Array(group.streams.enumerated()), id: \.element.id) { index, stream in
                MacCuratedStreamRow(
                  stream: stream,
                  isTopPick: stream.id == topPickStreamID,
                  isPreferred: preferredSourceID == stream.sourceID,
                  showsBottomDivider: index < group.streams.count - 1,
                  onPlay: { onPlayStream(stream) },
                  onTogglePin: { onTogglePreferredSource(stream.sourceID) }
                )
              }
            }
          }
        }
      }
    }
    #else
    switch layout {
    case .horizontal:
      if let activeGroup {
        IOSHorizontalSourceStrip(
          streams: activeGroup.streams,
          topPickStreamID: topPickStreamID,
          preferredSourceID: preferredSourceID,
          onPlayStream: onPlayStream,
          onTogglePreferredSource: onTogglePreferredSource
        )
        .id(activeGroup.category)
      }
    case .vertical:
      VStack(alignment: .leading, spacing: 14) {
        ForEach(groups) { group in
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
              Text(group.category.title)
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .foregroundStyle(TheaterTheme.textSecondary)
              Text("\(group.streams.count)")
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(TheaterTheme.textTertiary)
            }
            VStack(spacing: 8) {
              ForEach(group.streams) { stream in
                iosStreamCard(stream, isTopPick: stream.id == topPickStreamID)
              }
            }
          }
        }
      }
    }
    #endif
  }

  #if os(macOS)
  /// 仅在检索进行中、或有源认证失效/离线时展示状态条；所有在线源解析完毕后保持画廊洁净
  private func shouldShowMacStatusStrip(_ snapshot: SourceResolutionSnapshot) -> Bool {
    guard !snapshot.sourceStates.isEmpty else { return false }
    if !snapshot.isFinished { return true }
    return snapshot.sourceStates.values.contains { state in
      switch state {
      case .unauthorized, .failed:
        true
      case .loading, .found, .notFound:
        false
      }
    }
  }

  private func macSourceStatusStrip(_ states: [UUID: SourceQueryState]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 14) {
        ForEach(Array(states.keys).sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
          let name = sourceNames[id] ?? L10n.t("Sources")
          let state = states[id] ?? .loading
          if state == .unauthorized, let onReauthenticateSource {
            Button {
              onReauthenticateSource(id)
            } label: {
              HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text(statusText(name: name, state: state))
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(.red)
                Text(L10n.t("Re-Login"))
                  .font(.system(size: 11.5, weight: .medium))
                  .foregroundStyle(.red)
                  .underline()
              }
            }
            .buttonStyle(.plain)
          } else {
            HStack(spacing: 6) {
              statusDot(for: state)
              Text(statusText(name: name, state: state))
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(TheaterTheme.textTertiary)
            }
          }
        }
      }
      .padding(.vertical, 2)
    }
  }
  #endif

  #if !os(macOS)
  private func iosSourceStatusStrip(_ states: [UUID: SourceQueryState]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Array(states.keys).sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
          let name = sourceNames[id] ?? L10n.t("Sources")
          let state = states[id] ?? .loading
          if state == .unauthorized, let onReauthenticateSource {
            Button {
              onReauthenticateSource(id)
            } label: {
              HStack(spacing: 6) {
                statusDot(for: state)
                Text(statusText(name: name, state: state))
                  .font(.system(size: 11, weight: .semibold, design: .rounded))
                  .foregroundStyle(.red)
                Text(L10n.t("Re-Login"))
                  .font(.system(size: 10.5, weight: .bold, design: .rounded))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(Color.red.opacity(0.85), in: Capsule())
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Color.red.opacity(0.12), in: Capsule())
              .overlay(Capsule().strokeBorder(Color.red.opacity(0.4), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
          } else {
            HStack(spacing: 6) {
              statusDot(for: state)
              Text(statusText(name: name, state: state))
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

  private func iosStreamCard(_ stream: ResolvedStream, isTopPick: Bool) -> some View {
    let isPreferred = preferredSourceID == stream.sourceID
    return HStack(spacing: 14) {
      Button {
        onPlayStream(stream)
      } label: {
        HStack(spacing: 14) {
          ZStack {
            Circle()
              .fill(isTopPick ? theaterAccent : theaterAccent.opacity(0.16))
              .frame(width: 40, height: 40)
            Image(systemName: "play.fill")
              .font(.system(size: 15, weight: .bold))
              .foregroundStyle(isTopPick ? Color.white : theaterAccent)
              .offset(x: 1)
          }

          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
              CinemaSpecBadge(text: stream.sourceName, tint: theaterAccent)

              if let origin = stream.originLabel, !origin.isEmpty {
                CinemaSpecBadge(text: origin, tint: TheaterTheme.textSecondary)
              }

              if let res = stream.resolutionBadge {
                CinemaSpecBadge(text: res, tint: res == "4K" ? TheaterTheme.cinemaGold : TheaterTheme.textSecondary)
              }
              if let hdr = stream.hdrFormat {
                let tint: Color = hdr.contains("Dolby") ? TheaterTheme.dolbyPurple : TheaterTheme.hdrAmber
                CinemaSpecBadge(text: hdr, tint: tint)
              }
              if let codec = stream.videoCodec {
                CinemaSpecBadge(text: codec, tint: TheaterTheme.textSecondary)
              }
              if let container = stream.container {
                CinemaSpecBadge(text: container, tint: TheaterTheme.textSecondary)
              }
            }

            HStack(spacing: 10) {
              Text(stream.displayLabel)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
                .lineLimit(1)

              if let audio = stream.audioSummary {
                Text(audio)
                  .font(.caption)
                  .foregroundStyle(TheaterTheme.textSecondary)
                  .lineLimit(1)
              }

              if let size = stream.fileSizeBytes, size > 0 {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(TheaterTheme.textTertiary)
              }

              if let ms = stream.latencyMs {
                Text("\(ms) ms")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(TheaterTheme.successGreen)
              }
            }
          }

          Spacer()
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Button {
        onTogglePreferredSource(stream.sourceID)
      } label: {
        Image(systemName: isPreferred ? "pin.fill" : "pin")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(isPreferred ? TheaterTheme.cinemaGold : TheaterTheme.textTertiary)
          .padding(8)
          .background(
            Circle()
              .fill(isPreferred ? TheaterTheme.cinemaGold.opacity(0.18) : TheaterTheme.surfacePlaceholder)
          )
      }
      .buttonStyle(.plain)
      .help(isPreferred ? L10n.t("Unpin preferred source") : L10n.t("Pin as preferred source for this title"))
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(isTopPick ? TheaterTheme.surfaceCardHover : TheaterTheme.surfaceCard)
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(
              isTopPick ? theaterAccent.opacity(0.45) : TheaterTheme.borderSubtle,
              lineWidth: isTopPick ? 1.1 : 0.8
            )
        )
    )
  }
  #endif

  @ViewBuilder
  private func statusDot(for state: SourceQueryState) -> some View {
    switch state {
    case .loading:
      Circle().fill(TheaterTheme.hdrAmber).frame(width: 6, height: 6)
    case .found:
      Circle().fill(TheaterTheme.successGreen).frame(width: 6, height: 6)
    case .notFound:
      Circle().fill(TheaterTheme.textTertiary).frame(width: 6, height: 6)
    case .unauthorized:
      Image(systemName: "lock.fill")
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.red)
    case .failed:
      Circle().fill(Color.red).frame(width: 6, height: 6)
    }
  }

  private func statusText(name: String, state: SourceQueryState) -> String {
    switch state {
    case .loading: L10n.format("%@ · searching", name)
    case let .found(count): L10n.format("%@ · %lld found", name, count)
    case .notFound: L10n.format("%@ · not found", name)
    case .unauthorized: L10n.format("%@ · auth expired", name)
    case .failed: L10n.format("%@ · offline", name)
    }
  }
}

#if os(macOS)
/// 标题栏内联分辨率圆角标签（选中态实心高对比，未选中态柔和圆角底色）
private struct MacResolutionTabChip: View {
  let title: String
  let count: Int
  let isActive: Bool
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Text(title)
          .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
        Text("\(count)")
          .font(.system(size: 10.5, weight: .regular).monospacedDigit())
          .opacity(isActive ? 0.78 : 0.65)
      }
      .foregroundStyle(
        isActive
          ? TheaterTheme.canvasTop
          : (isHovered ? TheaterTheme.textPrimary : TheaterTheme.textSecondary)
      )
      .padding(.horizontal, 9)
      .padding(.vertical, 3.5)
      .background(
        isActive
          ? TheaterTheme.textPrimary
          : (isHovered ? TheaterTheme.surfaceCardHover : TheaterTheme.surfacePlaceholder),
        in: Capsule()
      )
      .overlay(
        Capsule()
          .strokeBorder(
            isActive ? .clear : (isHovered ? TheaterTheme.borderStrong : TheaterTheme.borderSubtle),
            lineWidth: 0.5
          )
      )
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.14), value: isHovered)
  }
}

/// 横向滚动播放源条带（单行紧凑固定高度，支持触控板横滑、鼠标悬停翻页箭头与单源舒适宽度）
private struct MacHorizontalSourceStrip: View {
  let streams: [ResolvedStream]
  let topPickStreamID: String?
  let preferredSourceID: UUID?
  let onPlayStream: (ResolvedStream) -> Void
  let onTogglePreferredSource: (UUID) -> Void

  @State private var scrollOffsetX: CGFloat = 0
  @State private var maxScrollOffsetX: CGFloat = 0
  @State private var scrollPosition = ScrollPosition(edge: .leading)
  @State private var isStripHovered = false

  private let cardWidth: CGFloat = 252
  private let cardSpacing: CGFloat = 10
  private var canScrollBackward: Bool { scrollOffsetX > 4 }
  private var canScrollForward: Bool { scrollOffsetX < maxScrollOffsetX - 4 }

  var body: some View {
    Group {
      if streams.count == 1, let only = streams.first {
        HStack(spacing: 0) {
          MacCuratedStreamCard(
            stream: only,
            isTopPick: only.id == topPickStreamID,
            isPreferred: preferredSourceID == only.sourceID,
            onPlay: { onPlayStream(only) },
            onTogglePin: { onTogglePreferredSource(only.sourceID) }
          )
          .frame(maxWidth: 380, alignment: .leading)
          Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
      } else {
        ZStack {
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: cardSpacing) {
              ForEach(streams) { stream in
                MacCuratedStreamCard(
                  stream: stream,
                  isTopPick: stream.id == topPickStreamID,
                  isPreferred: preferredSourceID == stream.sourceID,
                  onPlay: { onPlayStream(stream) },
                  onTogglePin: { onTogglePreferredSource(stream.sourceID) }
                )
                .frame(width: cardWidth)
              }
            }
            .padding(.vertical, 3)
            .frame(height: SourcePickerSection.horizontalStripHeight)
          }
          .frame(height: SourcePickerSection.horizontalStripHeight)
          .scrollPosition($scrollPosition)
          .onScrollGeometryChange(for: ScrollMetrics.self) { geo in
            ScrollMetrics(
              offsetX: max(0, geo.contentOffset.x + geo.contentInsets.leading),
              maxOffsetX: max(0, geo.contentSize.width - geo.containerSize.width)
            )
          } action: { _, metrics in
            scrollOffsetX = metrics.offsetX
            maxScrollOffsetX = metrics.maxOffsetX
          }
          .mask {
            HStack(spacing: 0) {
              LinearGradient(
                colors: [canScrollBackward ? .clear : .black, .black],
                startPoint: .leading,
                endPoint: .trailing
              )
              .frame(width: 22)
              Rectangle().fill(.black)
              LinearGradient(
                colors: [.black, canScrollForward ? .clear : .black],
                startPoint: .leading,
                endPoint: .trailing
              )
              .frame(width: 32)
            }
          }

          if isStripHovered {
            HStack {
              if canScrollBackward {
                scrollStepButton(systemImage: "chevron.left") {
                  scrollBy(-(cardWidth + cardSpacing) * 2)
                }
              }
              Spacer()
              if canScrollForward {
                scrollStepButton(systemImage: "chevron.right") {
                  scrollBy((cardWidth + cardSpacing) * 2)
                }
              }
            }
            .padding(.horizontal, 6)
            .transition(.opacity)
          }
        }
        .onHover { hovering in
          withAnimation(.easeOut(duration: 0.16)) {
            isStripHovered = hovering
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: SourcePickerSection.horizontalStripHeight)
  }

  private func scrollBy(_ delta: CGFloat) {
    let target = min(max(0, scrollOffsetX + delta), maxScrollOffsetX)
    withAnimation(.easeOut(duration: 0.28)) {
      scrollPosition.scrollTo(x: target)
    }
  }

  private func scrollStepButton(systemImage: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(TheaterTheme.textPrimary)
        .frame(width: 28, height: 28)
        .background(.regularMaterial, in: Circle())
        .overlay(Circle().strokeBorder(TheaterTheme.borderStrong, lineWidth: 0.6))
        .shadow(color: TheaterTheme.shadowColor, radius: 8, y: 3)
    }
    .buttonStyle(.plain)
  }

  private struct ScrollMetrics: Equatable {
    let offsetX: CGFloat
    let maxOffsetX: CGFloat
  }
}

/// 横向条带单张雕塑感播放源卡片（固定高度对齐，悬停柔和抬升并透出完整版本信息）
private struct MacCuratedStreamCard: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  let stream: ResolvedStream
  let isTopPick: Bool
  let isPreferred: Bool
  let onPlay: () -> Void
  let onTogglePin: () -> Void

  @State private var isHovered = false

  private var humanSummaryLine: String {
    var parts: [String] = []
    if let origin = stream.originLabel, !origin.isEmpty { parts.append(origin) }
    if let hdr = stream.hdrFormat { parts.append(hdr) }
    if let audio = stream.audioSummary, !audio.isEmpty { parts.append(audio) }
    if let size = stream.fileSizeBytes, size > 0 {
      parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
    }
    return parts.isEmpty ? stream.displayLabel : parts.joined(separator: " · ")
  }

  private var technicalDetailLine: String {
    var parts: [String] = []
    if let codec = stream.videoCodec { parts.append(codec) }
    if let container = stream.container { parts.append(container) }
    if let bitRate = stream.bitRate, bitRate > 0 {
      let mbps = Double(bitRate) / 1_000_000.0
      parts.append(String(format: "%.1f Mbps", mbps))
    }
    if parts.isEmpty, !stream.displayLabel.isEmpty, stream.displayLabel != humanSummaryLine {
      parts.append(stream.displayLabel)
    }
    return parts.joined(separator: " · ")
  }

  private var tooltipText: String {
    var parts: [String] = [stream.sourceName]
    if let res = stream.resolutionBadge { parts.append(res) }
    if !stream.displayLabel.isEmpty { parts.append(stream.displayLabel) }
    if !humanSummaryLine.isEmpty && humanSummaryLine != stream.displayLabel { parts.append(humanSummaryLine) }
    if !technicalDetailLine.isEmpty { parts.append(technicalDetailLine) }
    if let ms = stream.latencyMs { parts.append("\(ms) ms") }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 8) {
        ZStack {
          Circle()
            .fill(
              isTopPick
                ? (colorScheme == .dark ? Color.white.opacity(0.94) : TheaterTheme.textPrimary)
                : TheaterTheme.surfacePlaceholder
            )
            .frame(width: 24, height: 24)
          Image(systemName: "play.fill")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(
              isTopPick
                ? (colorScheme == .dark ? Color.black : Color.white)
                : TheaterTheme.textPrimary
            )
            .offset(x: 0.7)
        }

        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(stream.sourceName)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(TheaterTheme.textPrimary)
            .lineLimit(1)

          if isTopPick {
            Text(L10n.t("Recommended"))
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(theaterAccent)
              .layoutPriority(1)
          }
        }

        Spacer(minLength: 4)

        Button(action: onTogglePin) {
          Image(systemName: isPreferred ? "pin.fill" : "pin")
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(isPreferred ? theaterAccent : TheaterTheme.textTertiary)
            .frame(width: 22, height: 22)
            .background(
              Circle()
                .fill(isPreferred ? theaterAccent.opacity(0.12) : .clear)
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isPreferred || isHovered ? 1 : 0)
        .help(isPreferred ? L10n.t("Unpin preferred source") : L10n.t("Pin as preferred source for this title"))
      }

      Text(humanSummaryLine)
        .font(.system(size: 11.5, weight: .regular).monospacedDigit())
        .foregroundStyle(TheaterTheme.textSecondary)
        .lineLimit(1)

      HStack(spacing: 8) {
        Text(technicalDetailLine.isEmpty ? stream.displayLabel : technicalDetailLine)
          .font(.system(size: 10.5, design: .monospaced))
          .foregroundStyle(TheaterTheme.textTertiary)
          .lineLimit(1)

        Spacer(minLength: 4)

        if let ms = stream.latencyMs {
          Text("\(ms) ms")
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(TheaterTheme.textTertiary)
            .layoutPriority(1)
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: SourcePickerSection.horizontalCardHeight)
    .background(
      isHovered ? TheaterTheme.surfaceCardHover : TheaterTheme.surfaceCard,
      in: RoundedRectangle(cornerRadius: 12, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(
          isTopPick
            ? theaterAccent.opacity(isHovered ? 0.55 : 0.34)
            : (isHovered ? TheaterTheme.borderStrong : TheaterTheme.borderSubtle),
          lineWidth: isTopPick ? 0.9 : 0.6
        )
    )
    .shadow(
      color: isHovered ? TheaterTheme.hoverShadowColor.opacity(0.5) : TheaterTheme.shadowColor.opacity(0.4),
      radius: isHovered ? 10 : 6,
      y: isHovered ? 4 : 2
    )
    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .onTapGesture(perform: onPlay)
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.16), value: isHovered)
    .help(tooltipText)
    .accessibilityAddTraits(.isButton)
  }
}

/// 「静谧画廊」无框发丝线播放源行（用于分集选源弹窗竖向列表）
private struct MacCuratedStreamRow: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  let stream: ResolvedStream
  let isTopPick: Bool
  let isPreferred: Bool
  let showsBottomDivider: Bool
  let onPlay: () -> Void
  let onTogglePin: () -> Void

  @State private var isHovered = false

  private var humanSummaryLine: String {
    var parts: [String] = []
    if let origin = stream.originLabel, !origin.isEmpty { parts.append(origin) }
    if let res = stream.resolutionBadge { parts.append(res) }
    if let hdr = stream.hdrFormat { parts.append(hdr) }
    if let audio = stream.audioSummary, !audio.isEmpty { parts.append(audio) }
    if let size = stream.fileSizeBytes, size > 0 {
      parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
    }
    return parts.isEmpty ? stream.displayLabel : parts.joined(separator: " · ")
  }

  private var technicalDetailLine: String {
    var parts: [String] = []
    if !stream.displayLabel.isEmpty { parts.append(stream.displayLabel) }
    if let codec = stream.videoCodec { parts.append(codec) }
    if let container = stream.container { parts.append(container) }
    if let bitRate = stream.bitRate, bitRate > 0 {
      let mbps = Double(bitRate) / 1_000_000.0
      parts.append(String(format: "%.1f Mbps", mbps))
    }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Button(action: onPlay) {
          HStack(spacing: 14) {
            ZStack {
              Circle()
                .fill(
                  isTopPick
                    ? (colorScheme == .dark ? Color.white.opacity(0.94) : TheaterTheme.textPrimary)
                    : TheaterTheme.surfacePlaceholder
                )
                .frame(width: 34, height: 34)
              Image(systemName: "play.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(
                  isTopPick
                    ? (colorScheme == .dark ? Color.black : Color.white)
                    : TheaterTheme.textPrimary
                )
                .offset(x: 1)
            }

            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 8) {
                Text(stream.sourceName)
                  .font(.system(size: 14, weight: .medium))
                  .foregroundStyle(TheaterTheme.textPrimary)

                if isTopPick {
                  Text(L10n.t("Recommended"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theaterAccent)
                }
              }

              Text(humanSummaryLine)
                .font(.system(size: 12.5, weight: .regular).monospacedDigit())
                .foregroundStyle(TheaterTheme.textSecondary)
                .lineLimit(1)

              if isHovered && !technicalDetailLine.isEmpty && technicalDetailLine != humanSummaryLine {
                Text(technicalDetailLine)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(TheaterTheme.textTertiary)
                  .lineLimit(1)
                  .transition(.opacity)
              }
            }

            Spacer(minLength: 12)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if let ms = stream.latencyMs {
          Text("\(ms) ms")
            .font(.system(size: 11.5, weight: .regular).monospacedDigit())
            .foregroundStyle(TheaterTheme.textTertiary)
        }

        Button(action: onTogglePin) {
          Image(systemName: isPreferred ? "pin.fill" : "pin")
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(isPreferred ? theaterAccent : TheaterTheme.textTertiary)
            .frame(width: 28, height: 28)
            .background(
              Circle()
                .fill(isPreferred ? theaterAccent.opacity(0.12) : .clear)
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isPreferred ? L10n.t("Unpin preferred source") : L10n.t("Pin as preferred source for this title"))
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 13)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(isHovered ? TheaterTheme.surfaceCardHover : .clear)
      )
      .animation(.easeOut(duration: 0.16), value: isHovered)

      if showsBottomDivider && !isHovered {
        GalleryHairline()
          .padding(.horizontal, 14)
      }
    }
    .padding(.horizontal, -14)
    .onHover { isHovered = $0 }
  }
}
#else
/// iOS / iPadOS 横向滑动播放源卡片条带（支持多源横滑、单源铺满）
private struct IOSHorizontalSourceStrip: View {
  let streams: [ResolvedStream]
  let topPickStreamID: String?
  let preferredSourceID: UUID?
  let onPlayStream: (ResolvedStream) -> Void
  let onTogglePreferredSource: (UUID) -> Void

  var body: some View {
    Group {
      if streams.count == 1, let only = streams.first {
        IOSCompactStreamCard(
          stream: only,
          isTopPick: only.id == topPickStreamID,
          isPreferred: preferredSourceID == only.sourceID,
          onPlay: { onPlayStream(only) },
          onTogglePin: { onTogglePreferredSource(only.sourceID) }
        )
        .padding(.vertical, 2)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 10) {
            ForEach(streams) { stream in
              IOSCompactStreamCard(
                stream: stream,
                isTopPick: stream.id == topPickStreamID,
                isPreferred: preferredSourceID == stream.sourceID,
                onPlay: { onPlayStream(stream) },
                onTogglePin: { onTogglePreferredSource(stream.sourceID) }
              )
              .frame(width: 256)
            }
          }
          .padding(.vertical, 2)
          .frame(height: SourcePickerSection.horizontalStripHeight)
        }
        .frame(height: SourcePickerSection.horizontalStripHeight)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: SourcePickerSection.horizontalStripHeight)
  }
}

private struct IOSCompactStreamCard: View {
  @Environment(\.theaterAccent) private var theaterAccent
  let stream: ResolvedStream
  let isTopPick: Bool
  let isPreferred: Bool
  let onPlay: () -> Void
  let onTogglePin: () -> Void

  private var specSummary: String {
    [
      stream.originLabel,
      stream.hdrFormat,
      stream.videoCodec,
      stream.container,
    ]
    .compactMap { $0 }
    .filter { !$0.isEmpty }
    .joined(separator: " · ")
  }

  private var detailSummary: String {
    var parts: [String] = []
    if let audio = stream.audioSummary, !audio.isEmpty { parts.append(audio) }
    if let size = stream.fileSizeBytes, size > 0 {
      parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
    }
    if parts.isEmpty, !stream.displayLabel.isEmpty {
      parts.append(stream.displayLabel)
    }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 9) {
        Button(action: onPlay) {
          HStack(spacing: 9) {
            ZStack {
              Circle()
                .fill(isTopPick ? theaterAccent : theaterAccent.opacity(0.16))
                .frame(width: 26, height: 26)
              Image(systemName: "play.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isTopPick ? Color.white : theaterAccent)
                .offset(x: 0.7)
            }

            Text(stream.sourceName)
              .font(.system(size: 13, weight: .semibold, design: .rounded))
              .foregroundStyle(TheaterTheme.textPrimary)
              .lineLimit(1)

            Spacer(minLength: 4)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Button(action: onTogglePin) {
          Image(systemName: isPreferred ? "pin.fill" : "pin")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(isPreferred ? TheaterTheme.cinemaGold : TheaterTheme.textTertiary)
            .padding(5)
            .background(
              Circle()
                .fill(isPreferred ? TheaterTheme.cinemaGold.opacity(0.18) : TheaterTheme.surfacePlaceholder)
            )
        }
        .buttonStyle(.plain)
      }

      Button(action: onPlay) {
        VStack(alignment: .leading, spacing: 3) {
          Text(specSummary.isEmpty ? " " : specSummary)
            .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(isTopPick ? theaterAccent : TheaterTheme.textSecondary)
            .lineLimit(1)

          HStack(spacing: 6) {
            Text(detailSummary.isEmpty ? stream.displayLabel : detailSummary)
              .font(.caption)
              .foregroundStyle(TheaterTheme.textTertiary)
              .lineLimit(1)

            Spacer(minLength: 4)

            if let ms = stream.latencyMs {
              Text("\(ms) ms")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(TheaterTheme.successGreen)
                .layoutPriority(1)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: SourcePickerSection.horizontalCardHeight)
    .background(
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .fill(isTopPick ? TheaterTheme.surfaceCardHover : TheaterTheme.surfaceCard)
        .overlay(
          RoundedRectangle(cornerRadius: 13, style: .continuous)
            .strokeBorder(
              isTopPick ? theaterAccent.opacity(0.45) : TheaterTheme.borderSubtle,
              lineWidth: isTopPick ? 1.1 : 0.8
            )
        )
    )
  }
}
#endif
