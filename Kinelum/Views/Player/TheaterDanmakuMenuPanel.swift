import SwiftUI

/// 播放器内三标签玻璃态弹幕面板（对齐 TheaterSubtitleMenuPanel 视觉风格）
struct TheaterDanmakuMenuPanel: View {
  enum Tab: Hashable {
    case match
    case style
    case filter
  }

  @Environment(\.theaterAccent) private var theaterAccent
  let session: TheaterPlaybackSession
  @Bindable var store: DanmakuAppearanceStore
  @Binding var isTextInputFocused: Bool
  let isNarrowPortrait: Bool
  let isLandscapePhone: Bool
  let chromeHorizontalPadding: CGFloat
  let chromeTopPadding: CGFloat
  let chromeBottomPadding: CGFloat
  let onClose: () -> Void

  @State private var selectedTab: Tab = .match
  @State private var searchQuery: String = ""
  @State private var blockedKeywordDraft: String = ""
  @FocusState private var focusedField: InputField?

  private enum InputField: Hashable {
    case search
    case blockedKeyword
  }

  private var danmaku: DanmakuSessionController {
    session.danmaku
  }

  private var statusSummaryText: String {
    if !danmaku.isEnabled {
      return L10n.t("Off")
    }
    switch danmaku.loadState {
    case .idle:
      return L10n.t("Ready")
    case .loading:
      return L10n.t("Matching...")
    case let .loaded(count, _):
      return L10n.format("%lld comments", count)
    case .unmatched:
      return L10n.t("Unmatched")
    case let .unavailable(msg), let .failed(msg):
      return msg
    }
  }

  var body: some View {
    let card = VStack(alignment: .leading, spacing: 10) {
      header
      tabSwitcher

      Divider()
        .overlay(Color.white.opacity(0.14))

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 10) {
          switch selectedTab {
          case .match:
            matchTabContent
          case .style:
            styleTabContent
          case .filter:
            filterTabContent
          }
        }
        .padding(.bottom, 2)
      }
      .frame(maxHeight: isLandscapePhone ? 185 : 320)
    }
    .padding(14)
    .frame(width: isNarrowPortrait ? 314 : 346, alignment: .leading)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.60))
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
    .onChange(of: focusedField) { _, field in
      isTextInputFocused = (field != nil)
    }
    .onDisappear {
      isTextInputFocused = false
    }
    .onAppear {
      if searchQuery.isEmpty {
        searchQuery = session.launchRequest.media.title
      }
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

  // MARK: - Header & Tabs

  private var header: some View {
    HStack(spacing: 8) {
      Image(systemName: danmaku.isEnabled ? "text.bubble.fill" : "text.bubble")
        .font(.system(size: 13.5, weight: .semibold))
        .foregroundStyle(danmaku.isEnabled ? theaterAccent : .white.opacity(0.85))

      VStack(alignment: .leading, spacing: 1) {
        Text(L10n.t("Danmaku"))
          .font(.system(size: 13.5, weight: .bold, design: TheaterTheme.fontDesign))
          .foregroundStyle(.white)
        Text(statusSummaryText)
          .font(.system(size: 10.5, weight: .medium, design: TheaterTheme.fontDesign).monospacedDigit())
          .foregroundStyle(.white.opacity(0.65))
          .lineLimit(1)
      }

      Spacer(minLength: 6)

      Toggle(
        "",
        isOn: Binding(
          get: { danmaku.isEnabled },
          set: { danmaku.setEnabled($0) }
        )
      )
      .labelsHidden()
      .toggleStyle(.switch)
      .controlSize(.small)
      .tint(theaterAccent)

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
    HStack(spacing: 4) {
      tabChip(.match, title: L10n.t("Match"))
      tabChip(.style, title: L10n.t("Style"))
      tabChip(.filter, title: L10n.t("Filter"))
    }
    .padding(3)
    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  private func tabChip(_ tab: Tab, title: String) -> some View {
    let active = selectedTab == tab
    return Button {
      withAnimation(.easeOut(duration: 0.14)) {
        selectedTab = tab
      }
    } label: {
      Text(title)
        .font(.system(size: 11.5, weight: active ? .bold : .medium, design: TheaterTheme.fontDesign))
        .foregroundStyle(active ? .white : .white.opacity(0.68))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background {
          if active {
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
              .fill(Color.white.opacity(0.16))
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  // MARK: - Tab 1: Match & Search

  @ViewBuilder
  private var matchTabContent: some View {
    if let binding = danmaku.currentBinding {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(binding.animeTitle)
              .font(.system(size: 12, weight: .semibold, design: TheaterTheme.fontDesign))
              .foregroundStyle(.white)
              .lineLimit(1)
            if let epTitle = binding.episodeTitle, !epTitle.isEmpty {
              Text(epTitle)
                .font(.system(size: 11, design: TheaterTheme.fontDesign))
                .foregroundStyle(.white.opacity(0.70))
                .lineLimit(1)
            }
          }
          Spacer(minLength: 4)
          if let tag = binding.sourceTag, !tag.isEmpty {
            Text(tag.uppercased())
              .font(.system(size: 9.5, weight: .bold))
              .foregroundStyle(theaterAccent)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(theaterAccent.opacity(0.18), in: Capsule())
          }
        }

        if let diff = danmaku.durationMismatchSeconds(videoDuration: session.duration) {
          HStack(spacing: 6) {
            Image(systemName: "clock.badge.exclamationmark")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(TheaterTheme.hdrAmber)
            Text(
              diff > 0
                ? L10n.format("Danmaku is %llds longer", diff)
                : L10n.format("Danmaku is %llds shorter", abs(diff))
            )
            .font(.system(size: 10.5))
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
            Spacer(minLength: 4)
            Button(L10n.t("Apply")) {
              danmaku.setTimeOffset(Double(diff))
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(theaterAccent)
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 5)
          .background(TheaterTheme.hdrAmber.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }

        HStack(spacing: 8) {
          Button {
            danmaku.rematchClearingBinding()
          } label: {
            Label(L10n.t("Rematch"), systemImage: "arrow.clockwise")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(.white.opacity(0.9))
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Color.white.opacity(0.12), in: Capsule())
          }
          .buttonStyle(.plain)
          Spacer()
        }
      }
      .padding(10)
      .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    if !danmaku.candidates.isEmpty {
      sectionHeader(L10n.t("Candidates"))
      ForEach(danmaku.candidates.prefix(5)) { candidate in
        let isSelected = danmaku.currentBinding?.episodeID == candidate.episodeID
        Button {
          Task { await danmaku.selectCandidate(candidate) }
        } label: {
          HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
              Text(candidate.animeTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
              Text(candidate.episodeTitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isSelected {
              Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theaterAccent)
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(
            isSelected ? theaterAccent.opacity(0.20) : Color.white.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }

    sectionHeader(L10n.t("Manual Search"))
    HStack(spacing: 6) {
      TextField(L10n.t("Search series or movie..."), text: $searchQuery)
        .textFieldStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .focused($focusedField, equals: .search)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onSubmit {
          Task { await danmaku.searchSeries(keyword: searchQuery) }
        }

      Button {
        Task { await danmaku.searchSeries(keyword: searchQuery) }
      } label: {
        Group {
          if danmaku.isSearching {
            ProgressView().controlSize(.mini).tint(.white)
          } else {
            Image(systemName: "magnifyingglass")
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(.white)
          }
        }
        .frame(width: 30, height: 30)
        .background(theaterAccent.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
      .buttonStyle(.plain)
      .disabled(danmaku.isSearching)
    }

    if let err = danmaku.searchErrorMessage {
      Text(err)
        .font(.system(size: 11))
        .foregroundStyle(.red.opacity(0.9))
    }

    if let detail = danmaku.selectedSearchSeriesDetail {
      HStack(spacing: 6) {
        Button {
          danmaku.selectedSearchSeriesDetail = nil
        } label: {
          Label(L10n.t("Back"), systemImage: "chevron.left")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(theaterAccent)
        }
        .buttonStyle(.plain)

        Text(detail.title)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(.white)
          .lineLimit(1)
      }
      .padding(.top, 2)

      ForEach(detail.episodes) { ep in
        let isSelected = danmaku.currentBinding?.episodeID == ep.episodeID
        Button {
          Task { await danmaku.selectManualEpisode(series: detail, episode: ep) }
        } label: {
          HStack(spacing: 8) {
            Text(ep.title)
              .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
              .foregroundStyle(.white)
              .lineLimit(1)
            Spacer(minLength: 4)
            if isSelected {
              Image(systemName: "checkmark")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(theaterAccent)
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(
            isSelected ? theaterAccent.opacity(0.20) : Color.white.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    } else {
      let displayList = danmaku.searchResults.isEmpty ? danmaku.searchSuggestions : danmaku.searchResults
      if !displayList.isEmpty {
        if danmaku.isLoadingSeriesDetail {
          ProgressView()
            .controlSize(.small)
            .tint(.white)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 6)
        }
        ForEach(displayList.prefix(12)) { series in
          Button {
            Task { await danmaku.loadSeriesDetail(animeID: series.animeID) }
          } label: {
            HStack(spacing: 8) {
              VStack(alignment: .leading, spacing: 1) {
                Text(series.title)
                  .font(.system(size: 11.5, weight: .semibold))
                  .foregroundStyle(.white)
                  .lineLimit(1)
                let meta = [series.typeDescription, series.sourceTag?.uppercased(), series.episodeCount.map { L10n.format("%lld eps", $0) }]
                  .compactMap { $0 }
                  .joined(separator: " · ")
                if !meta.isEmpty {
                  Text(meta)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                }
              }
              Spacer(minLength: 4)
              Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  // MARK: - Tab 2: Style & Timing

  private var styleTabContent: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        Text(L10n.t("Display Area"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.75))
        HStack(spacing: 6) {
          ForEach([25, 50, 75, 100], id: \.self) { percent in
            let active = store.configuration.displayAreaPercent == percent
            Button {
              store.configuration.displayAreaPercent = percent
            } label: {
              Text(percent == 100 ? L10n.t("Full") : "\(percent)%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(active ? .white : .white.opacity(0.75))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                  active ? theaterAccent.opacity(0.85) : Color.white.opacity(0.10),
                  in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }
            .buttonStyle(.plain)
          }
        }
      }

      sliderRow(
        title: L10n.t("Opacity"),
        valueText: "\(Int((store.configuration.opacity * 100).rounded()))%",
        value: $store.configuration.opacity,
        range: 0.20...1.00,
        step: 0.05
      )

      sliderRow(
        title: L10n.t("Font Size"),
        valueText: "\(Int(store.configuration.fontSizePoints.rounded())) pt",
        value: $store.configuration.fontSizePoints,
        range: 14...32,
        step: 1
      )

      sliderRow(
        title: L10n.t("Speed"),
        valueText: String(format: "%.1fx", store.configuration.speedMultiplier),
        value: $store.configuration.speedMultiplier,
        range: 0.5...2.0,
        step: 0.1
      )

      VStack(alignment: .leading, spacing: 6) {
        Text(L10n.t("Density Limit"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.75))
        HStack(spacing: 6) {
          ForEach([(20, "20"), (60, "60"), (120, "120"), (0, L10n.t("Unlimited"))], id: \.0) { value, label in
            let active = store.configuration.maxOnScreenCount == value
            Button {
              store.configuration.maxOnScreenCount = value
            } label: {
              Text(label)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(active ? .white : .white.opacity(0.75))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                  active ? theaterAccent.opacity(0.85) : Color.white.opacity(0.10),
                  in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }
            .buttonStyle(.plain)
          }
        }
      }

      Toggle(L10n.t("Allow Overlap"), isOn: $store.configuration.allowOverlap)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(theaterAccent)

      Divider()
        .overlay(Color.white.opacity(0.12))

      VStack(alignment: .leading, spacing: 6) {
        Text(L10n.t("Danmaku Timing"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.75))
        HStack(spacing: 6) {
          offsetButton("-1.0s") { danmaku.adjustTimeOffset(by: -1.0) }
          offsetButton("-0.5s") { danmaku.adjustTimeOffset(by: -0.5) }
          Button {
            danmaku.resetTimeOffset()
          } label: {
            let sign = danmaku.timeOffsetSeconds >= 0 ? "+" : ""
            Text("\(sign)\(String(format: "%.1f", danmaku.timeOffsetSeconds))s")
              .font(.system(size: 11, weight: .bold).monospacedDigit())
              .foregroundStyle(abs(danmaku.timeOffsetSeconds) < 0.01 ? .white.opacity(0.6) : theaterAccent)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 5)
              .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          }
          .buttonStyle(.plain)
          offsetButton("+0.5s") { danmaku.adjustTimeOffset(by: 0.5) }
          offsetButton("+1.0s") { danmaku.adjustTimeOffset(by: 1.0) }
        }
      }
    }
  }

  // MARK: - Tab 3: Filter

  private var filterTabContent: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        filterToggleChip(L10n.t("Scroll"), isOn: $store.configuration.showScroll)
        filterToggleChip(L10n.t("Top"), isOn: $store.configuration.showTop)
        filterToggleChip(L10n.t("Bottom"), isOn: $store.configuration.showBottom)
        filterToggleChip(L10n.t("Color"), isOn: $store.configuration.showColored)
      }

      Divider()
        .overlay(Color.white.opacity(0.12))

      sectionHeader(L10n.t("Blocked Keywords"))
      HStack(spacing: 6) {
        TextField(L10n.t("Keyword or /regex/"), text: $blockedKeywordDraft)
          .textFieldStyle(.plain)
          .font(.system(size: 12))
          .foregroundStyle(.white)
          .focused($focusedField, equals: .blockedKeyword)
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .onSubmit {
            commitBlockedKeyword()
          }

        Button {
          commitBlockedKeyword()
        } label: {
          Text(L10n.t("Add"))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(theaterAccent.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
      }

      if store.configuration.blockedKeywords.isEmpty {
        Text(L10n.t("No blocked keywords"))
          .font(.system(size: 11))
          .foregroundStyle(.white.opacity(0.55))
          .padding(.vertical, 4)
      } else {
        ForEach(store.configuration.blockedKeywords, id: \.self) { keyword in
          HStack(spacing: 8) {
            Text(keyword)
              .font(.system(size: 11.5))
              .foregroundStyle(.white.opacity(0.92))
              .lineLimit(1)
            Spacer(minLength: 4)
            Button {
              store.removeBlockedKeyword(keyword)
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
      }
    }
  }

  // MARK: - Helpers

  private func commitBlockedKeyword() {
    if store.addBlockedKeyword(blockedKeywordDraft) {
      blockedKeywordDraft = ""
    }
  }

  private func sectionHeader(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 10.5, weight: .semibold, design: TheaterTheme.fontDesign))
      .foregroundStyle(.white.opacity(0.55))
      .padding(.top, 2)
  }

  private func sliderRow(
    title: String,
    valueText: String,
    value: Binding<Double>,
    range: ClosedRange<Double>,
    step: Double
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title)
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.75))
        Spacer()
        Text(valueText)
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .foregroundStyle(.white.opacity(0.9))
      }
      Slider(value: value, in: range, step: step)
        .controlSize(.small)
        .tint(theaterAccent)
    }
  }

  private func offsetButton(_ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(label)
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private func filterToggleChip(_ title: String, isOn: Binding<Bool>) -> some View {
    Button {
      isOn.wrappedValue.toggle()
    } label: {
      Text(title)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(isOn.wrappedValue ? .white : .white.opacity(0.60))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
          isOn.wrappedValue ? theaterAccent.opacity(0.85) : Color.white.opacity(0.08),
          in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }
    .buttonStyle(.plain)
  }
}
