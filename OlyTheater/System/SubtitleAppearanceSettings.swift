import Foundation
import Observation
import OlyPlaybackModel
import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// 字幕字体家族选项（自动检测平台已安装字体，不可用时平滑回退到系统字体）
nonisolated enum SubtitleFontFamily: String, CaseIterable, Identifiable, Sendable {
  case system
  case rounded
  case serif
  case monospaced
  case pingFang
  case songti
  case kaiti
  case helveticaNeue
  case avenirNext
  case georgia

  var id: String { rawValue }

  var titleKey: String {
    switch self {
    case .system: "System Default"
    case .rounded: "Rounded"
    case .serif: "Serif"
    case .monospaced: "Monospaced"
    case .pingFang: "PingFang SC"
    case .songti: "Songti SC"
    case .kaiti: "Kaiti SC"
    case .helveticaNeue: "Helvetica Neue"
    case .avenirNext: "Avenir Next"
    case .georgia: "Georgia"
    }
  }

  var displayName: String {
    switch self {
    case .system, .rounded, .serif, .monospaced:
      L10n.t(titleKey)
    case .pingFang:
      L10n.t("PingFang SC")
    case .songti:
      L10n.t("Songti SC")
    case .kaiti:
      L10n.t("Kaiti SC")
    case .helveticaNeue:
      "Helvetica Neue"
    case .avenirNext:
      "Avenir Next"
    case .georgia:
      "Georgia"
    }
  }

  /// 平台字体族名（nil 表示使用 SwiftUI 系统设计字体）
  var platformFamilyName: String? {
    switch self {
    case .system, .rounded, .serif, .monospaced:
      nil
    case .pingFang:
      "PingFang SC"
    case .songti:
      "Songti SC"
    case .kaiti:
      "Kaiti SC"
    case .helveticaNeue:
      "Helvetica Neue"
    case .avenirNext:
      "Avenir Next"
    case .georgia:
      "Georgia"
    }
  }

  /// 传递给 libmpv `sub-font` 的字体名称（nil 表示保留引擎默认字体）
  var mpvFontFamily: String? {
    switch self {
    case .system, .rounded, .serif, .monospaced:
      nil
    case .pingFang:
      isAvailableOnCurrentPlatform ? "PingFang SC" : nil
    case .songti:
      isAvailableOnCurrentPlatform ? "Songti SC" : nil
    case .kaiti:
      isAvailableOnCurrentPlatform ? "Kaiti SC" : nil
    case .helveticaNeue:
      isAvailableOnCurrentPlatform ? "Helvetica Neue" : nil
    case .avenirNext:
      isAvailableOnCurrentPlatform ? "Avenir Next" : nil
    case .georgia:
      isAvailableOnCurrentPlatform ? "Georgia" : nil
    }
  }

  var swiftUIDesign: Font.Design {
    switch self {
    case .rounded: .rounded
    case .serif: .serif
    case .monospaced: .monospaced
    default: .default
    }
  }

  /// 当前系统是否安装该命名字体（系统设计字体始终可用）
  var isAvailableOnCurrentPlatform: Bool {
    guard let family = platformFamilyName else { return true }
    #if canImport(AppKit)
    return NSFontManager.shared.availableMembers(ofFontFamily: family)?.isEmpty == false
      || NSFont(name: family, size: 16) != nil
    #elseif canImport(UIKit)
    return !UIFont.fontNames(forFamilyName: family).isEmpty
    #else
    return false
    #endif
  }

  static var availableCases: [SubtitleFontFamily] {
    allCases.filter(\.isAvailableOnCurrentPlatform)
  }

  func swiftUIFont(size: CGFloat, weight: Font.Weight) -> Font {
    guard let family = platformFamilyName else {
      return .system(size: size, weight: weight, design: swiftUIDesign)
    }
    if let resolvedName = Self.resolvePostScriptFontName(family: family, targetWeight: weight) {
      #if canImport(AppKit)
      if let nsFont = NSFont(name: resolvedName, size: size) {
        return Font(nsFont as CTFont)
      }
      #elseif canImport(UIKit)
      if let uiFont = UIFont(name: resolvedName, size: size) {
        return Font(uiFont as CTFont)
      }
      #endif
    }
    return .system(size: size, weight: weight, design: swiftUIDesign)
  }

  /// 将字体家族名与 SwiftUI 字重精确解析为平台可用的 PostScript 字体名（避免 iOS 上传入家族名 + `.weight()` 触发缺失字形方框）
  static func resolvePostScriptFontName(family: String, targetWeight: Font.Weight) -> String? {
    let targetRank: Int = switch targetWeight {
    case .regular: 400
    case .medium: 500
    case .semibold: 600
    case .bold: 700
    default: 400
    }

    func weightRank(for postScriptName: String) -> Int {
      let lower = postScriptName.lowercased()
      if lower.contains("ultralight") || lower.contains("thin") { return 200 }
      if lower.contains("light") { return 300 }
      if lower.contains("demibold") || lower.contains("semibold") { return 600 }
      if lower.contains("extrabold") || lower.contains("heavy") || lower.contains("black") { return 800 }
      if lower.contains("bold") { return 700 }
      if lower.contains("medium") { return 500 }
      return 400
    }

    #if canImport(UIKit)
    let candidates = UIFont.fontNames(forFamilyName: family)
      .filter { !$0.lowercased().contains("italic") && !$0.lowercased().contains("oblique") && !$0.lowercased().contains("condensed") }
    guard !candidates.isEmpty else {
      return UIFont.fontNames(forFamilyName: family).first
    }
    return candidates.min { lhs, rhs in
      abs(weightRank(for: lhs) - targetRank) < abs(weightRank(for: rhs) - targetRank)
    }
    #elseif canImport(AppKit)
    let members = (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? [])
      .compactMap { entry -> String? in
        guard let psName = entry.first as? String else { return nil }
        let lower = psName.lowercased()
        if lower.contains("italic") || lower.contains("oblique") || lower.contains("condensed") {
          return nil
        }
        return psName
      }
    guard !members.isEmpty else {
      return (NSFontManager.shared.availableMembers(ofFontFamily: family)?.first?.first as? String)
    }
    return members.min { lhs, rhs in
      abs(weightRank(for: lhs) - targetRank) < abs(weightRank(for: rhs) - targetRank)
    }
    #else
    return nil
    #endif
  }
}

/// 字幕字重选项
nonisolated enum SubtitleFontWeightOption: String, CaseIterable, Identifiable, Sendable {
  case regular
  case medium
  case semibold
  case bold

  var id: String { rawValue }

  var titleKey: String {
    switch self {
    case .regular: "Regular"
    case .medium: "Medium Weight"
    case .semibold: "Semibold"
    case .bold: "Bold"
    }
  }

  var displayName: String {
    L10n.t(titleKey)
  }

  var swiftUIWeight: Font.Weight {
    switch self {
    case .regular: .regular
    case .medium: .medium
    case .semibold: .semibold
    case .bold: .bold
    }
  }

  var isBoldForMPV: Bool {
    switch self {
    case .regular, .medium: false
    case .semibold, .bold: true
    }
  }
}

/// 字幕颜色预设项（复用 `AccentRGB` 解析逻辑）
nonisolated struct SubtitleColorPreset: Identifiable, Equatable, Sendable {
  let id: String
  let titleKey: String
  let hex: String

  var color: Color {
    (AccentRGB.parse(hex: hex) ?? AccentRGB(red: 1, green: 1, blue: 1)).color
  }

  var displayName: String {
    L10n.t(titleKey)
  }

  static let textPresets: [SubtitleColorPreset] = [
    SubtitleColorPreset(id: "white", titleKey: "White", hex: "#FFFFFF"),
    SubtitleColorPreset(id: "cream", titleKey: "Cream", hex: "#FFF6D6"),
    SubtitleColorPreset(id: "yellow", titleKey: "Yellow", hex: "#FFE066"),
    SubtitleColorPreset(id: "cyan", titleKey: "Cyan", hex: "#7CE8FF"),
    SubtitleColorPreset(id: "green", titleKey: "Soft Green", hex: "#A8F0B4"),
  ]

  static let backgroundPresets: [SubtitleColorPreset] = [
    SubtitleColorPreset(id: "black", titleKey: "Black", hex: "#000000"),
    SubtitleColorPreset(id: "charcoal", titleKey: "Charcoal", hex: "#1E222B"),
    SubtitleColorPreset(id: "midnight", titleKey: "Midnight Blue", hex: "#0D1B2A"),
    SubtitleColorPreset(id: "sepia", titleKey: "Warm Brown", hex: "#261A10"),
  ]
}

extension SubtitleEdgeStyle {
  var titleKey: String {
    switch self {
    case .none: "None"
    case .shadow: "Shadow"
    case .outline: "Outline"
    }
  }

  var displayName: String {
    L10n.t(titleKey)
  }
}

extension SubtitleHorizontalAlignment {
  var titleKey: String {
    switch self {
    case .leading: "Left"
    case .center: "Center"
    case .trailing: "Right"
    }
  }

  var displayName: String {
    L10n.t(titleKey)
  }

  var systemImage: String {
    switch self {
    case .leading: "text.alignleft"
    case .center: "text.aligncenter"
    case .trailing: "text.alignright"
    }
  }

  var textAlignment: TextAlignment {
    switch self {
    case .leading: .leading
    case .center: .center
    case .trailing: .trailing
    }
  }

  var stackAlignment: HorizontalAlignment {
    switch self {
    case .leading: .leading
    case .center: .center
    case .trailing: .trailing
    }
  }

  var frameAlignment: Alignment {
    switch self {
    case .leading: .leading
    case .center: .center
    case .trailing: .trailing
    }
  }
}

/// 完整的用户字幕外观配置（支持持久化、范围钳制与转换为跨引擎 `SubtitleStyle`）
nonisolated struct SubtitleStyleConfiguration: Equatable, Sendable {
  static let fontSizeRange: ClosedRange<Double> = 12...48
  static let textOpacityRange: ClosedRange<Double> = 0.2...1.0
  static let backgroundOpacityRange: ClosedRange<Double> = 0.0...1.0
  static let cornerRadiusRange: ClosedRange<Double> = 0...18
  static let paddingHorizontalRange: ClosedRange<Double> = 4...32
  static let paddingVerticalRange: ClosedRange<Double> = 2...18
  static let letterSpacingRange: ClosedRange<Double> = -1.0...6.0
  static let lineSpacingRange: ClosedRange<Double> = 0...20
  static let cueSpacingRange: ClosedRange<Double> = 0...20
  static let bottomOffsetPercentRange: ClosedRange<Double> = 0...45

  var fontFamily: SubtitleFontFamily
  var fontWeight: SubtitleFontWeightOption
  var fontSizePoints: Double
  var textColorHex: String
  var textOpacity: Double
  var edgeStyle: SubtitleEdgeStyle
  var backgroundColorHex: String
  var backgroundOpacity: Double
  var backgroundCornerRadius: Double
  var paddingHorizontal: Double
  var paddingVertical: Double
  var letterSpacing: Double
  var lineSpacing: Double
  var cueSpacing: Double
  var bottomOffsetPercent: Double
  var horizontalAlignment: SubtitleHorizontalAlignment
  var overrideEmbeddedStyles: Bool

  static let `default` = SubtitleStyleConfiguration(
    fontFamily: .system,
    fontWeight: .semibold,
    fontSizePoints: TheaterSettingsDefaults.subtitleFontSizePoints,
    textColorHex: TheaterSettingsDefaults.subtitleTextColorHex,
    textOpacity: TheaterSettingsDefaults.subtitleTextOpacity,
    edgeStyle: .shadow,
    backgroundColorHex: TheaterSettingsDefaults.subtitleBackgroundColorHex,
    backgroundOpacity: TheaterSettingsDefaults.subtitleBackgroundOpacity,
    backgroundCornerRadius: TheaterSettingsDefaults.subtitleBackgroundCornerRadius,
    paddingHorizontal: TheaterSettingsDefaults.subtitlePaddingHorizontal,
    paddingVertical: TheaterSettingsDefaults.subtitlePaddingVertical,
    letterSpacing: TheaterSettingsDefaults.subtitleLetterSpacing,
    lineSpacing: TheaterSettingsDefaults.subtitleLineSpacing,
    cueSpacing: TheaterSettingsDefaults.subtitleCueSpacing,
    bottomOffsetPercent: TheaterSettingsDefaults.subtitleBottomOffsetPercent,
    horizontalAlignment: .center,
    overrideEmbeddedStyles: TheaterSettingsDefaults.subtitleOverrideEmbeddedStyles
  )

  var textColor: Color {
    (AccentRGB.parse(hex: textColorHex) ?? AccentRGB(red: 1, green: 1, blue: 1)).color
  }

  var backgroundColor: Color {
    (AccentRGB.parse(hex: backgroundColorHex) ?? AccentRGB(red: 0, green: 0, blue: 0)).color
  }

  var font: Font {
    fontFamily.swiftUIFont(size: fontSizePoints, weight: fontWeight.swiftUIWeight)
  }

  /// 转换为传递至 `OlyPlaybackCore` / `libmpv` 的跨引擎样式
  var engineStyle: SubtitleStyle {
    SubtitleStyle(
      mpvFontFamily: fontFamily.mpvFontFamily,
      fontSizePoints: clamped(fontSizePoints, to: Self.fontSizeRange),
      isBold: fontWeight.isBoldForMPV,
      textColorHex: normalizedHex(textColorHex, fallback: "#FFFFFF"),
      textOpacity: clamped(textOpacity, to: Self.textOpacityRange),
      backgroundColorHex: normalizedHex(backgroundColorHex, fallback: "#000000"),
      backgroundOpacity: clamped(backgroundOpacity, to: Self.backgroundOpacityRange),
      edgeStyle: edgeStyle,
      letterSpacing: clamped(letterSpacing, to: Self.letterSpacingRange),
      bottomMarginPercent: clamped(bottomOffsetPercent, to: Self.bottomOffsetPercentRange),
      horizontalAlignment: horizontalAlignment,
      overrideEmbeddedStyles: overrideEmbeddedStyles
    )
  }

  func clampedValues() -> SubtitleStyleConfiguration {
    var copy = self
    copy.fontSizePoints = clamped(fontSizePoints, to: Self.fontSizeRange)
    copy.textColorHex = normalizedHex(textColorHex, fallback: "#FFFFFF")
    copy.textOpacity = clamped(textOpacity, to: Self.textOpacityRange)
    copy.backgroundColorHex = normalizedHex(backgroundColorHex, fallback: "#000000")
    copy.backgroundOpacity = clamped(backgroundOpacity, to: Self.backgroundOpacityRange)
    copy.backgroundCornerRadius = clamped(backgroundCornerRadius, to: Self.cornerRadiusRange)
    copy.paddingHorizontal = clamped(paddingHorizontal, to: Self.paddingHorizontalRange)
    copy.paddingVertical = clamped(paddingVertical, to: Self.paddingVerticalRange)
    copy.letterSpacing = clamped(letterSpacing, to: Self.letterSpacingRange)
    copy.lineSpacing = clamped(lineSpacing, to: Self.lineSpacingRange)
    copy.cueSpacing = clamped(cueSpacing, to: Self.cueSpacingRange)
    copy.bottomOffsetPercent = clamped(bottomOffsetPercent, to: Self.bottomOffsetPercentRange)
    return copy
  }

  static func load(from defaults: UserDefaults = .standard) -> SubtitleStyleConfiguration {
    let fontFamilyRaw = defaults.string(forKey: TheaterSettingsKey.subtitleFontFamily)
      ?? TheaterSettingsDefaults.subtitleFontFamily
    let fontWeightRaw = defaults.string(forKey: TheaterSettingsKey.subtitleFontWeight)
      ?? TheaterSettingsDefaults.subtitleFontWeight

    // 平滑迁移旧版 `subtitleFontSize` 档位（small/medium/large/extraLarge）
    let fontSizePoints: Double
    if defaults.object(forKey: TheaterSettingsKey.subtitleFontSizePoints) != nil {
      fontSizePoints = defaults.double(forKey: TheaterSettingsKey.subtitleFontSizePoints)
    } else if let legacyRaw = defaults.string(forKey: TheaterSettingsKey.subtitleFontSize),
              let legacyOption = SubtitleFontSizeOption(rawValue: legacyRaw)
    {
      fontSizePoints = Double(legacyOption.pointSize)
    } else {
      fontSizePoints = TheaterSettingsDefaults.subtitleFontSizePoints
    }

    let edgeRaw = defaults.string(forKey: TheaterSettingsKey.subtitleEdgeStyle)
      ?? TheaterSettingsDefaults.subtitleEdgeStyle
    let alignRaw = defaults.string(forKey: TheaterSettingsKey.subtitleHorizontalAlignment)
      ?? TheaterSettingsDefaults.subtitleHorizontalAlignment

    let doubleValue: (String, Double) -> Double = { key, fallback in
      defaults.object(forKey: key) != nil ? defaults.double(forKey: key) : fallback
    }

    let overrideValue = defaults.object(forKey: TheaterSettingsKey.subtitleOverrideEmbeddedStyles) != nil
      ? defaults.bool(forKey: TheaterSettingsKey.subtitleOverrideEmbeddedStyles)
      : TheaterSettingsDefaults.subtitleOverrideEmbeddedStyles

    return SubtitleStyleConfiguration(
      fontFamily: SubtitleFontFamily(rawValue: fontFamilyRaw) ?? .system,
      fontWeight: SubtitleFontWeightOption(rawValue: fontWeightRaw) ?? .semibold,
      fontSizePoints: fontSizePoints,
      textColorHex: defaults.string(forKey: TheaterSettingsKey.subtitleTextColorHex)
        ?? TheaterSettingsDefaults.subtitleTextColorHex,
      textOpacity: doubleValue(TheaterSettingsKey.subtitleTextOpacity, TheaterSettingsDefaults.subtitleTextOpacity),
      edgeStyle: SubtitleEdgeStyle(rawValue: edgeRaw) ?? .shadow,
      backgroundColorHex: defaults.string(forKey: TheaterSettingsKey.subtitleBackgroundColorHex)
        ?? TheaterSettingsDefaults.subtitleBackgroundColorHex,
      backgroundOpacity: doubleValue(
        TheaterSettingsKey.subtitleBackgroundOpacity,
        TheaterSettingsDefaults.subtitleBackgroundOpacity
      ),
      backgroundCornerRadius: doubleValue(
        TheaterSettingsKey.subtitleBackgroundCornerRadius,
        TheaterSettingsDefaults.subtitleBackgroundCornerRadius
      ),
      paddingHorizontal: doubleValue(
        TheaterSettingsKey.subtitlePaddingHorizontal,
        TheaterSettingsDefaults.subtitlePaddingHorizontal
      ),
      paddingVertical: doubleValue(
        TheaterSettingsKey.subtitlePaddingVertical,
        TheaterSettingsDefaults.subtitlePaddingVertical
      ),
      letterSpacing: doubleValue(TheaterSettingsKey.subtitleLetterSpacing, TheaterSettingsDefaults.subtitleLetterSpacing),
      lineSpacing: doubleValue(TheaterSettingsKey.subtitleLineSpacing, TheaterSettingsDefaults.subtitleLineSpacing),
      cueSpacing: doubleValue(TheaterSettingsKey.subtitleCueSpacing, TheaterSettingsDefaults.subtitleCueSpacing),
      bottomOffsetPercent: doubleValue(
        TheaterSettingsKey.subtitleBottomOffsetPercent,
        TheaterSettingsDefaults.subtitleBottomOffsetPercent
      ),
      horizontalAlignment: SubtitleHorizontalAlignment(rawValue: alignRaw) ?? .center,
      overrideEmbeddedStyles: overrideValue
    ).clampedValues()
  }

  func save(to defaults: UserDefaults = .standard) {
    let sanitized = clampedValues()
    defaults.set(sanitized.fontFamily.rawValue, forKey: TheaterSettingsKey.subtitleFontFamily)
    defaults.set(sanitized.fontWeight.rawValue, forKey: TheaterSettingsKey.subtitleFontWeight)
    defaults.set(sanitized.fontSizePoints, forKey: TheaterSettingsKey.subtitleFontSizePoints)
    defaults.set(nearestLegacyFontSizeOption(for: sanitized.fontSizePoints).rawValue, forKey: TheaterSettingsKey.subtitleFontSize)
    defaults.set(sanitized.textColorHex, forKey: TheaterSettingsKey.subtitleTextColorHex)
    defaults.set(sanitized.textOpacity, forKey: TheaterSettingsKey.subtitleTextOpacity)
    defaults.set(sanitized.edgeStyle.rawValue, forKey: TheaterSettingsKey.subtitleEdgeStyle)
    defaults.set(sanitized.backgroundColorHex, forKey: TheaterSettingsKey.subtitleBackgroundColorHex)
    defaults.set(sanitized.backgroundOpacity, forKey: TheaterSettingsKey.subtitleBackgroundOpacity)
    defaults.set(sanitized.backgroundCornerRadius, forKey: TheaterSettingsKey.subtitleBackgroundCornerRadius)
    defaults.set(sanitized.paddingHorizontal, forKey: TheaterSettingsKey.subtitlePaddingHorizontal)
    defaults.set(sanitized.paddingVertical, forKey: TheaterSettingsKey.subtitlePaddingVertical)
    defaults.set(sanitized.letterSpacing, forKey: TheaterSettingsKey.subtitleLetterSpacing)
    defaults.set(sanitized.lineSpacing, forKey: TheaterSettingsKey.subtitleLineSpacing)
    defaults.set(sanitized.cueSpacing, forKey: TheaterSettingsKey.subtitleCueSpacing)
    defaults.set(sanitized.bottomOffsetPercent, forKey: TheaterSettingsKey.subtitleBottomOffsetPercent)
    defaults.set(sanitized.horizontalAlignment.rawValue, forKey: TheaterSettingsKey.subtitleHorizontalAlignment)
    defaults.set(sanitized.overrideEmbeddedStyles, forKey: TheaterSettingsKey.subtitleOverrideEmbeddedStyles)
  }

  private func nearestLegacyFontSizeOption(for points: Double) -> SubtitleFontSizeOption {
    SubtitleFontSizeOption.allCases.min {
      abs(Double($0.pointSize) - points) < abs(Double($1.pointSize) - points)
    } ?? .medium
  }

  private func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
    guard value.isFinite else { return range.lowerBound }
    return min(max(value, range.lowerBound), range.upperBound)
  }

  private func normalizedHex(_ hex: String, fallback: String) -> String {
    AccentRGB.parse(hex: hex)?.hexString ?? fallback
  }
}

/// 字幕样式响应式存储（跨设置窗口与所有播放器窗口实时同步）
@Observable
@MainActor
final class SubtitleAppearanceStore {
  static let shared = SubtitleAppearanceStore()

  var configuration: SubtitleStyleConfiguration {
    didSet {
      let sanitized = configuration.clampedValues()
      if sanitized != configuration {
        configuration = sanitized
      }
      if sanitized != oldValue {
        sanitized.save(to: defaults)
      }
    }
  }

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.configuration = SubtitleStyleConfiguration.load(from: defaults)
  }

  func resetToDefaults() {
    configuration = .default
  }

  func applyFontSizePreset(_ option: SubtitleFontSizeOption) {
    configuration.fontSizePoints = Double(option.pointSize)
  }

  var matchingFontSizePreset: SubtitleFontSizeOption? {
    SubtitleFontSizeOption.allCases.first {
      abs(Double($0.pointSize) - configuration.fontSizePoints) < 0.5
    }
  }
}
