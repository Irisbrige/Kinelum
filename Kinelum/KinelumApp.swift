#if os(macOS)
import AppKit
#endif
import Darwin
import SwiftData
import SwiftUI

#if os(macOS)
enum TheaterWindowID {
  static let main = "main"
  static let player = "theater-player"
}
#endif

@main
struct KinelumApp: App {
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
    // 在进程启动早期禁用 MoltenVK Placement Heap（仅在外部未显式设置时生效），
    // 规避 MoltenVK 1.4.2 奇数高度 BGRA8 纹理（如 PGS/VobSub 图形字幕）行步长非 4 字节对齐
    // 触发 Metal replaceRegion 断言崩溃（KhronosGroup/MoltenVK#2923），并避免运行期修改环境变量。
    if getenv("MVK_CONFIG_USE_MTLHEAP") == nil {
      setenv("MVK_CONFIG_USE_MTLHEAP", "0", 0)
    }

    // iOS 语言由系统设置（App 专属语言）统一管理，迁移旧版应用内选择，保留已有 AppleLanguages 不变
    #if os(iOS)
    if let stored = UserDefaults.standard.string(forKey: TheaterSettingsKey.appLanguage),
       stored != AppLanguage.system.rawValue
    {
      UserDefaults.standard.set(AppLanguage.system.rawValue, forKey: TheaterSettingsKey.appLanguage)
    }
    #endif

    let modelContainer: ModelContainer
    do {
      modelContainer = try PersistenceStore.makeContainer()
    } catch {
      fatalError("Could not initialize Kinelum ModelContainer: \(error)")
    }
    self.container = AppContainer(modelContainer: modelContainer)
    TheaterAppearanceController.applyStored()

    #if os(macOS)
    ShiftWheelHorizontalScrollController.shared.install()
    #endif
  }

  private var mainRootView: some View {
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
      #if os(macOS)
      .onChange(of: appLanguageRaw) { _, newValue in
        L10n.syncSystemLanguagePreference(for: AppLanguage(rawValue: newValue) ?? .system)
      }
      #endif
  }

  var body: some Scene {
    #if os(macOS)
    Window("Kinelum", id: TheaterWindowID.main) {
      mainRootView
    }
    .modelContainer(container.modelContainer)
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1320, height: 860)
    .defaultLaunchBehavior(.presented)
    .commands {
      TheaterCommands(container: container)
    }

    WindowGroup("Player", id: TheaterWindowID.player, for: UUID.self) { $requestID in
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
        OrphanedPlayerWindowCloser()
      }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1180, height: 664)
    .restorationBehavior(.disabled)
    .defaultLaunchBehavior(.suppressed)

    Settings {
      SettingsWindowView()
        .environment(container)
        .environment(\.locale, selectedLanguage.locale)
        .environment(\.theaterAccent, accentColor)
        .tint(accentColor)
        .preferredColorScheme(appearanceMode.preferredColorScheme)
    }
    .windowResizability(.contentSize)
    #else
    WindowGroup {
      mainRootView
    }
    .modelContainer(container.modelContainer)
    #endif
  }
}

#if os(macOS)
/// 防御性兜底：若 macOS 从旧版 Saved Application State 意外恢复了已失效的播放窗口，
/// 立即隐身并关闭该空白窗口，同时确保仅呈现主窗口。
struct OrphanedPlayerWindowCloser: View {
  @Environment(\.openWindow) private var openWindow
  @Environment(\.dismiss) private var dismiss
  let onEnsureMainWindow: (() -> Void)?

  @State private var didScheduleCleanup = false

  init(onEnsureMainWindow: (() -> Void)? = nil) {
    self.onEnsureMainWindow = onEnsureMainWindow
  }

  var body: some View {
    OrphanedWindowBridge { window in
      window.isRestorable = false
      window.invalidateRestorableState()
      window.alphaValue = 0
      window.hasShadow = false
      window.orderOut(nil)
      scheduleCleanup(window: window)
    }
    .frame(width: 1, height: 1)
    .onAppear {
      scheduleCleanup(window: nil)
    }
  }

  private func scheduleCleanup(window: NSWindow?) {
    if didScheduleCleanup {
      if let window {
        DispatchQueue.main.async {
          window.orderOut(nil)
          window.close()
        }
      }
      return
    }
    didScheduleCleanup = true
    DispatchQueue.main.async {
      if let onEnsureMainWindow {
        onEnsureMainWindow()
      } else {
        openWindow(id: TheaterWindowID.main)
      }
      dismiss()
      window?.orderOut(nil)
      window?.close()
    }
  }
}

private struct OrphanedWindowBridge: NSViewRepresentable {
  let onAttach: (NSWindow) -> Void

  func makeNSView(context: Context) -> BridgeView {
    let view = BridgeView()
    view.onAttach = onAttach
    return view
  }

  func updateNSView(_ nsView: BridgeView, context: Context) {
    nsView.onAttach = onAttach
  }

  final class BridgeView: NSView {
    var onAttach: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      onAttach?(window)
    }
  }
}
#endif
