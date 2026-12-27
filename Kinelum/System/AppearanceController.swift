import Foundation

#if canImport(AppKit)
import AppKit
#endif

@MainActor
enum TheaterAppearanceController {
  #if canImport(AppKit)
  static func nsAppearance(for mode: AppearanceMode) -> NSAppearance? {
    switch mode {
    case .auto: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }

  static func apply(_ mode: AppearanceMode) {
    NSApp?.appearance = nsAppearance(for: mode)
  }
  #else
  static func apply(_ mode: AppearanceMode) {}
  #endif

  static func applyStored(defaults: UserDefaults = .standard) {
    let raw = defaults.string(forKey: TheaterSettingsKey.appearanceMode)
      ?? TheaterSettingsDefaults.appearanceMode
    apply(AppearanceMode(rawValue: raw) ?? .auto)
  }
}
