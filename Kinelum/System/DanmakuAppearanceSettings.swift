import Foundation
import Observation

nonisolated enum DanmakuSettingsKey {
  static let isEnabled = "Kinelum.danmakuEnabled"
  static let opacity = "Kinelum.danmakuOpacity"
  static let fontSizePoints = "Kinelum.danmakuFontSizePoints"
  static let fontWeight = "Kinelum.danmakuFontWeight"
  static let speedMultiplier = "Kinelum.danmakuSpeedMultiplier"
  static let displayAreaPercent = "Kinelum.danmakuDisplayAreaPercent"
  static let maxOnScreenCount = "Kinelum.danmakuMaxOnScreenCount"
  static let allowOverlap = "Kinelum.danmakuAllowOverlap"
  static let showScroll = "Kinelum.danmakuShowScroll"
  static let showTop = "Kinelum.danmakuShowTop"
  static let showBottom = "Kinelum.danmakuShowBottom"
  static let showColored = "Kinelum.danmakuShowColored"
  static let blockedKeywords = "Kinelum.danmakuBlockedKeywords"
}

nonisolated enum DanmakuSettingsDefaults {
  /// 全局默认关闭；用户手动切换后持久化，下次播放按记忆状态处理
  static let isEnabled: Bool = false
  static let opacity: Double = 0.85
  static let fontSizePoints: Double = 20.0
  static let fontWeight: String = SubtitleFontWeightOption.semibold.rawValue
  static let speedMultiplier: Double = 1.0
  static let displayAreaPercent: Int = 50
  static let maxOnScreenCount: Int = 60
  static let allowOverlap: Bool = false
  static let showScroll: Bool = true
  static let showTop: Bool = true
  static let showBottom: Bool = true
  static let showColored: Bool = true
  static let blockedKeywords: [String] = []
}

nonisolated struct DanmakuConfiguration: Codable, Equatable, Sendable {
  var opacity: Double
  var fontSizePoints: Double
  var fontWeightRaw: String
  var speedMultiplier: Double
  var displayAreaPercent: Int
  var maxOnScreenCount: Int
  var allowOverlap: Bool
  var showScroll: Bool
  var showTop: Bool
  var showBottom: Bool
  var showColored: Bool
  var blockedKeywords: [String]

  static let `default` = DanmakuConfiguration(
    opacity: DanmakuSettingsDefaults.opacity,
    fontSizePoints: DanmakuSettingsDefaults.fontSizePoints,
    fontWeightRaw: DanmakuSettingsDefaults.fontWeight,
    speedMultiplier: DanmakuSettingsDefaults.speedMultiplier,
    displayAreaPercent: DanmakuSettingsDefaults.displayAreaPercent,
    maxOnScreenCount: DanmakuSettingsDefaults.maxOnScreenCount,
    allowOverlap: DanmakuSettingsDefaults.allowOverlap,
    showScroll: DanmakuSettingsDefaults.showScroll,
    showTop: DanmakuSettingsDefaults.showTop,
    showBottom: DanmakuSettingsDefaults.showBottom,
    showColored: DanmakuSettingsDefaults.showColored,
    blockedKeywords: DanmakuSettingsDefaults.blockedKeywords
  )

  var fontWeight: SubtitleFontWeightOption {
    get { SubtitleFontWeightOption(rawValue: fontWeightRaw) ?? .semibold }
    set { fontWeightRaw = newValue.rawValue }
  }

  /// 判断两份配置变更是否需要重新执行过滤
  func hasDifferentFilterRules(from other: DanmakuConfiguration) -> Bool {
    showScroll != other.showScroll
      || showTop != other.showTop
      || showBottom != other.showBottom
      || showColored != other.showColored
      || blockedKeywords != other.blockedKeywords
  }

  func clamped() -> DanmakuConfiguration {
    let allowedAreas: Set<Int> = [25, 50, 75, 100]
    let validArea = allowedAreas.contains(displayAreaPercent) ? displayAreaPercent : 50
    return DanmakuConfiguration(
      opacity: min(max(opacity, 0.20), 1.00),
      fontSizePoints: min(max(fontSizePoints, 14.0), 32.0),
      fontWeightRaw: SubtitleFontWeightOption(rawValue: fontWeightRaw)?.rawValue ?? DanmakuSettingsDefaults.fontWeight,
      speedMultiplier: min(max(speedMultiplier, 0.5), 2.0),
      displayAreaPercent: validArea,
      maxOnScreenCount: max(maxOnScreenCount, 0),
      allowOverlap: allowOverlap,
      showScroll: showScroll,
      showTop: showTop,
      showBottom: showBottom,
      showColored: showColored,
      blockedKeywords: blockedKeywords
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    )
  }
}

/// 弹幕全局开关与外观/过滤偏好存储（自动持久化至 UserDefaults）
@Observable
@MainActor
final class DanmakuAppearanceStore {
  static let shared = DanmakuAppearanceStore()

  private let defaults: UserDefaults
  private var isLoading = false

  var isEnabled: Bool {
    didSet {
      guard !isLoading, isEnabled != oldValue else { return }
      defaults.set(isEnabled, forKey: DanmakuSettingsKey.isEnabled)
    }
  }

  var configuration: DanmakuConfiguration {
    didSet {
      guard !isLoading else { return }
      let clamped = configuration.clamped()
      if clamped != configuration {
        isLoading = true
        configuration = clamped
        isLoading = false
      }
      persistConfiguration(clamped)
    }
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.isLoading = true
    self.isEnabled = defaults.object(forKey: DanmakuSettingsKey.isEnabled) as? Bool
      ?? DanmakuSettingsDefaults.isEnabled
    self.configuration = Self.loadConfiguration(from: defaults)
    self.isLoading = false
  }

  func resetAppearanceToDefaults() {
    let currentBlocked = configuration.blockedKeywords
    var next = DanmakuConfiguration.default
    next.blockedKeywords = currentBlocked
    configuration = next
  }

  func addBlockedKeyword(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    if configuration.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
      return false
    }
    var next = configuration
    next.blockedKeywords.append(trimmed)
    configuration = next
    return true
  }

  func removeBlockedKeyword(_ keyword: String) {
    var next = configuration
    next.blockedKeywords.removeAll { $0 == keyword }
    configuration = next
  }

  private func persistConfiguration(_ config: DanmakuConfiguration) {
    defaults.set(config.opacity, forKey: DanmakuSettingsKey.opacity)
    defaults.set(config.fontSizePoints, forKey: DanmakuSettingsKey.fontSizePoints)
    defaults.set(config.fontWeightRaw, forKey: DanmakuSettingsKey.fontWeight)
    defaults.set(config.speedMultiplier, forKey: DanmakuSettingsKey.speedMultiplier)
    defaults.set(config.displayAreaPercent, forKey: DanmakuSettingsKey.displayAreaPercent)
    defaults.set(config.maxOnScreenCount, forKey: DanmakuSettingsKey.maxOnScreenCount)
    defaults.set(config.allowOverlap, forKey: DanmakuSettingsKey.allowOverlap)
    defaults.set(config.showScroll, forKey: DanmakuSettingsKey.showScroll)
    defaults.set(config.showTop, forKey: DanmakuSettingsKey.showTop)
    defaults.set(config.showBottom, forKey: DanmakuSettingsKey.showBottom)
    defaults.set(config.showColored, forKey: DanmakuSettingsKey.showColored)
    if let data = try? JSONEncoder().encode(config.blockedKeywords),
       let json = String(data: data, encoding: .utf8)
    {
      defaults.set(json, forKey: DanmakuSettingsKey.blockedKeywords)
    }
  }

  private static func loadConfiguration(from defaults: UserDefaults) -> DanmakuConfiguration {
    let blocked: [String] = {
      guard let json = defaults.string(forKey: DanmakuSettingsKey.blockedKeywords),
            let data = json.data(using: .utf8),
            let list = try? JSONDecoder().decode([String].self, from: data)
      else {
        return DanmakuSettingsDefaults.blockedKeywords
      }
      return list
    }()

    return DanmakuConfiguration(
      opacity: defaults.object(forKey: DanmakuSettingsKey.opacity) as? Double ?? DanmakuSettingsDefaults.opacity,
      fontSizePoints: defaults.object(forKey: DanmakuSettingsKey.fontSizePoints) as? Double ?? DanmakuSettingsDefaults.fontSizePoints,
      fontWeightRaw: defaults.string(forKey: DanmakuSettingsKey.fontWeight) ?? DanmakuSettingsDefaults.fontWeight,
      speedMultiplier: defaults.object(forKey: DanmakuSettingsKey.speedMultiplier) as? Double ?? DanmakuSettingsDefaults.speedMultiplier,
      displayAreaPercent: defaults.object(forKey: DanmakuSettingsKey.displayAreaPercent) as? Int ?? DanmakuSettingsDefaults.displayAreaPercent,
      maxOnScreenCount: defaults.object(forKey: DanmakuSettingsKey.maxOnScreenCount) as? Int ?? DanmakuSettingsDefaults.maxOnScreenCount,
      allowOverlap: defaults.object(forKey: DanmakuSettingsKey.allowOverlap) as? Bool ?? DanmakuSettingsDefaults.allowOverlap,
      showScroll: defaults.object(forKey: DanmakuSettingsKey.showScroll) as? Bool ?? DanmakuSettingsDefaults.showScroll,
      showTop: defaults.object(forKey: DanmakuSettingsKey.showTop) as? Bool ?? DanmakuSettingsDefaults.showTop,
      showBottom: defaults.object(forKey: DanmakuSettingsKey.showBottom) as? Bool ?? DanmakuSettingsDefaults.showBottom,
      showColored: defaults.object(forKey: DanmakuSettingsKey.showColored) as? Bool ?? DanmakuSettingsDefaults.showColored,
      blockedKeywords: blocked
    ).clamped()
  }
}
