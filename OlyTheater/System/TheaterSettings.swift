import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

nonisolated enum TheaterSettingsKey {
  static let skipIntervalSeconds = "OlyTheater.skipIntervalSeconds"
  static let autoPlayNextEpisode = "OlyTheater.autoPlayNextEpisode"
  static let clickToTogglePlayPause = "OlyTheater.clickToTogglePlayPause"
  static let subtitleFontSize = "OlyTheater.subtitleFontSize"
  static let subtitleFontSizePoints = "OlyTheater.subtitleFontSizePoints"
  static let subtitleFontFamily = "OlyTheater.subtitleFontFamily"
  static let subtitleFontWeight = "OlyTheater.subtitleFontWeight"
  static let subtitleTextColorHex = "OlyTheater.subtitleTextColorHex"
  static let subtitleTextOpacity = "OlyTheater.subtitleTextOpacity"
  static let subtitleEdgeStyle = "OlyTheater.subtitleEdgeStyle"
  static let subtitleBackgroundColorHex = "OlyTheater.subtitleBackgroundColorHex"
  static let subtitleBackgroundOpacity = "OlyTheater.subtitleBackgroundOpacity"
  static let subtitleBackgroundCornerRadius = "OlyTheater.subtitleBackgroundCornerRadius"
  static let subtitlePaddingHorizontal = "OlyTheater.subtitlePaddingHorizontal"
  static let subtitlePaddingVertical = "OlyTheater.subtitlePaddingVertical"
  static let subtitleLetterSpacing = "OlyTheater.subtitleLetterSpacing"
  static let subtitleLineSpacing = "OlyTheater.subtitleLineSpacing"
  static let subtitleCueSpacing = "OlyTheater.subtitleCueSpacing"
  static let subtitleBottomOffsetPercent = "OlyTheater.subtitleBottomOffsetPercent"
  static let subtitleHorizontalAlignment = "OlyTheater.subtitleHorizontalAlignment"
  static let subtitleOverrideEmbeddedStyles = "OlyTheater.subtitleOverrideEmbeddedStyles"
  static let appearanceMode = "OlyTheater.appearanceMode"
  static let appLanguage = "OlyTheater.appLanguage"
  static let accentPreset = "OlyTheater.accentPreset"
  static let customAccentHex = "OlyTheater.customAccentHex"
}

nonisolated enum TheaterSettingsDefaults {
  static let skipIntervalSeconds: Double = 10.0
  static let autoPlayNextEpisode: Bool = true
  static let clickToTogglePlayPause: Bool = false
  static let subtitleFontSize: String = SubtitleFontSizeOption.medium.rawValue
  static let subtitleFontSizePoints: Double = 20.0
  static let subtitleFontFamily: String = SubtitleFontFamily.system.rawValue
  static let subtitleFontWeight: String = SubtitleFontWeightOption.semibold.rawValue
  static let subtitleTextColorHex: String = "#FFFFFF"
  static let subtitleTextOpacity: Double = 1.0
  static let subtitleEdgeStyle: String = "shadow"
  static let subtitleBackgroundColorHex: String = "#000000"
  static let subtitleBackgroundOpacity: Double = 0.62
  static let subtitleBackgroundCornerRadius: Double = 8.0
  static let subtitlePaddingHorizontal: Double = 14.0
  static let subtitlePaddingVertical: Double = 5.0
  static let subtitleLetterSpacing: Double = 0.0
  static let subtitleLineSpacing: Double = 4.0
  static let subtitleCueSpacing: Double = 4.0
  static let subtitleBottomOffsetPercent: Double = 6.0
  static let subtitleHorizontalAlignment: String = "center"
  static let subtitleOverrideEmbeddedStyles: Bool = false
  static let appearanceMode: String = AppearanceMode.auto.rawValue
  static let appLanguage: String = AppLanguage.system.rawValue
  static let accentPreset: String = ThemeAccentPreset.ocean.rawValue
  static let customAccentHex: String = "#3B82F6"
}

nonisolated enum SubtitleFontSizeOption: String, CaseIterable, Identifiable, Sendable {
  case small
  case medium
  case large
  case extraLarge

  var id: String { rawValue }

  var titleKey: String {
    switch self {
    case .small: "Small"
    case .medium: "Medium"
    case .large: "Large"
    case .extraLarge: "Extra Large"
    }
  }

  var displayName: String {
    L10n.t(titleKey)
  }

  var pointSize: CGFloat {
    switch self {
    case .small: 16
    case .medium: 20
    case .large: 25
    case .extraLarge: 31
    }
  }
}

nonisolated enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
  case auto
  case light
  case dark

  var id: String { rawValue }

  var titleKey: String {
    switch self {
    case .auto: "Auto"
    case .light: "Light"
    case .dark: "Dark"
    }
  }

  var displayName: String {
    L10n.t(titleKey)
  }

  var systemImage: String {
    switch self {
    case .auto: "circle.lefthalf.filled"
    case .light: "sun.max.fill"
    case .dark: "moon.stars.fill"
    }
  }

  var preferredColorScheme: ColorScheme? {
    switch self {
    case .auto: nil
    case .light: .light
    case .dark: .dark
    }
  }
}

nonisolated struct AccentRGB: Equatable, Sendable {
  let red: Double
  let green: Double
  let blue: Double

  var color: Color {
    Color(red: red, green: green, blue: blue)
  }

  var hexString: String {
    let r = Int((min(max(red, 0), 1) * 255).rounded())
    let g = Int((min(max(green, 0), 1) * 255).rounded())
    let b = Int((min(max(blue, 0), 1) * 255).rounded())
    return String(format: "#%02X%02X%02X", r, g, b)
  }

  /// 感知亮度（用于决定主题色按钮上文字/勾选图标用白色还是深色）
  var luminance: Double {
    0.299 * red + 0.587 * green + 0.114 * blue
  }

  static func parse(hex: String) -> AccentRGB? {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
      return nil
    }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return AccentRGB(red: r, green: g, blue: b)
  }

  static func from(color: Color) -> AccentRGB {
    #if canImport(AppKit)
    if let srgb = NSColor(color).usingColorSpace(.sRGB) {
      return AccentRGB(
        red: Double(srgb.redComponent),
        green: Double(srgb.greenComponent),
        blue: Double(srgb.blueComponent)
      )
    }
    #elseif canImport(UIKit)
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
      return AccentRGB(red: Double(r), green: Double(g), blue: Double(b))
    }
    #endif
    return ThemeAccentPreset.ocean.defaultRGB
  }
}

nonisolated enum ThemeAccentPreset: String, CaseIterable, Identifiable, Sendable {
  case ocean
  case indigo
  case violet
  case rose
  case coral
  case amber
  case emerald
  case teal
  case custom

  var id: String { rawValue }

  static let builtInPresets: [ThemeAccentPreset] = [
    .ocean, .indigo, .violet, .rose, .coral, .amber, .emerald, .teal,
  ]

  var titleKey: String {
    switch self {
    case .ocean: "Ocean Blue"
    case .indigo: "Indigo"
    case .violet: "Violet"
    case .rose: "Rose"
    case .coral: "Coral"
    case .amber: "Amber Gold"
    case .emerald: "Emerald"
    case .teal: "Teal"
    case .custom: "Custom"
    }
  }

  var displayName: String {
    L10n.t(titleKey)
  }

  var defaultRGB: AccentRGB {
    switch self {
    case .ocean: AccentRGB(red: 0.23, green: 0.51, blue: 0.96)
    case .indigo: AccentRGB(red: 0.39, green: 0.40, blue: 0.95)
    case .violet: AccentRGB(red: 0.58, green: 0.36, blue: 0.96)
    case .rose: AccentRGB(red: 0.95, green: 0.25, blue: 0.42)
    case .coral: AccentRGB(red: 0.97, green: 0.45, blue: 0.16)
    case .amber: AccentRGB(red: 0.92, green: 0.68, blue: 0.12)
    case .emerald: AccentRGB(red: 0.10, green: 0.72, blue: 0.48)
    case .teal: AccentRGB(red: 0.05, green: 0.68, blue: 0.80)
    case .custom: AccentRGB(red: 0.23, green: 0.51, blue: 0.96)
    }
  }

  var color: Color {
    defaultRGB.color
  }

  static func resolvedRGB(presetRaw: String, customHex: String) -> AccentRGB {
    let preset = ThemeAccentPreset(rawValue: presetRaw) ?? .ocean
    if preset == .custom {
      return AccentRGB.parse(hex: customHex) ?? ThemeAccentPreset.ocean.defaultRGB
    }
    return preset.defaultRGB
  }

  static func resolvedColor(presetRaw: String, customHex: String) -> Color {
    resolvedRGB(presetRaw: presetRaw, customHex: customHex).color
  }
}

private struct TheaterAccentEnvironmentKey: EnvironmentKey {
  static let defaultValue: Color = ThemeAccentPreset.ocean.color
}

extension EnvironmentValues {
  var theaterAccent: Color {
    get { self[TheaterAccentEnvironmentKey.self] }
    set { self[TheaterAccentEnvironmentKey.self] = newValue }
  }
}
