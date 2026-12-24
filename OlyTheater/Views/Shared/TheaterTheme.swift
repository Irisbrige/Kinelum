import SwiftUI

/// OlyTheater 统一影院视觉设计体系（适配 macOS 与 iOS 深色影院美学）
enum TheaterTheme {
  // MARK: - Surfaces & Canvas

  static let canvasTop = Color(red: 0.055, green: 0.062, blue: 0.095)
  static let canvasBottom = Color(red: 0.032, green: 0.036, blue: 0.055)
  static let surfaceCard = Color.white.opacity(0.065)
  static let surfaceCardHover = Color.white.opacity(0.11)
  static let surfaceElevated = Color(red: 0.10, green: 0.11, blue: 0.16)
  static let borderSubtle = Color.white.opacity(0.11)
  static let borderStrong = Color.white.opacity(0.24)

  // MARK: - Accents & Semantic Colors

  static let cinemaGold = Color(red: 0.96, green: 0.74, blue: 0.28)
  static let accentBlue = Color(red: 0.27, green: 0.56, blue: 0.98)
  static let dolbyPurple = Color(red: 0.69, green: 0.42, blue: 0.98)
  static let hdrAmber = Color(red: 0.98, green: 0.58, blue: 0.22)
  static let successGreen = Color(red: 0.25, green: 0.82, blue: 0.52)

  static var canvasGradient: LinearGradient {
    LinearGradient(
      colors: [canvasTop, canvasBottom],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  static var heroScrim: LinearGradient {
    LinearGradient(
      stops: [
        .init(color: .black.opacity(0.18), location: 0.0),
        .init(color: .black.opacity(0.08), location: 0.28),
        .init(color: canvasTop.opacity(0.72), location: 0.72),
        .init(color: canvasTop, location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  static var horizontalHeroScrim: LinearGradient {
    LinearGradient(
      stops: [
        .init(color: canvasTop.opacity(0.92), location: 0.0),
        .init(color: canvasTop.opacity(0.55), location: 0.42),
        .init(color: .clear, location: 0.82),
      ],
      startPoint: .leading,
      endPoint: .trailing
    )
  }
}

struct TheaterCanvasBackground: View {
  var body: some View {
    ZStack {
      TheaterTheme.canvasGradient
      RadialGradient(
        colors: [TheaterTheme.accentBlue.opacity(0.10), .clear],
        center: .topLeading,
        startRadius: 20,
        endRadius: 540
      )
      RadialGradient(
        colors: [TheaterTheme.dolbyPurple.opacity(0.07), .clear],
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
  var tint: Color = .white
  var filled: Bool = false

  var body: some View {
    Text(text)
      .font(.system(size: 10.5, weight: .semibold, design: .rounded))
      .tracking(0.3)
      .foregroundStyle(filled ? Color.black : tint.opacity(0.95))
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background(
        Capsule()
          .fill(filled ? tint : tint.opacity(0.16))
          .overlay(
            Capsule()
              .strokeBorder(tint.opacity(filled ? 0 : 0.35), lineWidth: 0.8)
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
        .foregroundStyle(.white)
      if let subtitle {
        Text(subtitle)
          .font(.caption.weight(.medium))
          .foregroundStyle(.white.opacity(0.52))
      }
      Spacer()
    }
  }
}

struct CinemaPrimaryButtonStyle: ButtonStyle {
  var compact: Bool = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: compact ? 13 : 14.5, weight: .semibold, design: .rounded))
      .foregroundStyle(Color.black)
      .padding(.horizontal, compact ? 14 : 20)
      .padding(.vertical, compact ? 8 : 11)
      .background(
        Capsule()
          .fill(Color.white.opacity(configuration.isPressed ? 0.82 : 0.96))
      )
      .shadow(color: .black.opacity(0.32), radius: 10, y: 4)
      .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
      .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
  }
}

struct CinemaGlassButtonStyle: ButtonStyle {
  var compact: Bool = false
  var isActive: Bool = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: compact ? 12.5 : 14, weight: .semibold, design: .rounded))
      .foregroundStyle(isActive ? TheaterTheme.cinemaGold : .white)
      .padding(.horizontal, compact ? 12 : 16)
      .padding(.vertical, compact ? 7 : 10)
      .background(
        Capsule()
          .fill(.ultraThinMaterial)
          .overlay(
            Capsule()
              .fill(isActive ? TheaterTheme.cinemaGold.opacity(0.16) : Color.white.opacity(configuration.isPressed ? 0.16 : 0.08))
          )
          .overlay(
            Capsule()
              .strokeBorder(
                isActive ? TheaterTheme.cinemaGold.opacity(0.5) : Color.white.opacity(0.22),
                lineWidth: 1
              )
          )
      )
      .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
      .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
  }
}
