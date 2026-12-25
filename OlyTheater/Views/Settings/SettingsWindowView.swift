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

  private var selectedSubtitleFontSize: SubtitleFontSizeOption {
    SubtitleFontSizeOption(rawValue: subtitleFontSizeRaw) ?? .medium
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
      .frame(width: 580, height: 470)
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
          subtitle: L10n.t("Choose how OlyTheater looks. Auto follows your system appearance.")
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
      }
      .gallerySculptedSurface(cornerRadius: 14)

      VStack(spacing: 0) {
        macSettingRow(title: L10n.t("Font Size")) {
          HStack(spacing: 14) {
            ForEach(SubtitleFontSizeOption.allCases) { option in
              GalleryTextTabButton(
                title: option.displayName,
                isActive: selectedSubtitleFontSize == option
              ) {
                subtitleFontSizeRaw = option.rawValue
              }
            }
          }
        }

        GalleryHairline().padding(.horizontal, 18)

        macSettingRow(title: L10n.t("Subtitle Backdrop")) {
          HStack(spacing: 14) {
            ForEach(
              [
                (L10n.t("None"), 0.0),
                (L10n.t("Light"), 0.35),
                (L10n.t("Standard"), 0.62),
              ],
              id: \.1
            ) { label, opacity in
              GalleryTextTabButton(
                title: label,
                isActive: abs(subtitleBackgroundOpacity - opacity) < 0.05
              ) {
                subtitleBackgroundOpacity = opacity
              }
            }
          }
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
            Text("OlyTheater")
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

      Text(L10n.t("This product uses the TMDB API but is not endorsed or certified by TMDB."))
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
          ForEach(SettingsCategory.allCases) { category in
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
            } label: {
              HStack(spacing: 14) {
                ZStack {
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(category.iconTint.opacity(0.16))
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

  @ViewBuilder
  private func iosDetailContent(for category: SettingsCategory) -> some View {
    switch category {
    case .appearance:
      iosAppearanceSection
    case .language:
      iosLanguageSection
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
        subtitle: L10n.t("Choose how OlyTheater looks. Auto follows your system appearance.")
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

  private var iosLanguageSection: some View {
    iosSettingsCard(
      title: L10n.t("App Language"),
      subtitle: L10n.t("Changes take effect immediately across the interface and movie catalog.")
    ) {
      VStack(spacing: 8) {
        ForEach([AppLanguage.system] + AppLanguage.concreteLanguages) { lang in
          let isSelected = selectedLanguage == lang
          Button {
            appLanguageRaw = lang.rawValue
            L10n.syncSystemLanguagePreference(for: lang)
          } label: {
            HStack {
              Text(lang.displayName)
                .foregroundStyle(TheaterTheme.textPrimary)
              Spacer()
              if isSelected {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(theaterAccent)
              }
            }
            .padding(10)
            .background(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? theaterAccent.opacity(0.12) : TheaterTheme.surfacePlaceholder)
            )
          }
          .buttonStyle(.plain)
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
        title: L10n.t("Subtitle Appearance"),
        subtitle: L10n.t("Customize text size and backdrop contrast for overlay subtitles.")
      ) {
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 8) {
            ForEach(SubtitleFontSizeOption.allCases) { option in
              let active = selectedSubtitleFontSize == option
              Button {
                subtitleFontSizeRaw = option.rawValue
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
        }
      }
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
    iosSettingsCard(title: "OlyTheater", subtitle: appVersionString) {
      Text(L10n.t("This product uses the TMDB API but is not endorsed or certified by TMDB."))
        .font(.caption)
        .foregroundStyle(TheaterTheme.textTertiary)
    }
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
      selectedLanguage.displayName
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
