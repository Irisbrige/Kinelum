import KineModel
import SwiftUI

/// 播放器内浮动的双字幕选择面板：
/// - 替代易在播放高频刷新时被 SwiftUI 重置的嵌套 `Menu`
/// - 通过主/副字幕标签清晰展示双方当前选中项，行内使用高亮底色与勾选图标
/// - 打开期间暂停控制栏自动隐藏，确保播放时操作稳定不闪烁
struct TheaterSubtitleMenuPanel: View {
  enum Tab: Hashable {
    case primary
    case secondary
  }

  @Environment(\.theaterAccent) private var theaterAccent
  let session: TheaterPlaybackSession
  let isNarrowPortrait: Bool
  let isLandscapePhone: Bool
  let chromeHorizontalPadding: CGFloat
  let chromeTopPadding: CGFloat
  let chromeBottomPadding: CGFloat
  let onImportSubtitle: () -> Void
  let onOpenAppearance: () -> Void
  let onClose: () -> Void

  @State private var selectedTab: Tab = .primary

  var body: some View {
    let card = VStack(alignment: .leading, spacing: 10) {
      header
      tabSwitcher

      Divider()
        .overlay(Color.white.opacity(0.14))

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 6) {
          switch selectedTab {
          case .primary:
            primaryTrackList
          case .secondary:
            secondaryTrackList
          }
        }
        .padding(.bottom, 2)
      }
      .frame(maxHeight: isLandscapePhone ? 170 : 300)

      if session.isExternalSubtitleSelected {
        Divider()
          .overlay(Color.white.opacity(0.12))
        timingBar
      }

      Divider()
        .overlay(Color.white.opacity(0.12))

      footerActions
    }
    .padding(14)
    .frame(width: isNarrowPortrait ? 306 : 332, alignment: .leading)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.58))
      }
      .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .onTapGesture {}
    }
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.85)
    )
    .shadow(color: .black.opacity(0.52), radius: 22, y: 8)
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }

    let container = VStack {
      Spacer(minLength: 0)
      HStack {
        Spacer(minLength: 0)
        card
      }
    }
    .padding(.trailing, chromeHorizontalPadding)
    .padding(.top, chromeTopPadding + 44)
    .padding(.bottom, chromeBottomPadding + (isLandscapePhone ? 58 : 74))

    #if os(macOS)
    container.ignoresSafeArea(edges: .top)
    #else
    container
    #endif
  }

  private var header: some View {
    HStack(spacing: 8) {
      Image(systemName: session.hasAnyActiveSubtitle ? "captions.bubble.fill" : "captions.bubble")
        .font(.system(size: 13.5, weight: .semibold))
        .foregroundStyle(theaterAccent)

      Text(L10n.t("Subtitles"))
        .font(.system(size: 13.5, weight: .bold, design: TheaterTheme.fontDesign))
        .foregroundStyle(.white)

      Spacer(minLength: 8)

      Button {
        onClose()
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 10.5, weight: .bold))
          .foregroundStyle(.white.opacity(0.85))
          .frame(width: 24, height: 24)
          .background(Color.white.opacity(0.14), in: Circle())
      }
      .buttonStyle(.plain)
    }
  }

  private var tabSwitcher: some View {
    HStack(spacing: 6) {
      tabButton(
        tab: .primary,
        title: L10n.t("Primary Subtitle"),
        summary: primarySubtitleDisplayName ?? L10n.t("Off"),
        isActiveSelection: primarySubtitleDisplayName != nil
      )

      tabButton(
        tab: .secondary,
        title: L10n.t("Secondary Subtitle"),
        summary: session.secondarySubtitleDisplayName ?? L10n.t("Off"),
        isActiveSelection: session.secondarySubtitleDisplayName != nil
      )
    }
    .padding(3)
    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  private func tabButton(
    tab: Tab,
    title: String,
    summary: String,
    isActiveSelection: Bool
  ) -> some View {
    let isSelectedTab = selectedTab == tab
    return Button {
      withAnimation(.easeOut(duration: 0.14)) {
        selectedTab = tab
      }
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.system(size: 10.5, weight: .semibold, design: TheaterTheme.fontDesign))
          .foregroundStyle(isSelectedTab ? .white : .white.opacity(0.65))
        Text(summary)
          .font(.system(size: 11.5, weight: isActiveSelection ? .semibold : .regular, design: TheaterTheme.fontDesign))
          .foregroundStyle(isActiveSelection ? theaterAccent : .white.opacity(0.5))
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background {
        if isSelectedTab {
          RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            .fill(Color.white.opacity(0.16))
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder
  private var primaryTrackList: some View {
    trackRow(
      title: L10n.t("Off"),
      isSelected: !session.isSubtitleVisible || (session.selectedEmbeddedSubtitleTrackID == nil && session.selectedExternalSubtitleID == nil),
      action: {
        session.disableSubtitles(persistPreference: true)
      }
    )

    if !session.embeddedSubtitleTracks.isEmpty {
      sectionHeader(L10n.t("Embedded"))
      ForEach(session.embeddedSubtitleTracks) { track in
        trackRow(
          title: track.title,
          badge: track.languageCode?.uppercased(),
          isSelected: session.isSubtitleVisible && session.selectedEmbeddedSubtitleTrackID == track.id,
          action: {
            session.selectEmbeddedSubtitle(id: track.id)
          }
        )
      }
    }

    if !session.serverSubtitles.isEmpty {
      sectionHeader(L10n.t("Server Subtitles"))
      ForEach(session.serverSubtitles) { sub in
        trackRow(
          title: sub.title,
          badge: sub.languageCode?.uppercased(),
          isSelected: session.isSubtitleVisible && session.selectedExternalSubtitleID == sub.id,
          action: {
            Task { await session.selectExternalSubtitle(sub) }
          }
        )
      }
    }

    if !session.localSubtitles.isEmpty {
      sectionHeader(L10n.t("Local Subtitles"))
      ForEach(session.localSubtitles) { sub in
        trackRow(
          title: sub.title,
          badge: sub.format.uppercased(),
          isSelected: session.isSubtitleVisible && session.selectedExternalSubtitleID == sub.id,
          action: {
            Task { await session.selectExternalSubtitle(sub) }
          }
        )
      }
    }
  }

  @ViewBuilder
  private var secondaryTrackList: some View {
    trackRow(
      title: L10n.t("Off"),
      isSelected: !session.hasAnyActiveSecondarySubtitle,
      action: {
        session.disableSecondarySubtitles()
      }
    )

    if !session.embeddedSubtitleTracks.isEmpty {
      sectionHeader(L10n.t("Embedded"))
      ForEach(session.embeddedSubtitleTracks) { track in
        let usedAsPrimary = session.isSubtitleVisible && session.selectedEmbeddedSubtitleTrackID == track.id
        trackRow(
          title: track.title,
          badge: usedAsPrimary ? L10n.t("Primary Subtitle") : track.languageCode?.uppercased(),
          isSelected: session.isSubtitleVisible && session.selectedSecondaryEmbeddedSubtitleTrackID == track.id,
          isDisabled: usedAsPrimary,
          action: {
            session.selectSecondaryEmbeddedSubtitle(id: track.id)
          }
        )
      }
    }

    if !session.serverSubtitles.isEmpty {
      sectionHeader(L10n.t("Server Subtitles"))
      ForEach(session.serverSubtitles) { sub in
        let usedAsPrimary = session.isSubtitleVisible && session.selectedExternalSubtitleID == sub.id
        trackRow(
          title: sub.title,
          badge: usedAsPrimary ? L10n.t("Primary Subtitle") : sub.languageCode?.uppercased(),
          isSelected: session.isSubtitleVisible && session.selectedSecondaryExternalSubtitleID == sub.id,
          isDisabled: usedAsPrimary,
          action: {
            Task { await session.selectSecondaryExternalSubtitle(sub) }
          }
        )
      }
    }

    if !session.localSubtitles.isEmpty {
      sectionHeader(L10n.t("Local Subtitles"))
      ForEach(session.localSubtitles) { sub in
        let usedAsPrimary = session.isSubtitleVisible && session.selectedExternalSubtitleID == sub.id
        trackRow(
          title: sub.title,
          badge: usedAsPrimary ? L10n.t("Primary Subtitle") : sub.format.uppercased(),
          isSelected: session.isSubtitleVisible && session.selectedSecondaryExternalSubtitleID == sub.id,
          isDisabled: usedAsPrimary,
          action: {
            Task { await session.selectSecondaryExternalSubtitle(sub) }
          }
        )
      }
    }
  }

  private var timingBar: some View {
    HStack(spacing: 8) {
      Text(L10n.t("Subtitle Timing"))
        .font(.system(size: 11.5, weight: .medium, design: TheaterTheme.fontDesign))
        .foregroundStyle(.white.opacity(0.75))

      Spacer(minLength: 4)

      Button {
        session.adjustSubtitleOffset(by: -0.1)
      } label: {
        Text("-0.1s")
          .font(.system(size: 11, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
          .foregroundStyle(.white)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Color.white.opacity(0.12), in: Capsule())
      }
      .buttonStyle(.plain)

      Text(String(format: "%+.1fs", session.subtitleOffsetSeconds))
        .font(.system(size: 11, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
        .foregroundStyle(abs(session.subtitleOffsetSeconds) >= 0.05 ? theaterAccent : .white.opacity(0.75))
        .frame(minWidth: 42)

      Button {
        session.adjustSubtitleOffset(by: 0.1)
      } label: {
        Text("+0.1s")
          .font(.system(size: 11, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
          .foregroundStyle(.white)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Color.white.opacity(0.12), in: Capsule())
      }
      .buttonStyle(.plain)

      if abs(session.subtitleOffsetSeconds) >= 0.05 {
        Button {
          session.resetSubtitleOffset()
        } label: {
          Image(systemName: "arrow.counterclockwise")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 22, height: 22)
            .background(Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .help(L10n.t("Reset"))
      }
    }
  }

  private var footerActions: some View {
    HStack(spacing: 8) {
      Button {
        onImportSubtitle()
      } label: {
        Label(L10n.t("Load External Subtitle…"), systemImage: "doc.badge.plus")
          .font(.system(size: 11.5, weight: .semibold, design: TheaterTheme.fontDesign))
          .foregroundStyle(.white)
          .lineLimit(1)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 7)
          .padding(.horizontal, 8)
          .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
      .buttonStyle(.plain)

      Button {
        onOpenAppearance()
      } label: {
        Label(L10n.t("Subtitle Appearance"), systemImage: "textformat.size")
          .font(.system(size: 11.5, weight: .semibold, design: TheaterTheme.fontDesign))
          .foregroundStyle(.white)
          .lineLimit(1)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 7)
          .padding(.horizontal, 8)
          .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
      .buttonStyle(.plain)
    }
  }

  private func sectionHeader(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 10.5, weight: .bold, design: TheaterTheme.fontDesign))
      .foregroundStyle(.white.opacity(0.5))
      .textCase(.uppercase)
      .padding(.horizontal, 4)
      .padding(.top, 4)
  }

  private func trackRow(
    title: String,
    badge: String? = nil,
    isSelected: Bool,
    isDisabled: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(isSelected ? theaterAccent : .white.opacity(isDisabled ? 0.18 : 0.35))

        Text(title)
          .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium, design: TheaterTheme.fontDesign))
          .foregroundStyle(.white.opacity(isDisabled ? 0.42 : (isSelected ? 1.0 : 0.88)))
          .lineLimit(2)
          .multilineTextAlignment(.leading)

        Spacer(minLength: 6)

        if let badge, !badge.isEmpty {
          Text(badge)
            .font(.system(size: 9.5, weight: .bold, design: TheaterTheme.fontDesign))
            .foregroundStyle(isSelected ? theaterAccent : .white.opacity(isDisabled ? 0.45 : 0.62))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
              Capsule()
                .fill(isSelected ? theaterAccent.opacity(0.2) : Color.white.opacity(0.08))
            )
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(isSelected ? theaterAccent.opacity(0.18) : Color.white.opacity(0.04))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(isSelected ? theaterAccent.opacity(0.55) : .clear, lineWidth: 0.9)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(isDisabled)
  }

  private var primarySubtitleDisplayName: String? {
    guard session.isSubtitleVisible else { return nil }
    if let id = session.selectedEmbeddedSubtitleTrackID,
       let track = session.embeddedSubtitleTracks.first(where: { $0.id == id })
    {
      return track.title
    }
    if let id = session.selectedExternalSubtitleID,
       let option = session.externalSubtitles.first(where: { $0.id == id })
    {
      return option.title
    }
    return nil
  }
}
