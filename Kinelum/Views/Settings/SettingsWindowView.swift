import KineModel
import SwiftUI
#if os(iOS)
import UIKit
#endif

enum SettingsCategory: String, CaseIterable, Identifiable {
  case appearance
  case language
  case playback
  case networkCache
  case about

  var id: String { rawValue }

  var title: String {
    switch self {
    case .appearance: L10n.t("Appearance")
    case .language: L10n.t("Language")
    case .playback: L10n.t("Playback")
    case .networkCache: L10n.t("Network & Cache")
    case .about: L10n.t("About")
    }
  }

  var systemImage: String {
    switch self {
    case .appearance: "circle.lefthalf.filled"
    case .language: "globe"
    case .playback: "play.circle"
    case .networkCache: "network"
    case .about: "info.circle"
    }
  }

  var iconTint: Color {
    switch self {
    case .appearance: TheaterTheme.textPrimary
    case .language: TheaterTheme.accentBlue
    case .playback: TheaterTheme.hdrAmber
    case .networkCache: TheaterTheme.successGreen
    case .about: TheaterTheme.cinemaGold
    }
  }
}

struct SettingsWindowView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent
  #if os(iOS)
  @Environment(\.openURL) private var openURL
  #endif
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.accentPreset) private var accentPresetRaw = TheaterSettingsDefaults.accentPreset
  @AppStorage(TheaterSettingsKey.customAccentHex) private var customAccentHex = TheaterSettingsDefaults.customAccentHex
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.autoPlayNextEpisode) private var autoPlayNextEpisode = TheaterSettingsDefaults.autoPlayNextEpisode
  #if os(macOS)
  @AppStorage(TheaterSettingsKey.clickToTogglePlayPause) private var clickToTogglePlayPause = TheaterSettingsDefaults.clickToTogglePlayPause
  #endif

  @State private var subtitleStore = SubtitleAppearanceStore.shared
  @State private var danmakuStore = DanmakuAppearanceStore.shared
  @State private var selectedCategory: SettingsCategory = .appearance
  @State private var relayHealthStatus: String?
  @State private var relayHealthOK = false
  @State private var isCheckingHealth = false
  @State private var cacheClearedNotice = false
  @State private var diskCacheSizeBytes: Int64?
  #if os(iOS)
  @State private var sourcesCount = 0
  @State private var enabledSourcesCount = 0
  #endif

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  #if os(macOS)
  private var selectedLanguage: AppLanguage {
    AppLanguage(rawValue: appLanguageRaw) ?? .system
  }
  #endif

  private var selectedAccentPreset: ThemeAccentPreset {
    ThemeAccentPreset(rawValue: accentPresetRaw) ?? .ocean
  }

  private var resolvedAccentRGB: AccentRGB {
    ThemeAccentPreset.resolvedRGB(presetRaw: accentPresetRaw, customHex: customAccentHex)
  }

  private var subtitleTextColorBinding: Binding<Color> {
    Binding(
      get: { subtitleStore.configuration.textColor },
      set: { newColor in
        subtitleStore.configuration.textColorHex = AccentRGB.from(color: newColor).hexString
      }
    )
  }

  private var subtitleBackgroundColorBinding: Binding<Color> {
    Binding(
      get: { subtitleStore.configuration.backgroundColor },
      set: { newColor in
        subtitleStore.configuration.backgroundColorHex = AccentRGB.from(color: newColor).hexString
      }
    )
  }

  private var customColorBinding: Binding<Color> {
    Binding(
      get: {
        (AccentRGB.parse(hex: customAccentHex) ?? resolvedAccentRGB).color
      },
      set: { newColor in
        let rgb = AccentRGB.from(color: newColor)
        customAccentHex = rgb.hexString
        accentPresetRaw = ThemeAccentPreset.custom.rawValue
      }
    )
  }

  var body: some View {
    let _ = appLanguageRaw

    #if os(macOS)
    macCalmSettingsWindow
      .frame(width: 600, height: 520)
    #else
    iosCategorizedSettings
    #endif
  }

  // MARK: - macOS Independent Sculpted Settings Window (⌘,)

  #if os(macOS)
  private var macCalmSettingsWindow: some View {
    VStack(spacing: 0) {
      // 顶部极简分段页签（告别手写双侧边栏套娃与五彩方块图标）
      HStack(spacing: 6) {
        ForEach(SettingsCategory.allCases) { category in
          let isSelected = selectedCategory == category
          Button {
            withAnimation(.easeOut(duration: 0.16)) {
              selectedCategory = category
            }
          } label: {
            Text(category.title)
              .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
              .foregroundStyle(isSelected ? TheaterTheme.textPrimary : TheaterTheme.textSecondary)
              .padding(.horizontal, 14)
              .padding(.vertical, 6.5)
              .background {
                if isSelected {
                  Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.white)
                    .overlay(
                      Capsule()
                        .strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.5)
                    )
                    .shadow(color: TheaterTheme.shadowColor.opacity(0.6), radius: 6, y: 2)
                }
              }
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)

      GalleryHairline()

      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          detailContent(for: selectedCategory)
        }
        .padding(24)
      }
    }
    .background(TheaterCanvasBackground())
    .navigationTitle(L10n.t("Settings"))
  }

  @ViewBuilder
  private func detailContent(for category: SettingsCategory) -> some View {
    switch category {
    case .appearance:
      macAppearanceSection
    case .language:
      macLanguageSection
    case .playback:
      macPlaybackSection
    case .networkCache:
      macNetworkCacheSection
    case .about:
      macAboutSection
    }
  }

  private var macAppearanceSection: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(spacing: 0) {
        macSettingRow(
          title: L10n.t("Theme Mode"),
          subtitle: L10n.t("Choose how Kinelum looks. Auto follows your system appearance.")
        ) {
          HStack(spacing: 14) {
            ForEach(AppearanceMode.allCases) { mode in
              GalleryTextTabButton(
                title: mode.displayName,
                isActive: appearanceMode == mode
              ) {
                appearanceModeRaw = mode.rawValue
                TheaterAppearanceController.apply(mode)
              }
            }
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Accent Color"),
          subtitle: selectedAccentPreset == .custom ? resolvedAccentRGB.hexString : selectedAccentPreset.displayName
        ) {
          HStack(spacing: 10) {
            ForEach(ThemeAccentPreset.builtInPresets) { preset in
              let isSelected = selectedAccentPreset == preset
              let color = preset.defaultRGB.color
              Button {
                accentPresetRaw = preset.rawValue
              } label: {
                Circle()
                  .fill(color)
                  .frame(width: 16, height: 16)
                  .padding(2.5)
                  .overlay(
                    Circle()
                      .strokeBorder(isSelected ? color : .clear, lineWidth: 1.5)
                  )
              }
              .buttonStyle(.plain)
              .help(preset.displayName)
            }

            ColorPicker("", selection: customColorBinding, supportsOpacity: false)
              .labelsHidden()
              .help(L10n.t("Custom Color"))
          }
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)
    }
  }

  private var macLanguageSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(spacing: 0) {
        macSettingRow(
          title: L10n.t("Current Effective Language"),
          subtitle: L10n.t("Changes take effect immediately across the interface and movie catalog.")
        ) {
          Text(L10n.currentLanguage.displayName)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(TheaterTheme.textPrimary)
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)

      VStack(spacing: 0) {
        macLanguageRow(.system)
        ForEach(AppLanguage.concreteLanguages) { lang in
          GalleryHairline().padding(.horizontal, 18)
          macLanguageRow(lang)
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)
    }
  }

  private func macLanguageRow(_ lang: AppLanguage) -> some View {
    let isSelected = selectedLanguage == lang
    return Button {
      appLanguageRaw = lang.rawValue
      L10n.syncSystemLanguagePreference(for: lang)
    } label: {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(lang.displayName)
            .font(.system(size: 13, weight: isSelected ? .medium : .regular))
            .foregroundStyle(TheaterTheme.textPrimary)
          if lang != .system {
            Text(lang.localizedName)
              .font(.system(size: 11.5))
              .foregroundStyle(TheaterTheme.textTertiary)
          } else {
            Text(L10n.t("Matches your system setting"))
              .font(.system(size: 11.5))
              .foregroundStyle(TheaterTheme.textTertiary)
          }
        }
        Spacer()
        if isSelected {
          Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theaterAccent)
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 11)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var macPlaybackSection: some View {
    VStack(spacing: 16) {
      VStack(spacing: 0) {
        macSettingRow(title: L10n.t("Skip Step")) {
          HStack(spacing: 14) {
            ForEach([5.0, 10.0, 15.0, 30.0], id: \.self) { seconds in
              GalleryTextTabButton(
                title: skipStepLabel(for: seconds),
                isActive: abs(skipIntervalSeconds - seconds) < 0.1
              ) {
                skipIntervalSeconds = seconds
              }
            }
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Auto-Play Next Episode"),
          subtitle: L10n.t("Automatically count down and play the next episode near the end.")
        ) {
          Toggle("", isOn: $autoPlayNextEpisode)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(theaterAccent)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Click Video to Play/Pause"),
          subtitle: L10n.t("Toggle playback when clicking empty areas of the player window.")
        ) {
          Toggle("", isOn: $clickToTogglePlayPause)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(theaterAccent)
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)

      macSubtitleAppearanceSection

      macDanmakuSettingsSection
    }
  }

  private var macDanmakuSettingsSection: some View {
    VStack(spacing: 12) {
      HStack {
        Text(L10n.t("Danmaku"))
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(TheaterTheme.textPrimary)
        Spacer()
        if danmakuStore.configuration != .default {
          Button(L10n.t("Reset")) {
            withAnimation(.easeOut(duration: 0.16)) {
              danmakuStore.resetAppearanceToDefaults()
            }
          }
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(theaterAccent)
          .buttonStyle(.plain)
        }
      }

      VStack(spacing: 0) {
        macSettingRow(
          title: L10n.t("Enable Danmaku"),
          subtitle: L10n.t("Off by default. Remembers your last toggle across sessions.")
        ) {
          Toggle("", isOn: $danmakuStore.isEnabled)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(theaterAccent)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Display Area")
        ) {
          HStack(spacing: 12) {
            ForEach([25, 50, 75, 100], id: \.self) { percent in
              GalleryTextTabButton(
                title: percent == 100 ? L10n.t("Full") : "\(percent)%",
                isActive: danmakuStore.configuration.displayAreaPercent == percent
              ) {
                danmakuStore.configuration.displayAreaPercent = percent
              }
            }
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Opacity"),
          subtitle: "\(Int((danmakuStore.configuration.opacity * 100).rounded()))%"
        ) {
          Slider(value: $danmakuStore.configuration.opacity, in: 0.20...1.00, step: 0.05)
            .controlSize(.small)
            .tint(theaterAccent)
            .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Font Size"),
          subtitle: "\(Int(danmakuStore.configuration.fontSizePoints.rounded())) pt"
        ) {
          Slider(value: $danmakuStore.configuration.fontSizePoints, in: 14...32, step: 1)
            .controlSize(.small)
            .tint(theaterAccent)
            .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Speed"),
          subtitle: String(format: "%.1fx", danmakuStore.configuration.speedMultiplier)
        ) {
          Slider(value: $danmakuStore.configuration.speedMultiplier, in: 0.5...2.0, step: 0.1)
            .controlSize(.small)
            .tint(theaterAccent)
            .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Density Limit")) {
          HStack(spacing: 12) {
            ForEach([(20, "20"), (60, "60"), (120, "120"), (0, L10n.t("Unlimited"))], id: \.0) { value, label in
              GalleryTextTabButton(
                title: label,
                isActive: danmakuStore.configuration.maxOnScreenCount == value
              ) {
                danmakuStore.configuration.maxOnScreenCount = value
              }
            }
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Allow Overlap")) {
          Toggle("", isOn: $danmakuStore.configuration.allowOverlap)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(theaterAccent)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Types & Color")) {
          HStack(spacing: 12) {
            GalleryTextTabButton(title: L10n.t("Scroll"), isActive: danmakuStore.configuration.showScroll) {
              danmakuStore.configuration.showScroll.toggle()
            }
            GalleryTextTabButton(title: L10n.t("Top"), isActive: danmakuStore.configuration.showTop) {
              danmakuStore.configuration.showTop.toggle()
            }
            GalleryTextTabButton(title: L10n.t("Bottom"), isActive: danmakuStore.configuration.showBottom) {
              danmakuStore.configuration.showBottom.toggle()
            }
            GalleryTextTabButton(title: L10n.t("Color"), isActive: danmakuStore.configuration.showColored) {
              danmakuStore.configuration.showColored.toggle()
            }
          }
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)
    }
  }

  private var macSubtitleAppearanceSection: some View {
    VStack(spacing: 16) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(L10n.t("Subtitle Appearance"))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(TheaterTheme.textPrimary)
          Spacer()
          if subtitleStore.configuration != .default {
            Button(L10n.t("Reset")) {
              withAnimation(.easeOut(duration: 0.16)) {
                subtitleStore.resetToDefaults()
              }
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true))
          }
        }
        SubtitleAppearancePreviewCard(style: subtitleStore.configuration, height: 112)
      }
      .padding(16)
      .gallerySculptedSurface(cornerRadius: 14)

      // 字体与文字样式
      VStack(spacing: 0) {
        macSettingRow(title: L10n.t("Font Family")) {
          Picker("", selection: $subtitleStore.configuration.fontFamily) {
            ForEach(SubtitleFontFamily.availableCases) { family in
              Text(family.displayName).tag(family)
            }
          }
          .labelsHidden()
          .frame(width: 170)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Font Size"),
          subtitle: "\(Int(subtitleStore.configuration.fontSizePoints.rounded())) pt"
        ) {
          VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 12) {
              ForEach(SubtitleFontSizeOption.allCases) { option in
                GalleryTextTabButton(
                  title: option.displayName,
                  isActive: subtitleStore.matchingFontSizePreset == option
                ) {
                  subtitleStore.applyFontSizePreset(option)
                }
              }
            }
            Slider(
              value: $subtitleStore.configuration.fontSizePoints,
              in: SubtitleStyleConfiguration.fontSizeRange,
              step: 1
            )
            .controlSize(.small)
            .tint(theaterAccent)
            .frame(width: 210)
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Font Weight")) {
          HStack(spacing: 12) {
            ForEach(SubtitleFontWeightOption.allCases) { weight in
              GalleryTextTabButton(
                title: weight.displayName,
                isActive: subtitleStore.configuration.fontWeight == weight
              ) {
                subtitleStore.configuration.fontWeight = weight
              }
            }
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Text Color")) {
          HStack(spacing: 10) {
            ForEach(SubtitleColorPreset.textPresets) { preset in
              let isSelected = subtitleStore.configuration.textColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
              Button {
                subtitleStore.configuration.textColorHex = preset.hex
              } label: {
                Circle()
                  .fill(preset.color)
                  .frame(width: 16, height: 16)
                  .padding(2.5)
                  .overlay(
                    Circle()
                      .strokeBorder(isSelected ? theaterAccent : TheaterTheme.borderStrong, lineWidth: isSelected ? 1.6 : 0.7)
                  )
              }
              .buttonStyle(.plain)
              .help(preset.displayName)
            }
            ColorPicker("", selection: subtitleTextColorBinding, supportsOpacity: false)
              .labelsHidden()
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Text Opacity"),
          subtitle: "\(Int((subtitleStore.configuration.textOpacity * 100).rounded()))%"
        ) {
          Slider(
            value: $subtitleStore.configuration.textOpacity,
            in: SubtitleStyleConfiguration.textOpacityRange,
            step: 0.05
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Edge Style")) {
          HStack(spacing: 12) {
            ForEach(SubtitleEdgeStyle.allCases) { edge in
              GalleryTextTabButton(
                title: edge.displayName,
                isActive: subtitleStore.configuration.edgeStyle == edge
              ) {
                subtitleStore.configuration.edgeStyle = edge
              }
            }
          }
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)

      // 背景
      VStack(spacing: 0) {
        macSettingRow(title: L10n.t("Background Color")) {
          HStack(spacing: 10) {
            ForEach(SubtitleColorPreset.backgroundPresets) { preset in
              let isSelected = subtitleStore.configuration.backgroundColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
              Button {
                subtitleStore.configuration.backgroundColorHex = preset.hex
              } label: {
                Circle()
                  .fill(preset.color)
                  .frame(width: 16, height: 16)
                  .padding(2.5)
                  .overlay(
                    Circle()
                      .strokeBorder(isSelected ? theaterAccent : TheaterTheme.borderStrong, lineWidth: isSelected ? 1.6 : 0.7)
                  )
              }
              .buttonStyle(.plain)
              .help(preset.displayName)
            }
            ColorPicker("", selection: subtitleBackgroundColorBinding, supportsOpacity: false)
              .labelsHidden()
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Subtitle Backdrop"),
          subtitle: "\(Int((subtitleStore.configuration.backgroundOpacity * 100).rounded()))%"
        ) {
          VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 12) {
              ForEach(
                [
                  (L10n.t("None"), 0.0),
                  (L10n.t("Light"), 0.35),
                  (L10n.t("Standard"), 0.62),
                  (L10n.t("Solid"), 0.88),
                ],
                id: \.1
              ) { label, opacity in
                GalleryTextTabButton(
                  title: label,
                  isActive: abs(subtitleStore.configuration.backgroundOpacity - opacity) < 0.03
                ) {
                  subtitleStore.configuration.backgroundOpacity = opacity
                }
              }
            }
            Slider(
              value: $subtitleStore.configuration.backgroundOpacity,
              in: SubtitleStyleConfiguration.backgroundOpacityRange,
              step: 0.02
            )
            .controlSize(.small)
            .tint(theaterAccent)
            .frame(width: 210)
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Corner Radius"),
          subtitle: "\(Int(subtitleStore.configuration.backgroundCornerRadius.rounded())) pt"
        ) {
          Slider(
            value: $subtitleStore.configuration.backgroundCornerRadius,
            in: SubtitleStyleConfiguration.cornerRadiusRange,
            step: 1
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Horizontal Padding"),
          subtitle: "\(Int(subtitleStore.configuration.paddingHorizontal.rounded())) pt"
        ) {
          Slider(
            value: $subtitleStore.configuration.paddingHorizontal,
            in: SubtitleStyleConfiguration.paddingHorizontalRange,
            step: 1
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Vertical Padding"),
          subtitle: "\(Int(subtitleStore.configuration.paddingVertical.rounded())) pt"
        ) {
          Slider(
            value: $subtitleStore.configuration.paddingVertical,
            in: SubtitleStyleConfiguration.paddingVerticalRange,
            step: 1
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)

      // 间距与位置
      VStack(spacing: 0) {
        macSettingRow(
          title: L10n.t("Letter Spacing"),
          subtitle: String(format: "%.1f pt", subtitleStore.configuration.letterSpacing)
        ) {
          Slider(
            value: $subtitleStore.configuration.letterSpacing,
            in: SubtitleStyleConfiguration.letterSpacingRange,
            step: 0.5
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Line Spacing"),
          subtitle: "\(Int(subtitleStore.configuration.lineSpacing.rounded())) pt"
        ) {
          Slider(
            value: $subtitleStore.configuration.lineSpacing,
            in: SubtitleStyleConfiguration.lineSpacingRange,
            step: 1
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Cue Spacing"),
          subtitle: "\(Int(subtitleStore.configuration.cueSpacing.rounded())) pt"
        ) {
          Slider(
            value: $subtitleStore.configuration.cueSpacing,
            in: SubtitleStyleConfiguration.cueSpacingRange,
            step: 1
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Bottom Offset"),
          subtitle: "\(Int(subtitleStore.configuration.bottomOffsetPercent.rounded()))%"
        ) {
          Slider(
            value: $subtitleStore.configuration.bottomOffsetPercent,
            in: SubtitleStyleConfiguration.bottomOffsetPercentRange,
            step: 1
          )
          .controlSize(.small)
          .tint(theaterAccent)
          .frame(width: 180)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Alignment")) {
          HStack(spacing: 12) {
            ForEach(SubtitleHorizontalAlignment.allCases) { alignment in
              GalleryTextTabButton(
                title: alignment.displayName,
                isActive: subtitleStore.configuration.horizontalAlignment == alignment
              ) {
                subtitleStore.configuration.horizontalAlignment = alignment
              }
            }
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Override Embedded Styles"),
          subtitle: L10n.t("Apply custom style to formatted ASS/SSA subtitles in MPV.")
        ) {
          Toggle("", isOn: $subtitleStore.configuration.overrideEmbeddedStyles)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(theaterAccent)
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)
    }
  }

  private var macNetworkCacheSection: some View {
    VStack(spacing: 16) {
      VStack(spacing: 0) {
        macSettingRow(title: L10n.t("Endpoint")) {
          Text(container.relayConfiguration.baseURL.absoluteString)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(TheaterTheme.textSecondary)
            .textSelection(.enabled)
            .lineLimit(1)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Key ID")) {
          Text(container.relayConfiguration.signingKeyID)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(TheaterTheme.textSecondary)
            .textSelection(.enabled)
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Signing Secret")) {
          HStack(spacing: 8) {
            Circle()
              .fill(container.relayConfiguration.isConfigured ? TheaterTheme.successGreen : TheaterTheme.hdrAmber)
              .frame(width: 6, height: 6)
            Text(container.relayConfiguration.isConfigured ? L10n.t("Configured") : L10n.t("Missing"))
              .font(.system(size: 12.5))
              .foregroundStyle(TheaterTheme.textSecondary)
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Catalog Relay")) {
          HStack(spacing: 10) {
            if let relayHealthStatus {
              Text(relayHealthStatus)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(relayHealthOK ? TheaterTheme.successGreen : .red)
                .textSelection(.enabled)
            }

            Button(L10n.t("Check Relay Health")) {
              Task { await checkRelayHealth() }
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true))
            .disabled(isCheckingHealth)
          }
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)

      VStack(spacing: 0) {
        macSettingRow(
          title: L10n.t("Disk Cache Usage"),
          subtitle: L10n.t("Posters and catalog JSON cached locally on disk (auto-managed up to 2 GB LRU).")
        ) {
          HStack(spacing: 12) {
            if cacheClearedNotice {
              Text(L10n.t("Cache cleared"))
                .font(.system(size: 12))
                .foregroundStyle(TheaterTheme.successGreen)
            } else {
              Text(diskCacheSizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(TheaterTheme.textSecondary)
            }

            Button(L10n.t("Clear Cache")) {
              Task {
                await container.clearAllDiskCaches()
                diskCacheSizeBytes = await container.totalDiskCacheBytes()
                cacheClearedNotice = true
              }
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true))
          }
        }
      }
      .gallerySculptedSurface(cornerRadius: 14)
      .task {
        diskCacheSizeBytes = await container.totalDiskCacheBytes()
      }
    }
  }

  private var macAboutSection: some View {
    VStack(spacing: 16) {
      VStack(spacing: 0) {
        HStack(spacing: 14) {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(TheaterTheme.surfacePlaceholder)
            .frame(width: 44, height: 44)
            .overlay(
              Image(systemName: "play.tv")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(TheaterTheme.textPrimary)
            )

          VStack(alignment: .leading, spacing: 2) {
            Text("Kinelum")
              .font(.system(size: 16, weight: .medium))
              .foregroundStyle(TheaterTheme.textPrimary)
            Text(appVersionString)
              .font(.system(size: 12).monospacedDigit())
              .foregroundStyle(TheaterTheme.textTertiary)
          }

          Spacer()
        }
        .padding(18)

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(
          title: L10n.t("Security & Privacy"),
          subtitle: L10n.t("Server credentials are encrypted locally with AES-256-GCM inside the app sandbox.")
        ) { EmptyView() }
      }
      .gallerySculptedSurface(cornerRadius: 14)

      VStack(alignment: .leading, spacing: 4) {
        Text(L10n.t("This product uses the TMDB API but is not endorsed or certified by TMDB."))
        Text(L10n.t("IMDb ratings data courtesy of IMDb (https://www.imdb.com/interfaces/), non-commercial use only."))
      }
      .font(.system(size: 11.5))
      .foregroundStyle(TheaterTheme.textTertiary)
      .padding(.horizontal, 4)
    }
  }

  private func macSettingRow<Control: View>(
    title: String,
    subtitle: String? = nil,
    @ViewBuilder control: () -> Control
  ) -> some View {
    HStack(alignment: .center, spacing: 16) {
      VStack(alignment: .leading, spacing: 2.5) {
        Text(title)
          .font(.system(size: 13, weight: .regular))
          .foregroundStyle(TheaterTheme.textPrimary)
        if let subtitle {
          Text(subtitle)
            .font(.system(size: 11.5))
            .foregroundStyle(TheaterTheme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 12)
      control()
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 13)
  }
  #endif

  // MARK: - iOS Categorized List Layout

  #if os(iOS)
  private var iosCategorizedSettings: some View {
    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(spacing: 12) {
          NavigationLink(value: CatalogRoute.sources) {
            iosCategoryRow(
              title: L10n.t("Sources"),
              subtitle: iosSourcesSummary,
              systemImage: "server.rack",
              iconTint: theaterAccent
            )
          }
          .buttonStyle(.plain)

          ForEach(SettingsCategory.allCases) { category in
            if category == .language {
              Button {
                openIOSSystemSettings()
              } label: {
                iosCategoryRow(
                  title: category.title,
                  subtitle: summaryValue(for: category),
                  systemImage: category.systemImage,
                  iconTint: category.iconTint,
                  trailingImage: "arrow.up.forward"
                )
              }
              .buttonStyle(.plain)
            } else {
              NavigationLink {
                ZStack {
                  TheaterCanvasBackground()
                  ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                      iosDetailContent(for: category)
                    }
                    .padding(16)
                  }
                }
                .navigationTitle(category.title)
                .navigationBarTitleDisplayMode(.inline)
                .hidesBottomBarWhenPushed()
              } label: {
                iosCategoryRow(
                  title: category.title,
                  subtitle: summaryValue(for: category),
                  systemImage: category.systemImage,
                  iconTint: category.iconTint
                )
              }
              .buttonStyle(.plain)
            }
          }
        }
        .padding(16)
      }
    }
    .navigationTitle(L10n.t("Settings"))
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      refreshIOSSourcesSummary()
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      refreshIOSSourcesSummary()
    }
    .onChange(of: container.watchDataRevision) { _, _ in
      refreshIOSSourcesSummary()
    }
  }

  private var iosSourcesSummary: String {
    guard sourcesCount > 0 else {
      return L10n.t("No source")
    }
    return L10n.format("%lld of %lld enabled", enabledSourcesCount, sourcesCount)
  }

  private func refreshIOSSourcesSummary() {
    let sources = (try? container.store.fetchSources()) ?? []
    sourcesCount = sources.count
    enabledSourcesCount = sources.filter(\.isEnabled).count
  }

  private func openIOSSystemSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    openURL(url)
  }

  private func iosCategoryRow(
    title: String,
    subtitle: String,
    systemImage: String,
    iconTint: Color,
    trailingImage: String = "chevron.right"
  ) -> some View {
    HStack(spacing: 14) {
      ZStack {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(iconTint.opacity(0.16))
          .frame(width: 38, height: 38)
        Image(systemName: systemImage)
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(iconTint)
      }

      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.system(size: 15.5, weight: .semibold, design: .rounded))
          .foregroundStyle(TheaterTheme.textPrimary)
        Text(subtitle)
          .font(.caption)
          .foregroundStyle(TheaterTheme.textSecondary)
      }

      Spacer()

      Image(systemName: trailingImage)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(TheaterTheme.textTertiary)
    }
    .padding(14)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
  }

  @ViewBuilder
  private func iosDetailContent(for category: SettingsCategory) -> some View {
    switch category {
    case .appearance:
      iosAppearanceSection
    case .language:
      EmptyView()
    case .playback:
      iosPlaybackSection
    case .networkCache:
      iosNetworkCacheSection
    case .about:
      iosAboutSection
    }
  }

  private var iosAppearanceSection: some View {
    VStack(spacing: 16) {
      iosSettingsCard(
        title: L10n.t("Theme Mode"),
        subtitle: L10n.t("Choose how Kinelum looks. Auto follows your system appearance.")
      ) {
        HStack(spacing: 10) {
          ForEach(AppearanceMode.allCases) { mode in
            let isSelected = appearanceMode == mode
            Button {
              appearanceModeRaw = mode.rawValue
              TheaterAppearanceController.apply(mode)
            } label: {
              Text(mode.displayName)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(isSelected ? .white : TheaterTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? theaterAccent : TheaterTheme.surfacePlaceholder)
                )
            }
            .buttonStyle(.plain)
          }
        }
      }

      iosSettingsCard(
        title: L10n.t("Accent Color"),
        subtitle: L10n.t("Pick a built-in accent color or customize your own from the palette.")
      ) {
        VStack(alignment: .leading, spacing: 14) {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(ThemeAccentPreset.builtInPresets) { preset in
              let isSelected = selectedAccentPreset == preset
              let rgb = preset.defaultRGB
              Button {
                accentPresetRaw = preset.rawValue
              } label: {
                VStack(spacing: 6) {
                  Circle()
                    .fill(rgb.color)
                    .frame(width: 30, height: 30)
                    .overlay(
                      Circle().strokeBorder(isSelected ? rgb.color : .clear, lineWidth: 2).padding(-3)
                    )
                  Text(preset.displayName)
                    .font(.caption2)
                    .foregroundStyle(TheaterTheme.textSecondary)
                    .lineLimit(1)
                }
                .padding(.vertical, 6)
              }
              .buttonStyle(.plain)
            }
          }

          HStack {
            Text(L10n.t("Custom Color"))
              .font(.callout.weight(.medium))
            Spacer()
            ColorPicker("", selection: customColorBinding, supportsOpacity: false)
              .labelsHidden()
          }
        }
      }
    }
  }

  private var iosPlaybackSection: some View {
    VStack(spacing: 16) {
      iosSettingsCard(
        title: L10n.t("Playback Controls"),
        subtitle: L10n.t("Configure seek step intervals and episode auto-play behavior.")
      ) {
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 8) {
            ForEach([5.0, 10.0, 15.0, 30.0], id: \.self) { seconds in
              let active = abs(skipIntervalSeconds - seconds) < 0.1
              Button {
                skipIntervalSeconds = seconds
              } label: {
                Text(skipStepLabel(for: seconds))
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 7)
                  .background(Capsule().fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder))
              }
              .buttonStyle(.plain)
            }
          }

          Toggle(L10n.t("Auto-Play Next Episode"), isOn: $autoPlayNextEpisode)
            .tint(theaterAccent)
        }
      }

      iosSettingsCard(
        title: L10n.t("Danmaku"),
        subtitle: L10n.t("Off by default. Remembers your last toggle across sessions.")
      ) {
        VStack(alignment: .leading, spacing: 14) {
          Toggle(L10n.t("Enable Danmaku"), isOn: $danmakuStore.isEnabled)
            .tint(theaterAccent)

          iosSliderRow(
            title: L10n.t("Opacity"),
            valueText: "\(Int((danmakuStore.configuration.opacity * 100).rounded()))%",
            value: $danmakuStore.configuration.opacity,
            range: 0.20...1.00,
            step: 0.05
          )

          iosSliderRow(
            title: L10n.t("Font Size"),
            valueText: "\(Int(danmakuStore.configuration.fontSizePoints.rounded())) pt",
            value: $danmakuStore.configuration.fontSizePoints,
            range: 14...32,
            step: 1
          )

          iosSliderRow(
            title: L10n.t("Speed"),
            valueText: String(format: "%.1fx", danmakuStore.configuration.speedMultiplier),
            value: $danmakuStore.configuration.speedMultiplier,
            range: 0.5...2.0,
            step: 0.1
          )

          HStack(spacing: 8) {
            ForEach([25, 50, 75, 100], id: \.self) { percent in
              let active = danmakuStore.configuration.displayAreaPercent == percent
              Button {
                danmakuStore.configuration.displayAreaPercent = percent
              } label: {
                Text(percent == 100 ? L10n.t("Full") : "\(percent)%")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 6)
                  .background(Capsule().fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder))
              }
              .buttonStyle(.plain)
            }
          }

          Toggle(L10n.t("Allow Overlap"), isOn: $danmakuStore.configuration.allowOverlap)
            .tint(theaterAccent)

          HStack(spacing: 8) {
            iosFilterChip(L10n.t("Scroll"), isOn: $danmakuStore.configuration.showScroll)
            iosFilterChip(L10n.t("Top"), isOn: $danmakuStore.configuration.showTop)
            iosFilterChip(L10n.t("Bottom"), isOn: $danmakuStore.configuration.showBottom)
            iosFilterChip(L10n.t("Color"), isOn: $danmakuStore.configuration.showColored)
          }

          if danmakuStore.configuration != .default {
            Button(L10n.t("Reset")) {
              danmakuStore.resetAppearanceToDefaults()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(theaterAccent)
          }
        }
      }

      iosSettingsCard(
        title: L10n.t("Subtitle Appearance"),
        subtitle: L10n.t("Customize text size and backdrop contrast for overlay subtitles.")
      ) {
        VStack(alignment: .leading, spacing: 14) {
          SubtitleAppearancePreviewCard(style: subtitleStore.configuration, height: 100)

          HStack {
            Text(L10n.t("Font Family"))
              .font(.subheadline.weight(.medium))
            Spacer()
            Picker("", selection: $subtitleStore.configuration.fontFamily) {
              ForEach(SubtitleFontFamily.availableCases) { family in
                Text(family.displayName).tag(family)
              }
            }
            .labelsHidden()
          }

          iosSliderRow(
            title: L10n.t("Font Size"),
            valueText: "\(Int(subtitleStore.configuration.fontSizePoints.rounded())) pt",
            value: $subtitleStore.configuration.fontSizePoints,
            range: SubtitleStyleConfiguration.fontSizeRange,
            step: 1
          )

          HStack(spacing: 8) {
            ForEach(SubtitleFontSizeOption.allCases) { option in
              let active = subtitleStore.matchingFontSizePreset == option
              Button {
                subtitleStore.applyFontSizePreset(option)
              } label: {
                Text(option.displayName)
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 6)
                  .background(Capsule().fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder))
              }
              .buttonStyle(.plain)
            }
          }

          HStack(spacing: 8) {
            ForEach(SubtitleFontWeightOption.allCases) { weight in
              let active = subtitleStore.configuration.fontWeight == weight
              Button {
                subtitleStore.configuration.fontWeight = weight
              } label: {
                Text(weight.displayName)
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 6)
                  .background(Capsule().fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder))
              }
              .buttonStyle(.plain)
            }
          }

          HStack {
            Text(L10n.t("Text Color"))
              .font(.subheadline.weight(.medium))
            Spacer()
            HStack(spacing: 8) {
              ForEach(SubtitleColorPreset.textPresets) { preset in
                let isSelected = subtitleStore.configuration.textColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                Button {
                  subtitleStore.configuration.textColorHex = preset.hex
                } label: {
                  Circle()
                    .fill(preset.color)
                    .frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(isSelected ? theaterAccent : TheaterTheme.borderStrong, lineWidth: isSelected ? 2 : 0.8))
                }
                .buttonStyle(.plain)
              }
              ColorPicker("", selection: subtitleTextColorBinding, supportsOpacity: false)
                .labelsHidden()
            }
          }

          iosSliderRow(
            title: L10n.t("Text Opacity"),
            valueText: "\(Int((subtitleStore.configuration.textOpacity * 100).rounded()))%",
            value: $subtitleStore.configuration.textOpacity,
            range: SubtitleStyleConfiguration.textOpacityRange,
            step: 0.05
          )

          HStack {
            Text(L10n.t("Edge Style"))
              .font(.subheadline.weight(.medium))
            Spacer()
            HStack(spacing: 6) {
              ForEach(SubtitleEdgeStyle.allCases) { edge in
                let active = subtitleStore.configuration.edgeStyle == edge
                Button {
                  subtitleStore.configuration.edgeStyle = edge
                } label: {
                  Text(edge.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder))
                }
                .buttonStyle(.plain)
              }
            }
          }

          Divider()

          HStack {
            Text(L10n.t("Background Color"))
              .font(.subheadline.weight(.medium))
            Spacer()
            HStack(spacing: 8) {
              ForEach(SubtitleColorPreset.backgroundPresets) { preset in
                let isSelected = subtitleStore.configuration.backgroundColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                Button {
                  subtitleStore.configuration.backgroundColorHex = preset.hex
                } label: {
                  Circle()
                    .fill(preset.color)
                    .frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(isSelected ? theaterAccent : TheaterTheme.borderStrong, lineWidth: isSelected ? 2 : 0.8))
                }
                .buttonStyle(.plain)
              }
              ColorPicker("", selection: subtitleBackgroundColorBinding, supportsOpacity: false)
                .labelsHidden()
            }
          }

          iosSliderRow(
            title: L10n.t("Backdrop Opacity"),
            valueText: "\(Int((subtitleStore.configuration.backgroundOpacity * 100).rounded()))%",
            value: $subtitleStore.configuration.backgroundOpacity,
            range: SubtitleStyleConfiguration.backgroundOpacityRange,
            step: 0.02
          )

          iosSliderRow(
            title: L10n.t("Corner Radius"),
            valueText: "\(Int(subtitleStore.configuration.backgroundCornerRadius.rounded())) pt",
            value: $subtitleStore.configuration.backgroundCornerRadius,
            range: SubtitleStyleConfiguration.cornerRadiusRange,
            step: 1
          )

          iosSliderRow(
            title: L10n.t("Horizontal Padding"),
            valueText: "\(Int(subtitleStore.configuration.paddingHorizontal.rounded())) pt",
            value: $subtitleStore.configuration.paddingHorizontal,
            range: SubtitleStyleConfiguration.paddingHorizontalRange,
            step: 1
          )

          iosSliderRow(
            title: L10n.t("Vertical Padding"),
            valueText: "\(Int(subtitleStore.configuration.paddingVertical.rounded())) pt",
            value: $subtitleStore.configuration.paddingVertical,
            range: SubtitleStyleConfiguration.paddingVerticalRange,
            step: 1
          )

          Divider()

          iosSliderRow(
            title: L10n.t("Letter Spacing"),
            valueText: String(format: "%.1f pt", subtitleStore.configuration.letterSpacing),
            value: $subtitleStore.configuration.letterSpacing,
            range: SubtitleStyleConfiguration.letterSpacingRange,
            step: 0.5
          )

          iosSliderRow(
            title: L10n.t("Line Spacing"),
            valueText: "\(Int(subtitleStore.configuration.lineSpacing.rounded())) pt",
            value: $subtitleStore.configuration.lineSpacing,
            range: SubtitleStyleConfiguration.lineSpacingRange,
            step: 1
          )

          iosSliderRow(
            title: L10n.t("Cue Spacing"),
            valueText: "\(Int(subtitleStore.configuration.cueSpacing.rounded())) pt",
            value: $subtitleStore.configuration.cueSpacing,
            range: SubtitleStyleConfiguration.cueSpacingRange,
            step: 1
          )

          iosSliderRow(
            title: L10n.t("Bottom Offset"),
            valueText: "\(Int(subtitleStore.configuration.bottomOffsetPercent.rounded()))%",
            value: $subtitleStore.configuration.bottomOffsetPercent,
            range: SubtitleStyleConfiguration.bottomOffsetPercentRange,
            step: 1
          )

          HStack {
            Text(L10n.t("Alignment"))
              .font(.subheadline.weight(.medium))
            Spacer()
            HStack(spacing: 6) {
              ForEach(SubtitleHorizontalAlignment.allCases) { alignment in
                let active = subtitleStore.configuration.horizontalAlignment == alignment
                Button {
                  subtitleStore.configuration.horizontalAlignment = alignment
                } label: {
                  Image(systemName: alignment.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                    .frame(width: 32, height: 28)
                    .background(
                      RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder)
                    )
                }
                .buttonStyle(.plain)
              }
            }
          }

          Toggle(L10n.t("Override Embedded Styles"), isOn: $subtitleStore.configuration.overrideEmbeddedStyles)
            .tint(theaterAccent)

          if subtitleStore.configuration != .default {
            Button(L10n.t("Reset")) {
              withAnimation(.easeOut(duration: 0.16)) {
                subtitleStore.resetToDefaults()
              }
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true))
          }
        }
      }
    }
  }

  private func iosSliderRow(
    title: String,
    valueText: String,
    value: Binding<Double>,
    range: ClosedRange<Double>,
    step: Double
  ) -> some View {
    VStack(spacing: 4) {
      HStack {
        Text(title)
          .font(.subheadline.weight(.medium))
        Spacer()
        Text(valueText)
          .font(.caption.weight(.semibold).monospacedDigit())
          .foregroundStyle(TheaterTheme.textSecondary)
      }
      Slider(value: value, in: range, step: step)
        .tint(theaterAccent)
    }
  }

  private var iosNetworkCacheSection: some View {
    VStack(spacing: 16) {
      iosSettingsCard(title: L10n.t("Catalog Relay"), subtitle: nil) {
        VStack(alignment: .leading, spacing: 10) {
          Text(container.relayConfiguration.baseURL.absoluteString)
            .font(.caption.monospaced())
            .foregroundStyle(TheaterTheme.textSecondary)
          Button(L10n.t("Check Relay Health")) {
            Task { await checkRelayHealth() }
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
          if let relayHealthStatus {
            Text(relayHealthStatus)
              .font(.caption)
              .foregroundStyle(relayHealthOK ? TheaterTheme.successGreen : .red)
          }
        }
      }

      iosSettingsCard(title: L10n.t("Catalog & Image Cache"), subtitle: nil) {
        HStack {
          Text(diskCacheSizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
            .font(.callout.monospacedDigit())
          Spacer()
          Button(L10n.t("Clear Cache")) {
            Task {
              await container.clearAllDiskCaches()
              diskCacheSizeBytes = await container.totalDiskCacheBytes()
              cacheClearedNotice = true
            }
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
        }
        .task {
          diskCacheSizeBytes = await container.totalDiskCacheBytes()
        }
      }
    }
  }

  private var iosAboutSection: some View {
    iosSettingsCard(title: "Kinelum", subtitle: appVersionString) {
      VStack(alignment: .leading, spacing: 6) {
        Text(L10n.t("This product uses the TMDB API but is not endorsed or certified by TMDB."))
        Text(L10n.t("IMDb ratings data courtesy of IMDb (https://www.imdb.com/interfaces/), non-commercial use only."))
      }
      .font(.caption)
      .foregroundStyle(TheaterTheme.textTertiary)
    }
  }

  private func iosFilterChip(_ title: String, isOn: Binding<Bool>) -> some View {
    Button {
      isOn.wrappedValue.toggle()
    } label: {
      Text(title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(isOn.wrappedValue ? .white : TheaterTheme.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(isOn.wrappedValue ? theaterAccent : TheaterTheme.surfacePlaceholder))
    }
    .buttonStyle(.plain)
  }

  private func iosSettingsCard<Content: View>(
    title: String,
    subtitle: String?,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.system(size: 16, weight: .bold, design: .rounded))
          .foregroundStyle(TheaterTheme.textPrimary)
        if let subtitle {
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(TheaterTheme.textSecondary)
        }
      }
      content()
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
  }
  #endif

  // MARK: - Helpers

  private func summaryValue(for category: SettingsCategory) -> String {
    switch category {
    case .appearance:
      "\(appearanceMode.displayName) · \(selectedAccentPreset.displayName)"
    case .language:
      L10n.currentLanguage.displayName
    case .playback:
      skipStepLabel(for: skipIntervalSeconds)
    case .networkCache:
      container.relayConfiguration.isConfigured ? L10n.t("Configured") : L10n.t("Missing")
    case .about:
      appVersionString
    }
  }

  private func skipStepLabel(for seconds: Double) -> String {
    switch Int(seconds.rounded()) {
    case 5: L10n.t("5 seconds")
    case 15: L10n.t("15 seconds")
    case 30: L10n.t("30 seconds")
    default: L10n.t("10 seconds")
    }
  }

  private var appVersionString: String {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    return "v\(version) (\(build))"
  }

  private func checkRelayHealth() async {
    isCheckingHealth = true
    relayHealthOK = false
    relayHealthStatus = L10n.t("Checking...")
    defer { isCheckingHealth = false }
    let start = Date.now
    do {
      let status = try await container.relayClient.checkHealthStatus()
      let ms = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
      relayHealthOK = true
      if let danmu = status.danmu {
        let danmuSummary = danmu.enabled
          ? L10n.format("Danmaku Ready (%lld)", danmu.upstreams)
          : L10n.t("Danmaku Off")
        relayHealthStatus = "OK · \(ms) ms · \(danmuSummary)"
      } else {
        relayHealthStatus = "OK · \(ms) ms"
      }
    } catch {
      relayHealthOK = false
      relayHealthStatus = L10n.format("Failed: %@", error.localizedDescription)
    }
  }
}
