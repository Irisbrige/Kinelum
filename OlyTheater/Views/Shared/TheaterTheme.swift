import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// OlyTheater 统一影院视觉设计体系（全面适配 macOS / iOS 自动、亮色与暗色外观）
enum TheaterTheme {
  static func dynamicColor(
    light: (r: Double, g: Double, b: Double, a: Double),
    dark: (r: Double, g: Double, b: Double, a: Double)
  ) -> Color {
    #if canImport(AppKit)
    Color(nsColor: NSColor(name: nil) { appearance in
      let match = appearance.bestMatch(from: [.darkAqua, .aqua])
      let c = (match == .darkAqua) ? dark : light
      return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
    })
    #elseif canImport(UIKit)
    Color(uiColor: UIColor { traits in
      let c = (traits.userInterfaceStyle == .dark) ? dark : light
      return UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    })
    #else
    Color(red: dark.r, green: dark.g, blue: dark.b, opacity: dark.a)
    #endif
  }

  // MARK: - Surfaces & Canvas

  static let canvasTop = dynamicColor(
    light: (0.962, 0.969, 0.986, 1.0),
    dark: (0.055, 0.062, 0.095, 1.0)
  )
  static let canvasBottom = dynamicColor(
    light: (0.922, 0.935, 0.966, 1.0),
    dark: (0.032, 0.036, 0.055, 1.0)
  )
  static let sidebarBackground = dynamicColor(
    light: (0.938, 0.947, 0.972, 1.0),
    dark: (0.045, 0.050, 0.078, 1.0)
  )
  static let surfaceCard = dynamicColor(
    light: (1.0, 1.0, 1.0, 0.84),
    dark: (1.0, 1.0, 1.0, 0.065)
  )
  static let surfaceCardHover = dynamicColor(
    light: (1.0, 1.0, 1.0, 0.96),
    dark: (1.0, 1.0, 1.0, 0.11)
  )
  static let surfaceElevated = dynamicColor(
    light: (0.990, 0.992, 0.998, 1.0),
    dark: (0.10, 0.11, 0.16, 1.0)
  )
  static let surfacePlaceholder = dynamicColor(
    light: (0.0, 0.0, 0.0, 0.06),
    dark: (1.0, 1.0, 1.0, 0.06)
  )
  static let borderSubtle = dynamicColor(
    light: (0.06, 0.09, 0.18, 0.09),
    dark: (1.0, 1.0, 1.0, 0.11)
  )
  static let borderStrong = dynamicColor(
    light: (0.06, 0.09, 0.18, 0.18),
    dark: (1.0, 1.0, 1.0, 0.24)
  )

  // MARK: - Text Hierarchy

  static let textPrimary = dynamicColor(
    light: (0.075, 0.095, 0.155, 1.0),
    dark: (1.0, 1.0, 1.0, 0.96)
  )
  static let textSecondary = dynamicColor(
    light: (0.28, 0.32, 0.41, 1.0),
    dark: (1.0, 1.0, 1.0, 0.68)
  )
  static let textTertiary = dynamicColor(
    light: (0.45, 0.49, 0.58, 1.0),
    dark: (1.0, 1.0, 1.0, 0.48)
  )
  static let shadowColor = dynamicColor(
    light: (0.05, 0.08, 0.16, 0.12),
    dark: (0.0, 0.0, 0.0, 0.48)
  )

  // MARK: - Accents & Semantic Colors

  static let cinemaGold = dynamicColor(
    light: (0.76, 0.52, 0.05, 1.0),
    dark: (0.96, 0.74, 0.28, 1.0)
  )
  static let accentBlue = dynamicColor(
    light: (0.14, 0.44, 0.90, 1.0),
    dark: (0.27, 0.56, 0.98, 1.0)
  )
  static let dolbyPurple = dynamicColor(
    light: (0.50, 0.25, 0.84, 1.0),
    dark: (0.69, 0.42, 0.98, 1.0)
  )
  static let hdrAmber = dynamicColor(
    light: (0.84, 0.42, 0.06, 1.0),
    dark: (0.98, 0.58, 0.22, 1.0)
  )
  static let successGreen = dynamicColor(
    light: (0.10, 0.62, 0.36, 1.0),
    dark: (0.25, 0.82, 0.52, 1.0)
  )

  static var canvasGradient: LinearGradient {
    LinearGradient(
      colors: [canvasTop, canvasBottom],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  /// 影院暗角遮罩（始终覆盖在剧照/海报之上，确保 Hero 上的白色文案在亮/暗色模式下均清晰锐利）
  static var heroScrim: LinearGradient {
    LinearGradient(
      stops: [
        .init(color: .black.opacity(0.18), location: 0.0),
        .init(color: .black.opacity(0.14), location: 0.30),
        .init(color: .black.opacity(0.66), location: 0.72),
        .init(color: .black.opacity(0.88), location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  static var horizontalHeroScrim: LinearGradient {
    LinearGradient(
      stops: [
        .init(color: .black.opacity(0.76), location: 0.0),
        .init(color: .black.opacity(0.38), location: 0.46),
        .init(color: .clear, location: 0.85),
      ],
      startPoint: .leading,
      endPoint: .trailing
    )
  }
}

struct TheaterCanvasBackground: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent

  var body: some View {
    ZStack {
      TheaterTheme.canvasGradient
      RadialGradient(
        colors: [theaterAccent.opacity(colorScheme == .dark ? 0.12 : 0.09), .clear],
        center: .topLeading,
        startRadius: 20,
        endRadius: 540
      )
      RadialGradient(
        colors: [TheaterTheme.dolbyPurple.opacity(colorScheme == .dark ? 0.06 : 0.045), .clear],
        center: .topTrailing,
        startRadius: 20,
        endRadius: 480
      )
    }
    .ignoresSafeArea()
  }
}

struct CinemaSpecBadge: View {
  let text: String
  var tint: Color = TheaterTheme.textPrimary
  var filled: Bool = false

  var body: some View {
    Text(text)
      .font(.system(size: 10.5, weight: .semibold, design: .rounded))
      .tracking(0.3)
      .foregroundStyle(filled ? Color.white : tint.opacity(0.95))
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background(
        Capsule()
          .fill(filled ? tint : tint.opacity(0.14))
          .overlay(
            Capsule()
              .strokeBorder(tint.opacity(filled ? 0 : 0.30), lineWidth: 0.8)
          )
      )
  }
}

struct CinemaSectionHeader: View {
  let title: String
  var subtitle: String? = nil

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(title)
        .font(.system(size: 20, weight: .bold, design: .rounded))
        .foregroundStyle(TheaterTheme.textPrimary)
      if let subtitle {
        Text(subtitle)
          .font(.caption.weight(.medium))
          .foregroundStyle(TheaterTheme.textTertiary)
      }
      Spacer()
    }
  }
}

struct CinemaPrimaryButtonStyle: ButtonStyle {
  var compact: Bool = false
  var onBackdrop: Bool = false
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent

  func makeBody(configuration: Configuration) -> some View {
    let useLightPill = onBackdrop || colorScheme == .dark
    let fillColor: Color = useLightPill
      ? Color.white.opacity(configuration.isPressed ? 0.82 : 0.96)
      : theaterAccent.opacity(configuration.isPressed ? 0.84 : 1.0)
    let textColor: Color = useLightPill ? .black : .white

    configuration.label
      .font(.system(size: compact ? 13 : 14.5, weight: .semibold, design: .rounded))
      .foregroundStyle(textColor)
      .padding(.horizontal, compact ? 14 : 20)
      .padding(.vertical, compact ? 8 : 11)
      .background(Capsule().fill(fillColor))
      .shadow(color: TheaterTheme.shadowColor, radius: 10, y: 4)
      .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
      .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
  }
}

struct CinemaGlassButtonStyle: ButtonStyle {
  var compact: Bool = false
  var isActive: Bool = false
  var onBackdrop: Bool = false
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent

  func makeBody(configuration: Configuration) -> some View {
    let useBackdropStyle = onBackdrop || colorScheme == .dark
    let fg: Color = isActive
      ? (useBackdropStyle ? TheaterTheme.cinemaGold : theaterAccent)
      : (useBackdropStyle ? .white : TheaterTheme.textPrimary)
    let overlayTint: Color = isActive
      ? (useBackdropStyle ? TheaterTheme.cinemaGold.opacity(0.18) : theaterAccent.opacity(0.14))
      : (useBackdropStyle
          ? Color.white.opacity(configuration.isPressed ? 0.16 : 0.08)
          : TheaterTheme.surfaceCardHover.opacity(configuration.isPressed ? 0.95 : 0.72))
    let strokeTint: Color = isActive
      ? (useBackdropStyle ? TheaterTheme.cinemaGold.opacity(0.55) : theaterAccent.opacity(0.45))
      : (useBackdropStyle ? Color.white.opacity(0.24) : TheaterTheme.borderStrong)

    configuration.label
      .font(.system(size: compact ? 12.5 : 14, weight: .semibold, design: .rounded))
      .foregroundStyle(fg)
      .padding(.horizontal, compact ? 12 : 16)
      .padding(.vertical, compact ? 7 : 10)
      .background(
        Capsule()
          .fill(.ultraThinMaterial)
          .overlay(Capsule().fill(overlayTint))
          .overlay(Capsule().strokeBorder(strokeTint, lineWidth: 1))
      )
      .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
      .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
  }
}
