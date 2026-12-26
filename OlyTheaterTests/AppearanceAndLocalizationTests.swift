#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import Foundation
@testable import OlyTheater
import SwiftUI
import Testing

struct AppearanceAndLocalizationTests {
  @Test @MainActor func appearanceDefaultsToAutoAndMapsColorSchemes() {
    #expect(TheaterSettingsDefaults.appearanceMode == AppearanceMode.auto.rawValue)
    #expect(AppearanceMode.allCases == [.auto, .light, .dark])
    #expect(AppearanceMode.auto.preferredColorScheme == nil)
    #expect(AppearanceMode.light.preferredColorScheme == .light)
    #expect(AppearanceMode.dark.preferredColorScheme == .dark)

    #if canImport(AppKit)
    #expect(TheaterAppearanceController.nsAppearance(for: .auto) == nil)
    #expect(TheaterAppearanceController.nsAppearance(for: .light)?.name == .aqua)
    #expect(TheaterAppearanceController.nsAppearance(for: .dark)?.name == .darkAqua)
    #endif
  }

  @Test func supportsAllElevenRequestedLanguagesAndMatchesSystemPreferredLocales() {
    let expectedCodes = [
      "en", "fr", "es", "pt", "de", "it",
      "zh-Hans", "zh-Hant", "ja", "ko", "vi",
    ]
    #expect(AppLanguage.concreteLanguages.map(\.rawValue) == expectedCodes)

    #expect(AppLanguage.match(preferredLanguages: ["zh-Hans-CN"]) == .simplifiedChinese)
    #expect(AppLanguage.match(preferredLanguages: ["zh-TW"]) == .traditionalChinese)
    #expect(AppLanguage.match(preferredLanguages: ["zh-HK"]) == .traditionalChinese)
    #expect(AppLanguage.match(preferredLanguages: ["pt-BR"]) == .portuguese)
    #expect(AppLanguage.match(preferredLanguages: ["vi-VN"]) == .vietnamese)
    #expect(AppLanguage.match(preferredLanguages: ["ja-JP"]) == .japanese)
    #expect(AppLanguage.match(preferredLanguages: ["ko-KR"]) == .korean)
    #expect(AppLanguage.match(preferredLanguages: ["de-DE"]) == .german)
    #expect(AppLanguage.match(preferredLanguages: ["fr-FR"]) == .french)
    #expect(AppLanguage.match(preferredLanguages: ["es-MX"]) == .spanish)
    #expect(AppLanguage.match(preferredLanguages: ["it-IT"]) == .italian)
    #expect(AppLanguage.effective(for: .system, preferredLanguages: ["xx-YY"]) == .english)

    #expect(AppLanguage.simplifiedChinese.relayLanguageCode == "zh-CN")
    #expect(AppLanguage.traditionalChinese.relayLanguageCode == "zh-TW")
    #expect(AppLanguage.japanese.relayLanguageCode == "ja-JP")
    #expect(AppLanguage.korean.relayLanguageCode == "ko-KR")
    #expect(AppLanguage.vietnamese.relayLanguageCode == "vi-VN")
  }

  @Test func l10nResolvesAllElevenLanguagesInAppBundle() {
    let expectedSettings: [AppLanguage: String] = [
      .english: "Settings",
      .french: "Réglages",
      .spanish: "Ajustes",
      .portuguese: "Configurações",
      .german: "Einstellungen",
      .italian: "Impostazioni",
      .simplifiedChinese: "设置",
      .traditionalChinese: "設定",
      .japanese: "設定",
      .korean: "설정",
      .vietnamese: "Cài đặt",
    ]

    for (language, expected) in expectedSettings {
      #expect(L10n.t("Settings", language: language) == expected)
    }

    #expect(L10n.t("Auto", language: .simplifiedChinese) == "自动")
    #expect(L10n.t("Light", language: .simplifiedChinese) == "亮色")
    #expect(L10n.t("Dark", language: .simplifiedChinese) == "暗色")
    #expect(L10n.t("Auto", language: .japanese) == "自動")
    #expect(L10n.t("Light", language: .korean) == "라이트")
    #expect(L10n.t("Dark", language: .vietnamese) == "Tối")
  }

  @Test func l10nReadsSelectedLanguageFromUserDefaults() throws {
    let suiteName = "OlyTheaterL10nTest-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    defaults.set(AppLanguage.simplifiedChinese.rawValue, forKey: TheaterSettingsKey.appLanguage)
    #expect(L10n.currentLanguage(in: defaults) == .simplifiedChinese)
    #expect(L10n.t("Appearance", defaults: defaults) == "外观")

    defaults.set(AppLanguage.french.rawValue, forKey: TheaterSettingsKey.appLanguage)
    #expect(L10n.currentLanguage(in: defaults) == .french)
    #expect(L10n.t("Appearance", defaults: defaults) == "Apparence")
  }

  @Test func dynamicThemeColorProviderCanRunOffMainActor() async throws {
    let light = (r: 0.9, g: 0.9, b: 0.9, a: 1.0)
    let dark = (r: 0.1, g: 0.1, b: 0.1, a: 1.0)

    #if canImport(UIKit)
    let color = TheaterTheme.makePlatformDynamicColor(light: light, dark: dark)
    let isDarkMatch = await Task.detached {
      var red: CGFloat = 0
      color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        .getRed(&red, green: nil, blue: nil, alpha: nil)
      return abs(red - 0.1) < 0.01
    }.value
    #expect(isDarkMatch)
    #elseif canImport(AppKit)
    let color = TheaterTheme.makePlatformDynamicColor(light: light, dark: dark)
    let darkAppearance = try #require(NSAppearance(named: .darkAqua))
    let isDarkMatch = await Task.detached {
      var matched = false
      darkAppearance.performAsCurrentDrawingAppearance {
        var red: CGFloat = 0
        color.usingColorSpace(.sRGB)?.getRed(&red, green: nil, blue: nil, alpha: nil)
        matched = abs(red - 0.1) < 0.01
      }
      return matched
    }.value
    #expect(isDarkMatch)
    #endif
  }

  @Test func accentPresetsAndCustomHexPaletteRoundTripProperly() throws {
    #expect(TheaterSettingsDefaults.accentPreset == ThemeAccentPreset.ocean.rawValue)
    #expect(ThemeAccentPreset.builtInPresets.count == 8)

    let parsed = try #require(AccentRGB.parse(hex: "#ff6b35"))
    #expect(parsed.hexString == "#FF6B35")
    #expect(AccentRGB.parse(hex: "invalid") == nil)

    let resolvedCustom = ThemeAccentPreset.resolvedRGB(
      presetRaw: ThemeAccentPreset.custom.rawValue,
      customHex: "#12AB89"
    )
    #expect(resolvedCustom.hexString == "#12AB89")

    let fallbackFromInvalidCustom = ThemeAccentPreset.resolvedRGB(
      presetRaw: ThemeAccentPreset.custom.rawValue,
      customHex: "not-a-hex"
    )
    #expect(fallbackFromInvalidCustom == ThemeAccentPreset.ocean.defaultRGB)

    #expect(L10n.t("Accent Color", language: .simplifiedChinese) == "主题色")
    #expect(L10n.t("Custom Color", language: .simplifiedChinese) == "调色板自取")
    #expect(L10n.t("Accent Color", language: .japanese) == "アクセントカラー")
    #expect(L10n.t("Accent Color", language: .korean) == "강조 색상")
    #expect(L10n.t("Accent Color", language: .vietnamese) == "Màu chủ đạo")
  }
}
