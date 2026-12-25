import SwiftUI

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
    case .appearance: "paintbrush.fill"
    case .language: "globe"
    case .playback: "play.circle.fill"
    case .networkCache: "network"
    case .about: "info.circle.fill"
    }
  }

  var iconTint: Color {
    switch self {
    case .appearance: TheaterTheme.dolbyPurple
    case .language: TheaterTheme.accentBlue
    case .playback: TheaterTheme.hdrAmber
    case .networkCache: TheaterTheme.successGreen
    case .about: TheaterTheme.cinemaGold
    }
  }
}

struct SettingsWindowView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.accentPreset) private var accentPresetRaw = TheaterSettingsDefaults.accentPreset
  @AppStorage(TheaterSettingsKey.customAccentHex) private var customAccentHex = TheaterSettingsDefaults.customAccentHex
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.autoPlayNextEpisode) private var autoPlayNextEpisode = TheaterSettingsDefaults.autoPlayNextEpisode
  @AppStorage(TheaterSettingsKey.subtitleFontSize) private var subtitleFontSizeRaw = TheaterSettingsDefaults.subtitleFontSize
  @AppStorage(TheaterSettingsKey.subtitleBackgroundOpacity) private var subtitleBackgroundOpacity = TheaterSettingsDefaults.subtitleBackgroundOpacity

  @State private var selectedCategory: SettingsCategory = .appearance
  @State private var relayHealthStatus: String?
  @State private var relayHealthOK = false
  @State private var isCheckingHealth = false
  @State private var cacheClearedNotice = false
  @State private var diskCacheSizeBytes: Int64?

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  private var selectedLanguage: AppLanguage {
    AppLanguage(rawValue: appLanguageRaw) ?? .system
  }

  private var selectedAccentPreset: ThemeAccentPreset {
    ThemeAccentPreset(rawValue: accentPresetRaw) ?? .ocean
  }

  private var resolvedAccentRGB: AccentRGB {
    ThemeAccentPreset.resolvedRGB(presetRaw: accentPresetRaw, customHex: customAccentHex)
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
    macCategorizedSettings
      .frame(minWidth: 720, minHeight: 500)
    #else
    iosCategorizedSettings
    #endif
  }

  // MARK: - macOS Categorized Two-Column Layout

  #if os(macOS)
  private var macCategorizedSettings: some View {
    HStack(spacing: 0) {
      // 左侧分类导航栏
      VStack(alignment: .leading, spacing: 6) {
        Text(L10n.t("Settings"))
          .font(.system(size: 18, weight: .bold, design: .rounded))
          .foregroundStyle(TheaterTheme.textPrimary)
          .padding(.horizontal, 12)
          .padding(.top, 18)
          .padding(.bottom, 10)

        ForEach(SettingsCategory.allCases) { category in
          let isSelected = selectedCategory == category
          Button {
            selectedCategory = category
          } label: {
            HStack(spacing: 10) {
              ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .fill(isSelected ? Color.white.opacity(0.22) : category.iconTint.opacity(0.16))
                  .frame(width: 26, height: 26)
                Image(systemName: category.systemImage)
                  .font(.system(size: 12.5, weight: .semibold))
                  .foregroundStyle(isSelected ? .white : category.iconTint)
              }

              VStack(alignment: .leading, spacing: 1) {
                Text(category.title)
                  .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                  .foregroundStyle(isSelected ? .white : TheaterTheme.textPrimary)
                Text(summaryValue(for: category))
                  .font(.system(size: 10.5))
                  .foregroundStyle(isSelected ? .white.opacity(0.8) : TheaterTheme.textTertiary)
                  .lineLimit(1)
              }

              Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? theaterAccent : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          }
          .buttonStyle(.plain)
        }

        Spacer()
      }
      .padding(.horizontal, 10)
      .frame(width: 218)
      .background(TheaterTheme.sidebarBackground)

      Rectangle()
        .fill(TheaterTheme.borderSubtle)
        .frame(width: 1)

      // 右侧详情内容区
      ZStack {
        TheaterCanvasBackground()

        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
              ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                  .fill(selectedCategory.iconTint.opacity(0.18))
                  .frame(width: 34, height: 34)
                Image(systemName: selectedCategory.systemImage)
                  .font(.system(size: 16, weight: .semibold))
                  .foregroundStyle(selectedCategory.iconTint)
              }
              Text(selectedCategory.title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
              Spacer()
            }

            detailContent(for: selectedCategory)
          }
          .padding(24)
        }
      }
    }
    .navigationTitle(L10n.t("Settings"))
  }
  #endif

  // MARK: - iOS Categorized List Layout

  #if os(iOS)
  private var iosCategorizedSettings: some View {
    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(spacing: 12) {
          ForEach(SettingsCategory.allCases) { category in
            NavigationLink {
              ZStack {
                TheaterCanvasBackground()
                ScrollView {
                  VStack(alignment: .leading, spacing: 20) {
                    detailContent(for: category)
                  }
                  .padding(16)
                }
              }
              .navigationTitle(category.title)
              .navigationBarTitleDisplayMode(.inline)
            } label: {
              HStack(spacing: 14) {
                ZStack {
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(category.iconTint.opacity(0.18))
                    .frame(width: 38, height: 38)
                  Image(systemName: category.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(category.iconTint)
                }

                VStack(alignment: .leading, spacing: 2) {
                  Text(category.title)
                    .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(TheaterTheme.textPrimary)
                  Text(summaryValue(for: category))
                    .font(.caption)
                    .foregroundStyle(TheaterTheme.textSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(TheaterTheme.textTertiary)
              }
              .padding(14)
              .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
              .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(16)
      }
    }
    .navigationTitle(L10n.t("Settings"))
    .navigationBarTitleDisplayMode(.inline)
  }
  #endif

  // MARK: - Category Detail Content

  @ViewBuilder
  private func detailContent(for category: SettingsCategory) -> some View {
    switch category {
    case .appearance:
      appearanceSection
    case .language:
      languageSection
    case .playback:
      playbackSection
    case .networkCache:
      networkCacheSection
    case .about:
      aboutSection
    }
  }

  private var appearanceSection: some View {
    VStack(spacing: 16) {
      settingsCard(
        title: L10n.t("Theme Mode"),
        subtitle: L10n.t("Choose how OlyTheater looks. Auto follows your system appearance.")
      ) {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        LazyVGrid(columns: columns, spacing: 12) {
          ForEach(AppearanceMode.allCases) { mode in
            let isSelected = appearanceMode == mode
            Button {
              appearanceModeRaw = mode.rawValue
              TheaterAppearanceController.apply(mode)
            } label: {
              VStack(spacing: 10) {
                appearancePreviewCard(for: mode)
                  .frame(height: 76)
                  .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                      .strokeBorder(isSelected ? theaterAccent : TheaterTheme.borderStrong, lineWidth: isSelected ? 2 : 0.8)
                  )

                VStack(spacing: 2) {
                  HStack(spacing: 5) {
                    Image(systemName: mode.systemImage)
                      .font(.system(size: 11.5, weight: .semibold))
                      .foregroundStyle(isSelected ? theaterAccent : TheaterTheme.textSecondary)
                    Text(mode.displayName)
                      .font(.system(size: 13.5, weight: .bold, design: .rounded))
                      .foregroundStyle(TheaterTheme.textPrimary)
                  }

                  Text(appearanceSubtitle(for: mode))
                    .font(.system(size: 10.5))
                    .foregroundStyle(TheaterTheme.textTertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                }
              }
              .padding(10)
              .frame(maxWidth: .infinity)
              .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                  .fill(isSelected ? theaterAccent.opacity(0.11) : TheaterTheme.surfaceCardHover.opacity(0.45))
                  .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                      .strokeBorder(isSelected ? theaterAccent.opacity(0.6) : TheaterTheme.borderSubtle, lineWidth: 1)
                  )
              )
            }
            .buttonStyle(.plain)
          }
        }
      }

      accentColorCard
    }
  }

  private var accentColorCard: some View {
    settingsCard(
      title: L10n.t("Accent Color"),
      subtitle: L10n.t("Pick a built-in accent color or customize your own from the palette.")
    ) {
      VStack(alignment: .leading, spacing: 16) {
        let columns: [GridItem] = {
          #if os(macOS)
          Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
          #else
          Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
          #endif
        }()

        LazyVGrid(columns: columns, spacing: 10) {
          ForEach(ThemeAccentPreset.builtInPresets) { preset in
            let isSelected = selectedAccentPreset == preset
            let rgb = preset.defaultRGB
            Button {
              accentPresetRaw = preset.rawValue
            } label: {
              VStack(spacing: 7) {
                ZStack {
                  Circle()
                    .fill(
                      LinearGradient(
                        colors: [rgb.color, rgb.color.opacity(0.76)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                      )
                    )
                    .frame(width: 34, height: 34)
                    .shadow(color: rgb.color.opacity(isSelected ? 0.48 : 0.20), radius: isSelected ? 8 : 3, y: 2)

                  if isSelected {
                    Image(systemName: "checkmark")
                      .font(.system(size: 13, weight: .bold))
                      .foregroundStyle(rgb.luminance > 0.65 ? Color.black.opacity(0.8) : .white)
                  }
                }
                .padding(3)
                .overlay(
                  Circle()
                    .strokeBorder(isSelected ? rgb.color : .clear, lineWidth: 2)
                )

                Text(preset.displayName)
                  .font(.system(size: 11.5, weight: isSelected ? .bold : .medium, design: .rounded))
                  .foregroundStyle(isSelected ? TheaterTheme.textPrimary : TheaterTheme.textSecondary)
                  .lineLimit(1)
              }
              .padding(.vertical, 8)
              .padding(.horizontal, 6)
              .frame(maxWidth: .infinity)
              .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .fill(isSelected ? rgb.color.opacity(0.11) : TheaterTheme.surfacePlaceholder)
                  .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                      .strokeBorder(isSelected ? rgb.color.opacity(0.55) : TheaterTheme.borderSubtle, lineWidth: 0.9)
                  )
              )
              .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
          }
        }

        Divider().overlay(TheaterTheme.borderSubtle)

        // 调色板自取主题色
        HStack(spacing: 12) {
          ZStack {
            Circle()
              .fill(
                AngularGradient(
                  colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                  center: .center
                )
              )
              .frame(width: 30, height: 30)
            Circle()
              .fill(resolvedAccentRGB.color)
              .frame(width: 18, height: 18)
              .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5))
          }

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(L10n.t("Custom Color"))
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
              if selectedAccentPreset == .custom {
                CinemaSpecBadge(text: resolvedAccentRGB.hexString, tint: theaterAccent)
              }
            }
            Text(L10n.t("Choose any color from the system color palette"))
              .font(.caption)
              .foregroundStyle(TheaterTheme.textSecondary)
          }

          Spacer()

          ColorPicker("", selection: customColorBinding, supportsOpacity: false)
            .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(selectedAccentPreset == .custom ? theaterAccent.opacity(0.11) : TheaterTheme.surfacePlaceholder)
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                  selectedAccentPreset == .custom ? theaterAccent.opacity(0.55) : TheaterTheme.borderSubtle,
                  lineWidth: 0.9
                )
            )
        )
      }
    }
  }

  @ViewBuilder
  private func appearancePreviewCard(for mode: AppearanceMode) -> some View {
    switch mode {
    case .auto:
      HStack(spacing: 0) {
        previewHalf(isDark: false)
        previewHalf(isDark: true)
      }
    case .light:
      previewHalf(isDark: false)
    case .dark:
      previewHalf(isDark: true)
    }
  }

  private func previewHalf(isDark: Bool) -> some View {
    let bg = isDark ? Color(red: 0.08, green: 0.09, blue: 0.14) : Color(red: 0.95, green: 0.96, blue: 0.99)
    let card = isDark ? Color.white.opacity(0.14) : Color.white
    let line = isDark ? Color.white.opacity(0.55) : Color.black.opacity(0.28)
    return ZStack(alignment: .topLeading) {
      bg
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 4) {
          Circle().fill(theaterAccent).frame(width: 6, height: 6)
          Capsule().fill(line).frame(width: 28, height: 4)
        }
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(card)
          .frame(height: 22)
        HStack(spacing: 5) {
          RoundedRectangle(cornerRadius: 3, style: .continuous).fill(card).frame(height: 18)
          RoundedRectangle(cornerRadius: 3, style: .continuous).fill(card).frame(height: 18)
        }
      }
      .padding(8)
    }
  }

  private var languageSection: some View {
    settingsCard(
      title: L10n.t("App Language"),
      subtitle: L10n.t("Changes take effect immediately across the interface and movie catalog.")
    ) {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text(L10n.t("Current Effective Language"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(TheaterTheme.textSecondary)
          Spacer()
          CinemaSpecBadge(
            text: L10n.currentLanguage.displayName,
            tint: theaterAccent
          )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(TheaterTheme.surfacePlaceholder, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        // 跟随系统选项
        languageRow(for: .system)

        Divider().overlay(TheaterTheme.borderSubtle)

        // 11 种语言网格 / 列表
        let columns: [GridItem] = {
          #if os(macOS)
          [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
          #else
          [GridItem(.flexible())]
          #endif
        }()
        LazyVGrid(columns: columns, spacing: 10) {
          ForEach(AppLanguage.concreteLanguages) { lang in
            languageRow(for: lang)
          }
        }
      }
    }
  }

  private func languageRow(for lang: AppLanguage) -> some View {
    let isSelected = selectedLanguage == lang
    return Button {
      appLanguageRaw = lang.rawValue
      L10n.syncSystemLanguagePreference(for: lang)
    } label: {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(lang.displayName)
            .font(.system(size: 13.5, weight: isSelected ? .bold : .semibold, design: .rounded))
            .foregroundStyle(TheaterTheme.textPrimary)
          if lang != .system {
            Text(lang.localizedName)
              .font(.caption2)
              .foregroundStyle(TheaterTheme.textTertiary)
          } else {
            Text(L10n.t("Matches your system setting"))
              .font(.caption2)
              .foregroundStyle(TheaterTheme.textTertiary)
          }
        }
        Spacer()
        if isSelected {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 16))
            .foregroundStyle(theaterAccent)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .fill(isSelected ? theaterAccent.opacity(0.12) : TheaterTheme.surfacePlaceholder)
          .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
              .strokeBorder(isSelected ? theaterAccent.opacity(0.55) : TheaterTheme.borderSubtle, lineWidth: 0.9)
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private var selectedSubtitleFontSize: SubtitleFontSizeOption {
    SubtitleFontSizeOption(rawValue: subtitleFontSizeRaw) ?? .medium
  }

  private var playbackSection: some View {
    VStack(spacing: 16) {
      settingsCard(
        title: L10n.t("Playback Controls"),
        subtitle: L10n.t("Configure seek step intervals and episode auto-play behavior.")
      ) {
        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("Skip Step"))
              .font(.system(size: 13.5, weight: .semibold, design: .rounded))
              .foregroundStyle(TheaterTheme.textPrimary)

            HStack(spacing: 8) {
              ForEach([5.0, 10.0, 15.0, 30.0], id: \.self) { seconds in
                let active = abs(skipIntervalSeconds - seconds) < 0.1
                Button {
                  skipIntervalSeconds = seconds
                } label: {
                  Text(skipStepLabel(for: seconds))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                      Capsule()
                        .fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder)
                        .overlay(
                          Capsule()
                            .strokeBorder(active ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                        )
                    )
                }
                .buttonStyle(.plain)
              }
            }
          }

          Divider().overlay(TheaterTheme.borderSubtle)

          Toggle(isOn: $autoPlayNextEpisode) {
            VStack(alignment: .leading, spacing: 2) {
              Text(L10n.t("Auto-Play Next Episode"))
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
              Text(L10n.t("Automatically count down and play the next episode near the end."))
                .font(.caption)
                .foregroundStyle(TheaterTheme.textSecondary)
            }
          }
          .tint(theaterAccent)
        }
      }

      settingsCard(
        title: L10n.t("Subtitle Appearance"),
        subtitle: L10n.t("Customize text size and backdrop contrast for overlay subtitles.")
      ) {
        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("Font Size"))
              .font(.system(size: 13.5, weight: .semibold, design: .rounded))
              .foregroundStyle(TheaterTheme.textPrimary)

            HStack(spacing: 8) {
              ForEach(SubtitleFontSizeOption.allCases) { option in
                let active = selectedSubtitleFontSize == option
                Button {
                  subtitleFontSizeRaw = option.rawValue
                } label: {
                  Text(option.displayName)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                      Capsule()
                        .fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder)
                        .overlay(
                          Capsule()
                            .strokeBorder(active ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                        )
                    )
                }
                .buttonStyle(.plain)
              }
            }
          }

          Divider().overlay(TheaterTheme.borderSubtle)

          VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("Subtitle Backdrop"))
              .font(.system(size: 13.5, weight: .semibold, design: .rounded))
              .foregroundStyle(TheaterTheme.textPrimary)

            HStack(spacing: 8) {
              ForEach(
                [
                  (L10n.t("None"), 0.0),
                  (L10n.t("Light"), 0.35),
                  (L10n.t("Standard"), 0.62),
                ],
                id: \.1
              ) { label, opacity in
                let active = abs(subtitleBackgroundOpacity - opacity) < 0.05
                Button {
                  subtitleBackgroundOpacity = opacity
                } label: {
                  Text(label)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(active ? .white : TheaterTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                      Capsule()
                        .fill(active ? theaterAccent : TheaterTheme.surfacePlaceholder)
                        .overlay(
                          Capsule()
                            .strokeBorder(active ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                        )
                    )
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
      }
    }
  }

  private var networkCacheSection: some View {
    VStack(spacing: 16) {
      settingsCard(title: L10n.t("Catalog Relay"), subtitle: nil) {
        VStack(alignment: .leading, spacing: 12) {
          infoRow(label: L10n.t("Endpoint"), value: container.relayConfiguration.baseURL.absoluteString)
          Divider().overlay(TheaterTheme.borderSubtle)
          infoRow(label: L10n.t("Key ID"), value: container.relayConfiguration.signingKeyID)
          Divider().overlay(TheaterTheme.borderSubtle)
          HStack {
            Text(L10n.t("Signing Secret"))
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(TheaterTheme.textSecondary)
            Spacer()
            CinemaSpecBadge(
              text: container.relayConfiguration.isConfigured ? L10n.t("Configured") : L10n.t("Missing"),
              tint: container.relayConfiguration.isConfigured ? TheaterTheme.successGreen : TheaterTheme.hdrAmber
            )
          }

          HStack(spacing: 12) {
            Button(L10n.t("Check Relay Health")) {
              Task { await checkRelayHealth() }
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true))
            .disabled(isCheckingHealth)

            if let relayHealthStatus {
              Text(relayHealthStatus)
                .font(.caption.weight(.medium))
                .foregroundStyle(relayHealthOK ? TheaterTheme.successGreen : .red)
                .textSelection(.enabled)
            }
          }
          .padding(.top, 4)
        }
      }

      settingsCard(
        title: L10n.t("Catalog & Image Cache"),
        subtitle: L10n.t("Posters and catalog JSON cached locally on disk (auto-managed up to 2 GB LRU).")
      ) {
        VStack(alignment: .leading, spacing: 12) {
          infoRow(
            label: L10n.t("Disk Cache Usage"),
            value: diskCacheSizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
          )

          HStack(spacing: 12) {
            Button(L10n.t("Clear Cache")) {
              Task {
                await container.clearAllDiskCaches()
                diskCacheSizeBytes = await container.totalDiskCacheBytes()
                cacheClearedNotice = true
              }
            }
            .buttonStyle(CinemaGlassButtonStyle(compact: true))

            if cacheClearedNotice {
              Label(L10n.t("Cache cleared"), systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(TheaterTheme.successGreen)
            }
          }
        }
        .task {
          diskCacheSizeBytes = await container.totalDiskCacheBytes()
        }
      }
    }
  }

  private var aboutSection: some View {
    VStack(spacing: 16) {
      settingsCard(title: "OlyTheater", subtitle: nil) {
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 14) {
            ZStack {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                  LinearGradient(
                    colors: [theaterAccent, TheaterTheme.dolbyPurple],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                  )
                )
                .frame(width: 52, height: 52)
              Image(systemName: "play.tv.fill")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
              Text("OlyTheater")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
              Text(L10n.t("Cinema Hub"))
                .font(.callout)
                .foregroundStyle(TheaterTheme.textSecondary)
            }
            Spacer()
            CinemaSpecBadge(text: appVersionString, tint: theaterAccent)
          }

          Divider().overlay(TheaterTheme.borderSubtle)

          HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
              .foregroundStyle(TheaterTheme.successGreen)
            VStack(alignment: .leading, spacing: 2) {
              Text(L10n.t("Security & Privacy"))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(TheaterTheme.textPrimary)
              Text(L10n.t("Server credentials are encrypted locally with AES-256-GCM inside the app sandbox."))
                .font(.caption)
                .foregroundStyle(TheaterTheme.textSecondary)
            }
          }

          Divider().overlay(TheaterTheme.borderSubtle)

          Text(L10n.t("This product uses the TMDB API but is not endorsed or certified by TMDB."))
            .font(.caption)
            .foregroundStyle(TheaterTheme.textTertiary)
        }
      }
    }
  }

  // MARK: - Helpers

  private func settingsCard<Content: View>(
    title: String,
    subtitle: String?,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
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
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.9))
  }

  private func infoRow(label: String, value: String) -> some View {
    HStack {
      Text(label)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(TheaterTheme.textSecondary)
      Spacer()
      Text(value)
        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
        .foregroundStyle(TheaterTheme.textPrimary)
        .textSelection(.enabled)
        .lineLimit(1)
    }
  }

  private func summaryValue(for category: SettingsCategory) -> String {
    switch category {
    case .appearance:
      "\(appearanceMode.displayName) · \(selectedAccentPreset.displayName)"
    case .language:
      selectedLanguage.displayName
    case .playback:
      skipStepLabel(for: skipIntervalSeconds)
    case .networkCache:
      container.relayConfiguration.isConfigured ? L10n.t("Configured") : L10n.t("Missing")
    case .about:
      appVersionString
    }
  }

  private func appearanceSubtitle(for mode: AppearanceMode) -> String {
    switch mode {
    case .auto: L10n.t("Matches your system setting")
    case .light: L10n.t("Bright, crisp interface")
    case .dark: L10n.t("Deep cinema atmosphere")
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
      _ = try await container.relayClient.checkHealth()
      let ms = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
      relayHealthOK = true
      relayHealthStatus = "OK · \(ms) ms"
    } catch {
      relayHealthOK = false
      relayHealthStatus = L10n.format("Failed: %@", error.localizedDescription)
    }
  }
}
