import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// OlyTheater 统一视觉设计体系（macOS 采用「静谧画廊」Sculpted Minimal 雕塑感极简风格，自适应深浅色）
enum TheaterTheme {
  #if canImport(AppKit)
  nonisolated static func makePlatformDynamicColor(
    light: (r: Double, g: Double, b: Double, a: Double),
    dark: (r: Double, g: Double, b: Double, a: Double)
  ) -> NSColor {
    NSColor(name: nil) { appearance in
      let match = appearance.bestMatch(from: [.darkAqua, .aqua])
      let c = (match == .darkAqua) ? dark : light
      return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
  }
  #elseif canImport(UIKit)
  nonisolated static func makePlatformDynamicColor(
    light: (r: Double, g: Double, b: Double, a: Double),
    dark: (r: Double, g: Double, b: Double, a: Double)
  ) -> UIColor {
    UIColor { traits in
      let c = (traits.userInterfaceStyle == .dark) ? dark : light
      return UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
  }
  #endif

  /// 必须标记 nonisolated：SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor 下，
  /// UIKit/AppKit/SwiftUI 渲染线程可能在非主线程调用 dynamicProvider 闭包，
  /// 若继承 @MainActor 隔离会触发 `_dispatch_assert_queue_fail` 崩溃。
  nonisolated static func dynamicColor(
    light: (r: Double, g: Double, b: Double, a: Double),
    dark: (r: Double, g: Double, b: Double, a: Double)
  ) -> Color {
    #if canImport(AppKit)
    Color(nsColor: makePlatformDynamicColor(light: light, dark: dark))
    #elseif canImport(UIKit)
    Color(uiColor: makePlatformDynamicColor(light: light, dark: dark))
    #else
    Color(red: dark.r, green: dark.g, blue: dark.b, opacity: dark.a)
    #endif
  }

  static var fontDesign: Font.Design {
    #if os(macOS)
    .default
    #else
    .rounded
    #endif
  }

  // MARK: - Surfaces & Canvas (Sculpted Neutral Palette — Zero Cyber Neon)

  static let canvasTop = dynamicColor(
    light: (0.984, 0.984, 0.992, 1.0),
    dark: (0.075, 0.078, 0.086, 1.0)
  )
  static let canvasBottom = dynamicColor(
    light: (0.972, 0.974, 0.984, 1.0),
    dark: (0.068, 0.071, 0.078, 1.0)
  )
  static let sidebarBackground = dynamicColor(
    light: (0.960, 0.962, 0.972, 0.84),
    dark: (0.105, 0.112, 0.125, 0.76)
  )
  static let surfaceCard = dynamicColor(
    light: (1.0, 1.0, 1.0, 1.0),
    dark: (0.106, 0.114, 0.125, 1.0)
  )
  static let surfaceCardHover = dynamicColor(
    light: (0.960, 0.963, 0.974, 1.0),
    dark: (0.133, 0.145, 0.165, 1.0)
  )
  static let surfaceElevated = dynamicColor(
    light: (1.0, 1.0, 1.0, 0.94),
    dark: (0.133, 0.141, 0.160, 0.90)
  )
  static let surfacePlaceholder = dynamicColor(
    light: (0.06, 0.08, 0.12, 0.045),
    dark: (1.0, 1.0, 1.0, 0.055)
  )
  static let borderSubtle = dynamicColor(
    light: (0.06, 0.08, 0.12, 0.065),
    dark: (1.0, 1.0, 1.0, 0.075)
  )
  static let borderStrong = dynamicColor(
    light: (0.06, 0.08, 0.12, 0.13),
    dark: (1.0, 1.0, 1.0, 0.15)
  )
  static let specularHighlight = dynamicColor(
    light: (1.0, 1.0, 1.0, 0.95),
    dark: (1.0, 1.0, 1.0, 0.18)
  )

  // MARK: - Text Hierarchy

  static let textPrimary = dynamicColor(
    light: (0.094, 0.098, 0.110, 1.0),
    dark: (0.950, 0.955, 0.965, 1.0)
  )
  static let textSecondary = dynamicColor(
    light: (0.094, 0.098, 0.110, 0.58),
    dark: (0.950, 0.955, 0.965, 0.60)
  )
  static let textTertiary = dynamicColor(
    light: (0.094, 0.098, 0.110, 0.38),
    dark: (0.950, 0.955, 0.965, 0.38)
  )
  static let shadowColor = dynamicColor(
    light: (0.06, 0.09, 0.15, 0.09),
    dark: (0.0, 0.0, 0.0, 0.42)
  )
  static let hoverShadowColor = dynamicColor(
    light: (0.06, 0.09, 0.15, 0.16),
    dark: (0.0, 0.0, 0.0, 0.58)
  )

  // MARK: - Accents & Restrained Semantic Colors

  static let cinemaGold = dynamicColor(
    light: (0.72, 0.50, 0.10, 1.0),
    dark: (0.88, 0.72, 0.36, 1.0)
  )
  static let accentBlue = dynamicColor(
    light: (0.14, 0.44, 0.86, 1.0),
    dark: (0.42, 0.66, 0.96, 1.0)
  )
  static let dolbyPurple = dynamicColor(
    light: (0.46, 0.30, 0.76, 1.0),
    dark: (0.68, 0.52, 0.92, 1.0)
  )
  static let hdrAmber = dynamicColor(
    light: (0.78, 0.42, 0.08, 1.0),
    dark: (0.92, 0.60, 0.26, 1.0)
  )
  static let successGreen = dynamicColor(
    light: (0.14, 0.58, 0.32, 1.0),
    dark: (0.24, 0.78, 0.44, 1.0)
  )

  static var canvasGradient: LinearGradient {
    LinearGradient(
      colors: [canvasTop, canvasBottom],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  /// 影院暗角遮罩（始终覆盖在剧照/海报之上，确保 Hero 上的白色文案在亮/暗色模式下均清晰锐利）
  static var heroScrim: LinearGradient {
    LinearGradient(
      stops: [
        .init(color: .black.opacity(0.16), location: 0.0),
        .init(color: .black.opacity(0.10), location: 0.32),
        .init(color: .black.opacity(0.62), location: 0.74),
        .init(color: .black.opacity(0.86), location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  static var horizontalHeroScrim: LinearGradient {
    LinearGradient(
      stops: [
        .init(color: .black.opacity(0.70), location: 0.0),
        .init(color: .black.opacity(0.30), location: 0.44),
        .init(color: .clear, location: 0.78),
      ],
      startPoint: .leading,
      endPoint: .trailing
    )
  }
}

struct TheaterCanvasBackground: View {
  var body: some View {
    #if os(macOS)
    TheaterTheme.canvasTop
      .ignoresSafeArea()
    #else
    TheaterTheme.canvasGradient
      .ignoresSafeArea()
    #endif
  }
}

/// 雕塑感画廊容器修饰器（亮色靠柔和陶瓷投影分层，暗色靠极细 0.5pt 高光边缘）
struct GallerySculptedSurfaceModifier: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  var cornerRadius: CGFloat = 16
  var fill: Color = TheaterTheme.surfaceCard

  func body(content: Content) -> some View {
    content
      .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .strokeBorder(
            colorScheme == .dark ? TheaterTheme.borderSubtle : Color.black.opacity(0.045),
            lineWidth: 0.5
          )
      )
      .shadow(
        color: colorScheme == .dark ? .black.opacity(0.24) : Color(red: 0.06, green: 0.09, blue: 0.15).opacity(0.055),
        radius: colorScheme == .dark ? 14 : 20,
        y: colorScheme == .dark ? 6 : 6
      )
  }
}

extension View {
  func gallerySculptedSurface(
    cornerRadius: CGFloat = 16,
    fill: Color = TheaterTheme.surfaceCard
  ) -> some View {
    modifier(GallerySculptedSurfaceModifier(cornerRadius: cornerRadius, fill: fill))
  }
}

struct GalleryHairline: View {
  var body: some View {
    Rectangle()
      .fill(TheaterTheme.borderSubtle)
      .frame(height: 0.5)
  }
}

#if os(macOS)
/// 「静谧画廊」杂志级轻盈页头（30pt 细字重标题 + 右侧内联筛选/操作 + 0.5pt 发丝分割线）
struct MacGalleryPageHeader<Trailing: View>: View {
  let title: String
  var subtitle: String? = nil
  @ViewBuilder let trailing: () -> Trailing

  init(
    title: String,
    subtitle: String? = nil,
    @ViewBuilder trailing: @escaping () -> Trailing
  ) {
    self.title = title
    self.subtitle = subtitle
    self.trailing = trailing
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .lastTextBaseline, spacing: 20) {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(title)
            .font(.system(size: 31, weight: .light))
            .tracking(-0.6)
            .foregroundStyle(TheaterTheme.textPrimary)

          if let subtitle {
            Text(subtitle)
              .font(.system(size: 12.5, weight: .regular))
              .foregroundStyle(TheaterTheme.textTertiary)
          }
        }

        Spacer(minLength: 16)

        trailing()
      }

      GalleryHairline()
    }
    .padding(.top, 22)
  }
}

extension MacGalleryPageHeader where Trailing == EmptyView {
  init(title: String, subtitle: String? = nil) {
    self.init(title: title, subtitle: subtitle) { EmptyView() }
  }
}

/// 纯文字内联筛选标签（零边框噪音，悬停轻柔提亮）
struct GalleryTextTabButton: View {
  let title: String
  var count: Int? = nil
  var leadingDotColor: Color? = nil
  let isActive: Bool
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let leadingDotColor {
          Circle()
            .fill(leadingDotColor.opacity(isActive ? 1.0 : 0.35))
            .frame(width: 6, height: 6)
        }
        Text(title)
          .font(.system(size: 13, weight: isActive ? .medium : .regular))
        if let count, count > 0 {
          Text("\(count)")
            .font(.system(size: 11.5, weight: .regular).monospacedDigit())
            .foregroundStyle(isActive ? TheaterTheme.textSecondary : TheaterTheme.textTertiary)
        }
      }
      .foregroundStyle(
        isActive
          ? TheaterTheme.textPrimary
          : (isHovered ? TheaterTheme.textSecondary : TheaterTheme.textTertiary)
      )
      .padding(.vertical, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}

/// 纯文字内联下拉菜单触发标签（无厚重灰底胶囊）
struct GalleryInlineMenuLabel: View {
  let title: String
  var isActive: Bool = false

  var body: some View {
    HStack(spacing: 4) {
      Text(title)
        .font(.system(size: 13, weight: isActive ? .medium : .regular))
      Image(systemName: "chevron.down")
        .font(.system(size: 9, weight: .medium))
        .opacity(0.65)
    }
    .foregroundStyle(isActive ? TheaterTheme.textPrimary : TheaterTheme.textSecondary)
    .padding(.vertical, 4)
    .contentShape(Rectangle())
  }
}
#endif

struct CinemaSpecBadge: View {
  let text: String
  var tint: Color = TheaterTheme.textPrimary
  var filled: Bool = false
  var onBackdrop: Bool = false

  var body: some View {
    #if os(macOS)
    Text(text)
      .font(.system(size: 10.5, weight: .medium))
      .tracking(0.4)
      .foregroundStyle(
        filled
          ? Color.white
          : (onBackdrop ? Color.white.opacity(0.9) : tint.opacity(0.86))
      )
      .padding(.horizontal, 7)
      .padding(.vertical, 2.5)
      .background(
        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
          .fill(
            filled
              ? tint
              : (onBackdrop ? Color.white.opacity(0.10) : TheaterTheme.surfacePlaceholder)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
              .strokeBorder(
                filled
                  ? .clear
                  : (onBackdrop ? Color.white.opacity(0.28) : TheaterTheme.borderSubtle),
                lineWidth: 0.6
              )
          )
      )
    #else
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
    #endif
  }
}

struct CinemaSectionHeader: View {
  let title: String
  var subtitle: String? = nil
  var onMore: (() -> Void)? = nil

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      #if os(macOS)
      Text(title)
        .font(.system(size: 18.5, weight: .medium))
        .tracking(-0.2)
        .foregroundStyle(TheaterTheme.textPrimary)
      if let subtitle {
        Text(subtitle)
          .font(.system(size: 12, weight: .regular))
          .foregroundStyle(TheaterTheme.textTertiary)
      }
      #else
      Text(title)
        .font(.system(size: 20, weight: .bold, design: .rounded))
        .foregroundStyle(TheaterTheme.textPrimary)
      if let subtitle {
        Text(subtitle)
          .font(.caption.weight(.medium))
          .foregroundStyle(TheaterTheme.textTertiary)
      }
      #endif
      Spacer()
      if let onMore {
        SectionMoreButton(action: onMore)
      }
    }
  }
}

private struct SectionMoreButton: View {
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Text(L10n.t("More"))
          #if os(macOS)
          .font(.system(size: 13, weight: .regular))
          #else
          .font(.subheadline.weight(.medium))
          #endif
        Image(systemName: "chevron.right")
          .font(.system(size: 10.5, weight: .semibold))
          .offset(x: isHovered ? 2 : 0)
      }
      .foregroundStyle(isHovered ? TheaterTheme.textPrimary : TheaterTheme.textSecondary)
      .padding(.vertical, 2)
      .padding(.leading, 8)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    #if os(macOS)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.14)) {
        isHovered = hovering
      }
    }
    #endif
  }
}

struct CinemaPrimaryButtonStyle: ButtonStyle {
  var compact: Bool = false
  var onBackdrop: Bool = false
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent

  func makeBody(configuration: Configuration) -> some View {
    #if os(macOS)
    let usePorcelain = onBackdrop || colorScheme == .dark
    let fillColor: Color = usePorcelain
      ? Color.white.opacity(configuration.isPressed ? 0.84 : 0.95)
      : TheaterTheme.textPrimary.opacity(configuration.isPressed ? 0.82 : 0.94)
    let textColor: Color = usePorcelain ? Color(red: 0.08, green: 0.08, blue: 0.10) : .white

    configuration.label
      .font(.system(size: compact ? 12.5 : 13.5, weight: .medium))
      .foregroundStyle(textColor)
      .padding(.horizontal, compact ? 14 : 20)
      .padding(.vertical, compact ? 7 : 10)
      .background(Capsule().fill(fillColor))
      .shadow(
        color: onBackdrop ? .black.opacity(0.28) : TheaterTheme.shadowColor,
        radius: compact ? 8 : 14,
        y: compact ? 3 : 6
      )
      .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
      .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    #else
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
    #endif
  }
}

struct CinemaGlassButtonStyle: ButtonStyle {
  var compact: Bool = false
  var isActive: Bool = false
  var onBackdrop: Bool = false
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.theaterAccent) private var theaterAccent

  func makeBody(configuration: Configuration) -> some View {
    #if os(macOS)
    let useBackdropStyle = onBackdrop
    let fg: Color = isActive
      ? (useBackdropStyle ? Color.white : theaterAccent)
      : (useBackdropStyle ? Color.white.opacity(0.94) : TheaterTheme.textPrimary)
    let overlayTint: Color = isActive
      ? (useBackdropStyle ? Color.white.opacity(0.22) : theaterAccent.opacity(0.11))
      : (useBackdropStyle
          ? Color.white.opacity(configuration.isPressed ? 0.20 : 0.12)
          : (colorScheme == .dark
              ? Color.white.opacity(configuration.isPressed ? 0.10 : 0.055)
              : TheaterTheme.surfaceCard.opacity(configuration.isPressed ? 0.85 : 1.0)))
    let strokeTint: Color = isActive
      ? (useBackdropStyle ? Color.white.opacity(0.36) : theaterAccent.opacity(0.32))
      : (useBackdropStyle ? Color.white.opacity(0.22) : TheaterTheme.borderSubtle)

    configuration.label
      .font(.system(size: compact ? 12 : 13.5, weight: .medium))
      .foregroundStyle(fg)
      .padding(.horizontal, compact ? 12 : 16)
      .padding(.vertical, compact ? 6.5 : 9.5)
      .background(
        Capsule()
          .fill(useBackdropStyle ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(overlayTint))
          .overlay(Capsule().fill(useBackdropStyle ? overlayTint : .clear))
          .overlay(Capsule().strokeBorder(strokeTint, lineWidth: 0.6))
      )
      .shadow(
        color: (!useBackdropStyle && colorScheme == .light) ? TheaterTheme.shadowColor.opacity(0.7) : .clear,
        radius: 8,
        y: 3
      )
      .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
      .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    #else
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
    #endif
  }
}
