import Foundation

nonisolated enum L10n {
  /// Effective concrete language resolved from persisted preference and system locale.
  static var currentLanguage: AppLanguage {
    currentLanguage(in: .standard)
  }

  static func currentLanguage(in defaults: UserDefaults) -> AppLanguage {
    let raw = defaults.string(forKey: TheaterSettingsKey.appLanguage) ?? TheaterSettingsDefaults.appLanguage
    let selection = AppLanguage(rawValue: raw) ?? .system
    return AppLanguage.effective(for: selection)
  }

  static func t(_ key: String) -> String {
    string(key, language: currentLanguage)
  }

  static func t(_ key: String, defaults: UserDefaults) -> String {
    string(key, language: currentLanguage(in: defaults))
  }

  static func t(_ key: String, language: AppLanguage) -> String {
    string(key, language: language)
  }

  static func format(_ key: String, _ arguments: CVarArg...) -> String {
    format(key, language: currentLanguage, arguments: arguments)
  }

  static func format(_ key: String, language: AppLanguage, arguments: [CVarArg]) -> String {
    let template = string(key, language: language)
    let locale = Locale(identifier: language.bundleCode ?? "en")
    return String(format: template, locale: locale, arguments: arguments)
  }

  static func string(_ key: String, language: AppLanguage) -> String {
    let effective = AppLanguage.effective(for: language)
    guard let code = effective.bundleCode, let bundle = localizedBundle(for: code) else {
      return Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
    return bundle.localizedString(forKey: key, value: key, table: nil)
  }

  static func syncSystemLanguagePreference(for selection: AppLanguage) {
    if let code = selection.bundleCode {
      UserDefaults.standard.set([code], forKey: "AppleLanguages")
    } else {
      UserDefaults.standard.removeObject(forKey: "AppleLanguages")
    }
  }

  private static func localizedBundle(for code: String) -> Bundle? {
    bundleLock.lock()
    defer { bundleLock.unlock() }
    if let cached = cachedBundles[code] {
      return cached
    }
    guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
          let bundle = Bundle(path: path)
    else {
      return nil
    }
    cachedBundles[code] = bundle
    return bundle
  }

  nonisolated(unsafe) private static var cachedBundles: [String: Bundle] = [:]
  private static let bundleLock = NSLock()
}
