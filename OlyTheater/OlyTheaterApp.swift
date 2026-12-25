import SwiftData
import SwiftUI

@main
struct OlyTheaterApp: App {
  #if os(iOS)
  @UIApplicationDelegateAdaptor(TheaterAppDelegate.self) private var appDelegate
  #endif
  private let container: AppContainer
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.accentPreset) private var accentPresetRaw = TheaterSettingsDefaults.accentPreset
  @AppStorage(TheaterSettingsKey.customAccentHex) private var customAccentHex = TheaterSettingsDefaults.customAccentHex

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  private var selectedLanguage: AppLanguage {
    AppLanguage(rawValue: appLanguageRaw) ?? .system
  }

  private var accentColor: Color {
    ThemeAccentPreset.resolvedColor(presetRaw: accentPresetRaw, customHex: customAccentHex)
  }

  init() {
    let modelContainer: ModelContainer
    do {
      modelContainer = try PersistenceStore.makeContainer()
    } catch {
      fatalError("Could not initialize OlyTheater ModelContainer: \(error)")
    }
    self.container = AppContainer(modelContainer: modelContainer)
    TheaterAppearanceController.applyStored()
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
        .environment(container)
        .environment(\.locale, selectedLanguage.locale)
        .environment(\.theaterAccent, accentColor)
        .tint(accentColor)
        .preferredColorScheme(appearanceMode.preferredColorScheme)
        .onAppear {
          TheaterAppearanceController.apply(appearanceMode)
        }
        .onChange(of: appearanceModeRaw) { _, newValue in
          TheaterAppearanceController.apply(AppearanceMode(rawValue: newValue) ?? .auto)
        }
        .onChange(of: appLanguageRaw) { _, newValue in
          L10n.syncSystemLanguagePreference(for: AppLanguage(rawValue: newValue) ?? .system)
        }
    }
    .modelContainer(container.modelContainer)
    #if os(macOS)
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1260, height: 820)
    #endif

    #if os(macOS)
    WindowGroup("Player", id: "theater-player", for: UUID.self) { $requestID in
      if let requestID, let launchRequest = container.playbackRequest(for: requestID) {
        TheaterPlayerView(launchRequest: launchRequest, container: container)
          .environment(container)
          .environment(\.locale, selectedLanguage.locale)
          .environment(\.theaterAccent, accentColor)
          .tint(accentColor)
          .preferredColorScheme(.dark)
          .onDisappear {
            container.releasePlaybackRequest(id: requestID)
          }
      } else {
        ZStack {
          Color.black.ignoresSafeArea()
          Text(L10n.t("No Active Playback"))
            .foregroundStyle(.white.opacity(0.6))
        }
        .frame(minWidth: 640, minHeight: 360)
      }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1180, height: 664)

    Settings {
      SettingsWindowView()
        .environment(container)
        .environment(\.locale, selectedLanguage.locale)
        .environment(\.theaterAccent, accentColor)
        .tint(accentColor)
        .preferredColorScheme(appearanceMode.preferredColorScheme)
    }
    #endif
  }
}
