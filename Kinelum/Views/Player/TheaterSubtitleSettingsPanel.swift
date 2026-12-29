import KineModel
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 模拟电影画幅的实时字幕样式预览卡片（供设置页与播放器内浮层复用）
struct SubtitleAppearancePreviewCard: View {
  let style: SubtitleStyleConfiguration
  var height: CGFloat = 112
  var compact: Bool = false

  var body: some View {
    ZStack {
      LinearGradient(
        colors: [
          Color(red: 0.14, green: 0.17, blue: 0.24),
          Color(red: 0.08, green: 0.09, blue: 0.13),
          Color(red: 0.04, green: 0.04, blue: 0.06),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      // 柔和的电影感暗角高光
      RadialGradient(
        colors: [
          Color(red: 0.36, green: 0.44, blue: 0.60).opacity(0.26),
          .clear,
        ],
        center: UnitPoint(x: 0.3, y: 0.25),
        startRadius: 6,
        endRadius: 210
      )

      GeometryReader { geo in
        let rawBottomPadding = geo.size.height * (style.bottomOffsetPercent / 100.0) * 0.45
        let maxBottomPadding = max(geo.size.height - (compact ? 44 : 56), 6)
        let bottomPadding = min(max(rawBottomPadding, 6), maxBottomPadding)
        let previewScale: CGFloat = {
          #if os(iOS)
          if UIDevice.current.userInterfaceIdiom == .phone {
            return compact ? 0.56 : 0.64
          }
          return compact ? 0.62 : 0.74
          #else
          return compact ? 0.66 : 0.78
          #endif
        }()

        VStack {
          Spacer(minLength: 0)
          VStack(
            alignment: style.horizontalAlignment.stackAlignment,
            spacing: style.cueSpacing * previewScale
          ) {
            TheaterPlayerOverlays.subtitleCueView(
              text: L10n.t("Subtitle preview sample text"),
              style: style,
              scaleFactor: previewScale
            )
            .lineLimit(2)
            .minimumScaleFactor(0.55)
          }
          .frame(maxWidth: .infinity, alignment: style.horizontalAlignment.frameAlignment)
          .padding(.horizontal, 14)
          .padding(.bottom, bottomPadding)
        }
      }
    }
    .frame(height: height)
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
    )
  }
}

/// 播放器内浮动的字幕样式自定义面板（毛玻璃影院风格，实时生效且不遮挡主画面）
struct TheaterSubtitleSettingsPanel: View {
  @Environment(\.theaterAccent) private var theaterAccent
  @Bindable var store: SubtitleAppearanceStore
  let session: TheaterPlaybackSession
  let isNarrowPortrait: Bool
  let isLandscapePhone: Bool
  let chromeHorizontalPadding: CGFloat
  let chromeTopPadding: CGFloat
  let chromeBottomPadding: CGFloat
  let onClose: () -> Void

  private var textColorBinding: Binding<Color> {
    Binding(
      get: { store.configuration.textColor },
      set: { newColor in
        store.configuration.textColorHex = AccentRGB.from(color: newColor).hexString
      }
    )
  }

  private var backgroundColorBinding: Binding<Color> {
    Binding(
      get: { store.configuration.backgroundColor },
      set: { newColor in
        store.configuration.backgroundColorHex = AccentRGB.from(color: newColor).hexString
      }
    )
  }

  var body: some View {
    let card = VStack(alignment: .leading, spacing: 10) {
      header

      SubtitleAppearancePreviewCard(
        style: store.configuration,
        height: isLandscapePhone ? 72 : 90,
        compact: true
      )

      Divider()
        .overlay(Color.white.opacity(0.14))

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 14) {
          fontSection
          panelDivider
          backgroundSection
          panelDivider
          spacingSection
          panelDivider
          positionSection
          panelDivider
          advancedSection
        }
        .padding(.bottom, 4)
      }
      .frame(maxHeight: isLandscapePhone ? 210 : 410)
    }
    .padding(14)
    .frame(width: isNarrowPortrait ? 306 : 332, alignment: .leading)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.56))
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
      HStack {
        Spacer(minLength: 0)
        card
      }
      Spacer(minLength: 0)
    }
    .padding(.trailing, chromeHorizontalPadding)
    .padding(.top, chromeTopPadding + 44)
    .padding(.bottom, chromeBottomPadding + 36)

    #if os(macOS)
    container.ignoresSafeArea(edges: .top)
    #else
    container
    #endif
  }

  private var header: some View {
    HStack(spacing: 8) {
      Image(systemName: "textformat.size")
        .font(.system(size: 13.5, weight: .semibold))
        .foregroundStyle(theaterAccent)

      Text(L10n.t("Subtitle Appearance"))
        .font(.system(size: 13.5, weight: .bold, design: TheaterTheme.fontDesign))
        .foregroundStyle(.white)

      Spacer(minLength: 8)

      if store.configuration != .default {
        Button {
          withAnimation(.easeOut(duration: 0.16)) {
            store.resetToDefaults()
          }
        } label: {
          Text(L10n.t("Reset"))
            .font(.system(size: 11, weight: .semibold, design: TheaterTheme.fontDesign))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
      }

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

  private var panelDivider: some View {
    Divider()
      .overlay(Color.white.opacity(0.1))
  }

  private var fontSection: some View {
    VStack(alignment: .leading, spacing: 9) {
      sectionLabel(L10n.t("Font"))

      HStack {
        Text(L10n.t("Font Family"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.75))
        Spacer()
        Menu {
          ForEach(SubtitleFontFamily.availableCases) { family in
            Button {
              store.configuration.fontFamily = family
            } label: {
              if store.configuration.fontFamily == family {
                Label(family.displayName, systemImage: "checkmark")
              } else {
                Text(family.displayName)
              }
            }
          }
        } label: {
          HStack(spacing: 4) {
            Text(store.configuration.fontFamily.displayName)
              .font(.system(size: 11.5, weight: .semibold))
              .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
              .font(.system(size: 9, weight: .bold))
              .foregroundStyle(.white.opacity(0.65))
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
      }

      sliderRow(
        title: L10n.t("Font Size"),
        valueText: "\(Int(store.configuration.fontSizePoints.rounded())) pt",
        value: $store.configuration.fontSizePoints,
        range: SubtitleStyleConfiguration.fontSizeRange,
        step: 1
      )

      HStack(spacing: 6) {
        ForEach(SubtitleFontSizeOption.allCases) { preset in
          let active = store.matchingFontSizePreset == preset
          chipButton(title: preset.displayName, isActive: active) {
            store.applyFontSizePreset(preset)
          }
        }
      }

      HStack(spacing: 6) {
        ForEach(SubtitleFontWeightOption.allCases) { weight in
          chipButton(
            title: weight.displayName,
            isActive: store.configuration.fontWeight == weight
          ) {
            store.configuration.fontWeight = weight
          }
        }
      }

      colorRow(
        title: L10n.t("Text Color"),
        presets: SubtitleColorPreset.textPresets,
        selectedHex: store.configuration.textColorHex,
        pickerBinding: textColorBinding
      ) { hex in
        store.configuration.textColorHex = hex
      }

      sliderRow(
        title: L10n.t("Text Opacity"),
        valueText: "\(Int((store.configuration.textOpacity * 100).rounded()))%",
        value: $store.configuration.textOpacity,
        range: SubtitleStyleConfiguration.textOpacityRange,
        step: 0.05
      )

      HStack {
        Text(L10n.t("Edge Style"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.75))
        Spacer()
        HStack(spacing: 6) {
          ForEach(SubtitleEdgeStyle.allCases) { edge in
            chipButton(
              title: edge.displayName,
              isActive: store.configuration.edgeStyle == edge
            ) {
              store.configuration.edgeStyle = edge
            }
          }
        }
      }
    }
  }

  private var backgroundSection: some View {
    VStack(alignment: .leading, spacing: 9) {
      sectionLabel(L10n.t("Background"))

      colorRow(
        title: L10n.t("Background Color"),
        presets: SubtitleColorPreset.backgroundPresets,
        selectedHex: store.configuration.backgroundColorHex,
        pickerBinding: backgroundColorBinding
      ) { hex in
        store.configuration.backgroundColorHex = hex
      }

      sliderRow(
        title: L10n.t("Backdrop Opacity"),
        valueText: "\(Int((store.configuration.backgroundOpacity * 100).rounded()))%",
        value: $store.configuration.backgroundOpacity,
        range: SubtitleStyleConfiguration.backgroundOpacityRange,
        step: 0.02
      )

      HStack(spacing: 6) {
        ForEach(
          [
            (L10n.t("None"), 0.0),
            (L10n.t("Light"), 0.35),
            (L10n.t("Standard"), 0.62),
            (L10n.t("Solid"), 0.88),
          ],
          id: \.1
        ) { label, opacity in
          chipButton(
            title: label,
            isActive: abs(store.configuration.backgroundOpacity - opacity) < 0.03
          ) {
            store.configuration.backgroundOpacity = opacity
          }
        }
      }

      sliderRow(
        title: L10n.t("Corner Radius"),
        valueText: "\(Int(store.configuration.backgroundCornerRadius.rounded())) pt",
        value: $store.configuration.backgroundCornerRadius,
        range: SubtitleStyleConfiguration.cornerRadiusRange,
        step: 1
      )

      sliderRow(
        title: L10n.t("Horizontal Padding"),
        valueText: "\(Int(store.configuration.paddingHorizontal.rounded())) pt",
        value: $store.configuration.paddingHorizontal,
        range: SubtitleStyleConfiguration.paddingHorizontalRange,
        step: 1
      )

      sliderRow(
        title: L10n.t("Vertical Padding"),
        valueText: "\(Int(store.configuration.paddingVertical.rounded())) pt",
        value: $store.configuration.paddingVertical,
        range: SubtitleStyleConfiguration.paddingVerticalRange,
        step: 1
      )
    }
  }

  private var spacingSection: some View {
    VStack(alignment: .leading, spacing: 9) {
      sectionLabel(L10n.t("Spacing"))

      sliderRow(
        title: L10n.t("Letter Spacing"),
        valueText: String(format: "%.1f pt", store.configuration.letterSpacing),
        value: $store.configuration.letterSpacing,
        range: SubtitleStyleConfiguration.letterSpacingRange,
        step: 0.5
      )

      sliderRow(
        title: L10n.t("Line Spacing"),
        valueText: "\(Int(store.configuration.lineSpacing.rounded())) pt",
        value: $store.configuration.lineSpacing,
        range: SubtitleStyleConfiguration.lineSpacingRange,
        step: 1
      )

      sliderRow(
        title: L10n.t("Cue Spacing"),
        valueText: "\(Int(store.configuration.cueSpacing.rounded())) pt",
        value: $store.configuration.cueSpacing,
        range: SubtitleStyleConfiguration.cueSpacingRange,
        step: 1
      )
    }
  }

  private var positionSection: some View {
    VStack(alignment: .leading, spacing: 9) {
      sectionLabel(L10n.t("Position"))

      sliderRow(
        title: L10n.t("Bottom Offset"),
        valueText: "\(Int(store.configuration.bottomOffsetPercent.rounded()))%",
        value: $store.configuration.bottomOffsetPercent,
        range: SubtitleStyleConfiguration.bottomOffsetPercentRange,
        step: 1
      )

      HStack {
        Text(L10n.t("Alignment"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.75))
        Spacer()
        HStack(spacing: 6) {
          ForEach(SubtitleHorizontalAlignment.allCases) { alignment in
            let active = store.configuration.horizontalAlignment == alignment
            Button {
              store.configuration.horizontalAlignment = alignment
            } label: {
              Image(systemName: alignment.systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(active ? .white : .white.opacity(0.72))
                .frame(width: 28, height: 22)
                .background(
                  RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? theaterAccent : Color.white.opacity(0.11))
                )
            }
            .buttonStyle(.plain)
            .help(alignment.displayName)
          }
        }
      }
    }
  }

  private var advancedSection: some View {
    Toggle(isOn: $store.configuration.overrideEmbeddedStyles) {
      VStack(alignment: .leading, spacing: 1.5) {
        Text(L10n.t("Override Embedded Styles"))
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.9))
        Text(L10n.t("Apply custom style to formatted ASS/SSA subtitles in MPV."))
          .font(.system(size: 10))
          .foregroundStyle(.white.opacity(0.55))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .toggleStyle(.switch)
    .controlSize(.mini)
    .tint(theaterAccent)
  }

  private func sectionLabel(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 11, weight: .bold, design: TheaterTheme.fontDesign))
      .foregroundStyle(.white.opacity(0.55))
      .textCase(.uppercase)
  }

  private func sliderRow(
    title: String,
    valueText: String,
    value: Binding<Double>,
    range: ClosedRange<Double>,
    step: Double
  ) -> some View {
    VStack(spacing: 3) {
      HStack {
        Text(title)
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.78))
        Spacer()
        Text(valueText)
          .font(.system(size: 11, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
          .foregroundStyle(.white.opacity(0.92))
      }
      Slider(value: value, in: range, step: step)
        .controlSize(.small)
        .tint(theaterAccent)
    }
  }

  private func chipButton(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 10.5, weight: .semibold, design: TheaterTheme.fontDesign))
        .foregroundStyle(isActive ? .white : .white.opacity(0.78))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4.5)
        .padding(.horizontal, 4)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isActive ? theaterAccent : Color.white.opacity(0.11))
        )
    }
    .buttonStyle(.plain)
  }

  private func colorRow(
    title: String,
    presets: [SubtitleColorPreset],
    selectedHex: String,
    pickerBinding: Binding<Color>,
    onSelectHex: @escaping (String) -> Void
  ) -> some View {
    HStack(spacing: 8) {
      Text(title)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.75))
      Spacer(minLength: 4)
      HStack(spacing: 6) {
        ForEach(presets) { preset in
          let isSelected = selectedHex.caseInsensitiveCompare(preset.hex) == .orderedSame
          Button {
            onSelectHex(preset.hex)
          } label: {
            Circle()
              .fill(preset.color)
              .frame(width: 15, height: 15)
              .padding(2)
              .overlay(
                Circle()
                  .strokeBorder(
                    isSelected ? theaterAccent : Color.white.opacity(0.32),
                    lineWidth: isSelected ? 1.6 : 0.7
                  )
              )
          }
          .buttonStyle(.plain)
          .help(preset.displayName)
        }
        ColorPicker("", selection: pickerBinding, supportsOpacity: false)
          .labelsHidden()
          .frame(width: 20, height: 20)
      }
    }
  }
}
