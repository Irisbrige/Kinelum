import CoreText
import Foundation
import OlyPlaybackCore
import OlyPlaybackModel
@testable import OlyTheater
import SwiftUI
import Testing
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@Suite(.serialized)
struct SubtitleAppearanceSettingsTests {
  private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
    let suiteName = "OlyTheaterSubtitleStyleTest-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    return (defaults, suiteName)
  }

  @Test func defaultConfigurationMapsCleanlyToEngineStyle() {
    let style = SubtitleStyleConfiguration.default.engineStyle
    #expect(style.fontSizePoints == 20.0)
    #expect(style.isBold == true)
    #expect(style.textColorHex == "#FFFFFF")
    #expect(style.backgroundColorHex == "#000000")
    #expect(abs(style.backgroundOpacity - 0.62) < 0.001)
    #expect(style.edgeStyle == .shadow)
    #expect(style.horizontalAlignment == .center)
    #expect(style.horizontalAlignment.mpvAlignX == "center")
    #expect(style.mpvFontSize == 48.0)
    #expect(style.mpvVerticalPosition == 94.0)
    #expect(style.overrideEmbeddedStyles == false)
  }

  @Test func migratesLegacySubtitleFontSizeOptionWhenPointsKeyIsMissing() throws {
    let (defaults, suiteName) = try makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    defaults.set(SubtitleFontSizeOption.extraLarge.rawValue, forKey: TheaterSettingsKey.subtitleFontSize)
    defaults.set(0.35, forKey: TheaterSettingsKey.subtitleBackgroundOpacity)

    let loaded = SubtitleStyleConfiguration.load(from: defaults)
    #expect(loaded.fontSizePoints == Double(SubtitleFontSizeOption.extraLarge.pointSize))
    #expect(abs(loaded.backgroundOpacity - 0.35) < 0.001)
  }

  @Test func clampsOutOfRangeValuesAndNormalizesHexColors() throws {
    let (defaults, suiteName) = try makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let invalid = SubtitleStyleConfiguration(
      fontFamily: .rounded,
      fontWeight: .regular,
      fontSizePoints: 120,
      textColorHex: "not-a-color",
      textOpacity: 5.0,
      edgeStyle: .outline,
      backgroundColorHex: "bad",
      backgroundOpacity: -0.5,
      backgroundCornerRadius: 99,
      paddingHorizontal: 1,
      paddingVertical: 100,
      letterSpacing: 30,
      lineSpacing: -8,
      cueSpacing: 99,
      bottomOffsetPercent: 80,
      horizontalAlignment: .trailing,
      overrideEmbeddedStyles: true
    )

    invalid.save(to: defaults)
    let loaded = SubtitleStyleConfiguration.load(from: defaults)
    #expect(loaded.fontFamily == .rounded)
    #expect(loaded.fontWeight == .regular)
    #expect(loaded.fontSizePoints == SubtitleStyleConfiguration.fontSizeRange.upperBound)
    #expect(loaded.textColorHex == "#FFFFFF")
    #expect(loaded.textOpacity == SubtitleStyleConfiguration.textOpacityRange.upperBound)
    #expect(loaded.edgeStyle == .outline)
    #expect(loaded.backgroundColorHex == "#000000")
    #expect(loaded.backgroundOpacity == SubtitleStyleConfiguration.backgroundOpacityRange.lowerBound)
    #expect(loaded.backgroundCornerRadius == SubtitleStyleConfiguration.cornerRadiusRange.upperBound)
    #expect(loaded.paddingHorizontal == SubtitleStyleConfiguration.paddingHorizontalRange.lowerBound)
    #expect(loaded.paddingVertical == SubtitleStyleConfiguration.paddingVerticalRange.upperBound)
    #expect(loaded.letterSpacing == SubtitleStyleConfiguration.letterSpacingRange.upperBound)
    #expect(loaded.lineSpacing == SubtitleStyleConfiguration.lineSpacingRange.lowerBound)
    #expect(loaded.cueSpacing == SubtitleStyleConfiguration.cueSpacingRange.upperBound)
    #expect(loaded.bottomOffsetPercent == SubtitleStyleConfiguration.bottomOffsetPercentRange.upperBound)
    #expect(loaded.horizontalAlignment == .trailing)
    #expect(loaded.overrideEmbeddedStyles == true)
  }

  @Test @MainActor func storePersistsUpdatesPresetsAndResetsToDefaults() throws {
    let (defaults, suiteName) = try makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = SubtitleAppearanceStore(defaults: defaults)
    store.applyFontSizePreset(.large)
    #expect(store.matchingFontSizePreset == .large)
    #expect(store.configuration.fontSizePoints == Double(SubtitleFontSizeOption.large.pointSize))

    store.configuration.fontFamily = .monospaced
    store.configuration.textColorHex = "#ffe066"
    store.configuration.backgroundColorHex = "#1e222b"
    store.configuration.backgroundOpacity = 0.88
    store.configuration.letterSpacing = 1.5
    store.configuration.lineSpacing = 8
    store.configuration.cueSpacing = 10
    store.configuration.bottomOffsetPercent = 18
    store.configuration.horizontalAlignment = .leading
    store.configuration.overrideEmbeddedStyles = true

    let reloaded = SubtitleStyleConfiguration.load(from: defaults)
    #expect(reloaded.fontFamily == .monospaced)
    #expect(reloaded.textColorHex == "#FFE066")
    #expect(reloaded.backgroundColorHex == "#1E222B")
    #expect(abs(reloaded.backgroundOpacity - 0.88) < 0.001)
    #expect(reloaded.letterSpacing == 1.5)
    #expect(reloaded.lineSpacing == 8)
    #expect(reloaded.cueSpacing == 10)
    #expect(reloaded.bottomOffsetPercent == 18)
    #expect(reloaded.horizontalAlignment == .leading)
    #expect(reloaded.overrideEmbeddedStyles == true)

    store.resetToDefaults()
    #expect(store.configuration == .default)
    #expect(SubtitleStyleConfiguration.load(from: defaults) == .default)
  }

  @Test @MainActor func storeClampsAndPersistsOutOfRangeDirectMutation() throws {
    let (defaults, suiteName) = try makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = SubtitleAppearanceStore(defaults: defaults)
    store.configuration.fontSizePoints = 200
    #expect(store.configuration.fontSizePoints == SubtitleStyleConfiguration.fontSizeRange.upperBound)
    #expect(SubtitleStyleConfiguration.load(from: defaults).fontSizePoints == SubtitleStyleConfiguration.fontSizeRange.upperBound)
  }

  @Test func mpvHexColorEncodesAlphaAndFallbackCorrectly() {
    #expect(SubtitleStyle.mpvHexColor(rgbHex: "#FFE066", opacity: 1.0) == "#FFFFE066")
    #expect(SubtitleStyle.mpvHexColor(rgbHex: "000000", opacity: 0.0) == "#00000000")
    #expect(SubtitleStyle.mpvHexColor(rgbHex: "#1e222b", opacity: 0.5) == "#801E222B")
    #expect(SubtitleStyle.mpvHexColor(rgbHex: "invalid", opacity: 2.0) == "#FFFFFFFF")
  }

  @Test func systemStylesDoNotForceFontconfigAliasesForMPV() {
    #expect(SubtitleFontFamily.system.mpvFontFamily == nil)
    #expect(SubtitleFontFamily.rounded.mpvFontFamily == nil)
    #expect(SubtitleFontFamily.serif.mpvFontFamily == nil)
    #expect(SubtitleFontFamily.monospaced.mpvFontFamily == nil)
    if SubtitleFontFamily.pingFang.isAvailableOnCurrentPlatform {
      #expect(SubtitleFontFamily.pingFang.mpvFontFamily == "PingFang SC")
      let resolved = SubtitleFontFamily.resolvePostScriptFontName(family: "PingFang SC", targetWeight: .semibold)
      #expect(resolved != nil)
      #expect(resolved?.contains("PingFang") == true)
    }
  }

  @Test func subtitleBottomSafeAreaIsIgnoredOnlyInIOSLandscape() {
    // iOS 竖屏：保留底部安全区（verticalOffset == 0）
    let portraitHidden = TheaterPlayerOverlays.subtitleOverlayMetrics(
      containerSize: CGSize(width: 390, height: 751),
      bottomSafeAreaInset: 34,
      bottomOffsetPercent: 0,
      shouldShowChrome: false,
      isLandscapePhone: false,
      isIOS: true
    )
    #expect(portraitHidden.verticalOffset == 0)
    #expect(portraitHidden.effectiveBottomPadding == 18)

    // iOS 横屏（控制栏隐藏）：忽略底部安全区（verticalOffset == 21，底部留白按物理底边计算）
    let landscapeHidden = TheaterPlayerOverlays.subtitleOverlayMetrics(
      containerSize: CGSize(width: 844, height: 369),
      bottomSafeAreaInset: 21,
      bottomOffsetPercent: 0,
      shouldShowChrome: false,
      isLandscapePhone: true,
      isIOS: true
    )
    #expect(landscapeHidden.verticalOffset == 21)
    #expect(landscapeHidden.effectiveBottomPadding == 12)

    // iOS 横屏（设置 10% 偏移）：参考高度含安全区（369 + 21 = 390 -> 39pt）
    let landscapeOffset = TheaterPlayerOverlays.subtitleOverlayMetrics(
      containerSize: CGSize(width: 844, height: 369),
      bottomSafeAreaInset: 21,
      bottomOffsetPercent: 10,
      shouldShowChrome: false,
      isLandscapePhone: true,
      isIOS: true
    )
    #expect(landscapeOffset.verticalOffset == 21)
    #expect(abs(landscapeOffset.effectiveBottomPadding - 39) < 0.001)

    // iOS 横屏（控制栏显示）：避让进度条（46 + 21 = 67，再向下 offset 21 => 位于进度条上方 46pt）
    let landscapeChrome = TheaterPlayerOverlays.subtitleOverlayMetrics(
      containerSize: CGSize(width: 844, height: 369),
      bottomSafeAreaInset: 21,
      bottomOffsetPercent: 0,
      shouldShowChrome: true,
      isLandscapePhone: true,
      isIOS: true
    )
    #expect(landscapeChrome.verticalOffset == 21)
    #expect(landscapeChrome.effectiveBottomPadding == 67)

    // iPad 横屏（verticalSizeClass 非 compact，但宽高为横屏）：同样忽略底部安全区
    let ipadLandscape = TheaterPlayerOverlays.subtitleOverlayMetrics(
      containerSize: CGSize(width: 1194, height: 814),
      bottomSafeAreaInset: 20,
      bottomOffsetPercent: 0,
      shouldShowChrome: false,
      isLandscapePhone: false,
      isIOS: true
    )
    #expect(ipadLandscape.verticalOffset == 20)
    #expect(ipadLandscape.effectiveBottomPadding == 18)

    // macOS：始终不应用 iOS 安全区偏移
    let mac = TheaterPlayerOverlays.subtitleOverlayMetrics(
      containerSize: CGSize(width: 1280, height: 720),
      bottomSafeAreaInset: 20,
      bottomOffsetPercent: 0,
      shouldShowChrome: false,
      isLandscapePhone: false,
      isIOS: false
    )
    #expect(mac.verticalOffset == 0)
    #expect(mac.effectiveBottomPadding == 18)
  }

  @Test func platformContentScaleMatchesScreenClass() {
    #expect(TheaterPlayerOverlays.platformContentScale(isIOS: false, isPhone: false) == 1.0)
    #expect(TheaterPlayerOverlays.platformContentScale(isIOS: true, isPhone: true) == 0.60)
    #expect(TheaterPlayerOverlays.platformContentScale(isIOS: true, isPhone: false) == 0.85)

    let phoneMetrics = TheaterPlayerOverlays.subtitleOverlayMetrics(
      containerSize: CGSize(width: 844, height: 369),
      bottomSafeAreaInset: 21,
      bottomOffsetPercent: 6,
      shouldShowChrome: false,
      isLandscapePhone: true,
      isIOS: true,
      isPhone: true
    )
    #expect(abs(phoneMetrics.contentScale - 0.60) < 0.001)
    #expect(abs(20.0 * phoneMetrics.contentScale - 12.0) < 0.001)
  }

  #if os(macOS)
  @Test @MainActor func mpvBridgesDualLongTextSubtitlesToOverlayOnMacOS() async throws {
    let mkvURL = URL(fileURLWithPath: "/tmp/test_dual_sub.mkv")
    guard FileManager.default.fileExists(atPath: mkvURL.path) else { return }

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    let engine = MPVPlaybackEngine()
    window.contentView = engine.makeVideoHostView()
    defer {
      engine.stopAndUnload()
      window.close()
    }

    var primaryCues: [SubtitleCue] = []
    var secondaryCues: [SubtitleCue] = []
    engine.onEmbeddedSubtitleCuesUpdate = { cues in
      if !cues.isEmpty { primaryCues = cues }
    }
    engine.onSecondaryEmbeddedSubtitleCuesUpdate = { cues in
      if !cues.isEmpty { secondaryCues = cues }
    }

    _ = try await engine.load(
      source: PlaybackSource(url: mkvURL, preferredBackend: .mpv),
      initialRotation: .degrees0,
      startTime: nil
    )
    #expect(engine.embeddedSubtitleTracks.count >= 2)
    engine.selectEmbeddedSubtitleTrack(id: engine.embeddedSubtitleTracks[0].id)
    engine.selectSecondaryEmbeddedSubtitleTrack(id: engine.embeddedSubtitleTracks[1].id)
    engine.play()
    try await Task.sleep(for: .milliseconds(800))

    #expect(primaryCues.first?.text.contains("今晚的星空真美") == true)
    #expect(secondaryCues.first?.text.contains("extraordinarily bright tonight") == true)
  }
  #endif

  #if os(iOS)
  @Test @MainActor func mpvBridgesChineseTextSubtitlesToOverlayOnIOS() async throws {
    let mkvURL = URL(fileURLWithPath: "/tmp/test_sub.mkv")
    guard FileManager.default.fileExists(atPath: mkvURL.path) else { return }

    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
    let vc = UIViewController()
    vc.view.frame = window.bounds
    window.rootViewController = vc
    window.makeKeyAndVisible()

    let engine = MPVPlaybackEngine()
    let host = engine.makeVideoHostView()
    host.frame = window.bounds
    vc.view.addSubview(host)

    var receivedCues: [SubtitleCue] = []
    engine.onEmbeddedSubtitleCuesUpdate = { cues in
      if !cues.isEmpty {
        receivedCues = cues
      }
    }

    _ = try await engine.load(
      source: PlaybackSource(url: mkvURL, preferredBackend: .mpv),
      initialRotation: .degrees0,
      startTime: nil
    )
    if let subID = engine.embeddedSubtitleTracks.first?.id {
      engine.selectEmbeddedSubtitleTrack(id: subID)
    }
    engine.play()
    try await Task.sleep(for: .milliseconds(900))
    #expect(receivedCues.first?.text.contains("今晚的星空真美") == true)

    engine.stopAndUnload()
    host.removeFromSuperview()
  }
  #endif
}
