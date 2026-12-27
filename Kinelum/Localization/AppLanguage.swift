import Foundation

nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
  case system
  case english = "en"
  case french = "fr"
  case spanish = "es"
  case portuguese = "pt"
  case german = "de"
  case italian = "it"
  case simplifiedChinese = "zh-Hans"
  case traditionalChinese = "zh-Hant"
  case japanese = "ja"
  case korean = "ko"
  case vietnamese = "vi"

  var id: String { rawValue }

  /// Native name shown in the language selector.
  var displayName: String {
    switch self {
    case .system: L10n.t("Follow System")
    case .english: "English"
    case .french: "Français"
    case .spanish: "Español"
    case .portuguese: "Português"
    case .german: "Deutsch"
    case .italian: "Italiano"
    case .simplifiedChinese: "简体中文"
    case .traditionalChinese: "繁體中文"
    case .japanese: "日本語"
    case .korean: "한국어"
    case .vietnamese: "Tiếng Việt"
    }
  }

  /// Localized English-keyed name for subtitles or accessibility.
  var localizedName: String {
    switch self {
    case .system: L10n.t("Follow System")
    case .english: L10n.t("English")
    case .french: L10n.t("French")
    case .spanish: L10n.t("Spanish")
    case .portuguese: L10n.t("Portuguese")
    case .german: L10n.t("German")
    case .italian: L10n.t("Italian")
    case .simplifiedChinese: L10n.t("Simplified Chinese")
    case .traditionalChinese: L10n.t("Traditional Chinese")
    case .japanese: L10n.t("Japanese")
    case .korean: L10n.t("Korean")
    case .vietnamese: L10n.t("Vietnamese")
    }
  }

  /// All 11 supported concrete languages excluding `.system`.
  static let concreteLanguages: [AppLanguage] = allCases.filter { $0 != .system }

  var bundleCode: String? {
    self == .system ? nil : rawValue
  }

  var locale: Locale {
    let resolved = Self.effective(for: self)
    return Locale(identifier: resolved.rawValue)
  }

  /// Normalized TMDB / OlyTheaterRelay cache-bucket language code.
  var relayLanguageCode: String {
    switch Self.effective(for: self) {
    case .system, .english: "en-US"
    case .french: "fr-FR"
    case .spanish: "es-ES"
    case .portuguese: "pt-BR"
    case .german: "de-DE"
    case .italian: "it-IT"
    case .simplifiedChinese: "zh-CN"
    case .traditionalChinese: "zh-TW"
    case .japanese: "ja-JP"
    case .korean: "ko-KR"
    case .vietnamese: "vi-VN"
    }
  }

  /// Resolves the effective concrete language for the current user selection.
  static func effective(
    for selection: AppLanguage,
    preferredLanguages: [String] = Locale.preferredLanguages
  ) -> AppLanguage {
    if selection != .system { return selection }
    return match(preferredLanguages: preferredLanguages) ?? .english
  }

  /// Matches system preferred languages to the closest supported language.
  static func match(preferredLanguages: [String]) -> AppLanguage? {
    for identifier in preferredLanguages {
      let lower = identifier.lowercased()
      if lower.hasPrefix("zh") {
        if lower.contains("hant") || lower.contains("-tw") || lower.contains("-hk") || lower.contains("-mo") {
          return .traditionalChinese
        }
        return .simplifiedChinese
      }
      if lower.hasPrefix("en") { return .english }
      if lower.hasPrefix("fr") { return .french }
      if lower.hasPrefix("es") { return .spanish }
      if lower.hasPrefix("pt") { return .portuguese }
      if lower.hasPrefix("de") { return .german }
      if lower.hasPrefix("it") { return .italian }
      if lower.hasPrefix("ja") { return .japanese }
      if lower.hasPrefix("ko") { return .korean }
      if lower.hasPrefix("vi") { return .vietnamese }
    }
    return nil
  }
}
