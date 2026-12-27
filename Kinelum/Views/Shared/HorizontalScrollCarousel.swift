import SwiftUI

#if os(macOS)
/// macOS 边缘横向翻页圆形磨砂按钮
struct CarouselEdgeScrollButton: View {
  enum Direction {
    case left
    case right

    var systemImage: String {
      switch self {
      case .left: "chevron.left"
      case .right: "chevron.right"
      }
    }

    var accessibilityLabel: String {
      switch self {
      case .left: L10n.t("Scroll Left")
      case .right: L10n.t("Scroll Right")
      }
    }
  }

  @Environment(\.colorScheme) private var colorScheme
  let direction: Direction
  var onBackdrop: Bool = false
  var size: CGFloat = 38
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: direction.systemImage)
        .font(.system(size: size * 0.36, weight: .semibold))
        .foregroundStyle(foregroundColor)
        .frame(width: size, height: size)
        .background {
          ZStack {
            Circle().fill(.ultraThinMaterial)
            Circle().fill(backgroundTint)
          }
        }
        .overlay(
          Circle().strokeBorder(borderColor, lineWidth: 0.7)
        )
        .shadow(
          color: shadowColor,
          radius: isHovered ? 14 : 10,
          y: isHovered ? 5 : 4
        )
        .scaleEffect(isHovered ? 1.06 : 1.0)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.14)) {
        isHovered = hovering
      }
    }
    .accessibilityLabel(direction.accessibilityLabel)
  }

  private var foregroundColor: Color {
    if onBackdrop {
      return Color.white.opacity(isHovered ? 1.0 : 0.90)
    }
    return isHovered ? TheaterTheme.textPrimary : TheaterTheme.textPrimary.opacity(0.84)
  }

  private var backgroundTint: Color {
    if onBackdrop {
      return Color.black.opacity(isHovered ? 0.56 : 0.38)
    }
    if colorScheme == .dark {
      return Color(red: 0.12, green: 0.13, blue: 0.15).opacity(isHovered ? 0.86 : 0.72)
    }
    return Color.white.opacity(isHovered ? 0.96 : 0.84)
  }

  private var borderColor: Color {
    if onBackdrop {
      return Color.white.opacity(isHovered ? 0.38 : 0.22)
    }
    if colorScheme == .dark {
      return Color.white.opacity(isHovered ? 0.24 : 0.14)
    }
    return Color.black.opacity(isHovered ? 0.12 : 0.07)
  }

  private var shadowColor: Color {
    if onBackdrop {
      return .black.opacity(isHovered ? 0.38 : 0.26)
    }
    return colorScheme == .dark
      ? .black.opacity(isHovered ? 0.48 : 0.32)
      : Color(red: 0.06, green: 0.09, blue: 0.15).opacity(isHovered ? 0.16 : 0.10)
  }
}
#endif

/// 支持 macOS 左右边缘滚动翻页按钮的横向滚动容器（iOS 保持原生顺滑手势）
struct HorizontalScrollCarousel<Content: View>: View {
  private struct ScrollMetrics: Equatable {
    var offsetX: CGFloat = 0
    var contentWidth: CGFloat = 0
    var visibleWidth: CGFloat = 0

    var maxOffset: CGFloat {
      max(0, contentWidth - visibleWidth)
    }

    var canScrollBackward: Bool {
      offsetX > 4
    }

    var canScrollForward: Bool {
      contentWidth - (offsetX + visibleWidth) > 4
    }
  }

  let horizontalPadding: CGFloat
  let verticalPadding: CGFloat
  let cardGap: CGFloat
  /// 封面图高度（macOS 用于让翻页按钮垂直居中于封面而非标题下方）
  var artworkHeight: CGFloat? = nil
  /// 显式锁定横向滚动容器高度（防止 macOS ScrollView + LazyHStack 嵌套在纵向 ScrollView 中出现高度塌缩/截断）
  var contentHeight: CGFloat? = nil
  /// 首次挂载时自动滚动至指定元素 ID（用于剧集页面自动定位到上次观看/推荐集）
  var initialScrollID: AnyHashable? = nil
  @ViewBuilder let content: () -> Content

  #if os(macOS)
  @State private var scrollPosition = ScrollPosition(x: 0)
  @State private var metrics = ScrollMetrics()
  @State private var isHoveringRow = false
  #endif

  private let buttonSize: CGFloat = 38

  var body: some View {
    #if os(macOS)
    macCarouselBody
      .overlay(alignment: .top) {
        edgeControls
          .padding(.horizontal, 12)
          .padding(.top, buttonTopPadding)
      }
      .onHover { hovering in
        withAnimation(.easeOut(duration: 0.16)) {
          isHoveringRow = hovering
        }
      }
    #else
    iosCarouselBody
    #endif
  }

  #if os(macOS)
  @ViewBuilder
  private var macCarouselBody: some View {
    let scrollContent = ScrollView(.horizontal, showsIndicators: false) {
      LazyHStack(alignment: .top, spacing: cardGap) {
        content()
      }
      .padding(.horizontal, horizontalPadding)
      .padding(.vertical, verticalPadding)
      .frame(height: contentHeight, alignment: .top)
    }
    .frame(height: contentHeight)
    .scrollPosition($scrollPosition)
    .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
      ScrollMetrics(
        offsetX: geometry.contentOffset.x + geometry.contentInsets.leading,
        contentWidth: geometry.contentSize.width,
        visibleWidth: geometry.containerSize.width
      )
    } action: { _, newMetrics in
      if metrics != newMetrics {
        metrics = newMetrics
      }
    }

    if let initialScrollID {
      ScrollViewReader { proxy in
        scrollContent
          .onAppear {
            proxy.scrollTo(initialScrollID, anchor: .center)
          }
      }
      .frame(height: contentHeight)
    } else {
      scrollContent
    }
  }
  #else
  @ViewBuilder
  private var iosCarouselBody: some View {
    let scrollContent = ScrollView(.horizontal, showsIndicators: false) {
      LazyHStack(alignment: .top, spacing: cardGap) {
        content()
      }
      .padding(.horizontal, horizontalPadding)
      .padding(.vertical, verticalPadding)
      .frame(height: contentHeight, alignment: .top)
    }
    .frame(height: contentHeight)

    if let initialScrollID {
      ScrollViewReader { proxy in
        scrollContent
          .onAppear {
            proxy.scrollTo(initialScrollID, anchor: .center)
          }
      }
      .frame(height: contentHeight)
    } else {
      scrollContent
    }
  }
  #endif

  #if os(macOS)
  private var buttonTopPadding: CGFloat {
    if let artworkHeight {
      return verticalPadding + max(0, (artworkHeight - buttonSize) / 2)
    }
    return verticalPadding
  }

  private var edgeControls: some View {
    HStack {
      CarouselEdgeScrollButton(direction: .left, size: buttonSize) {
        scroll(by: -scrollStep)
      }
      .opacity(metrics.canScrollBackward ? (isHoveringRow ? 1.0 : 0.72) : 0)
      .allowsHitTesting(metrics.canScrollBackward)

      Spacer()

      CarouselEdgeScrollButton(direction: .right, size: buttonSize) {
        scroll(by: scrollStep)
      }
      .opacity(metrics.canScrollForward ? (isHoveringRow ? 1.0 : 0.72) : 0)
      .allowsHitTesting(metrics.canScrollForward)
    }
    .animation(.easeOut(duration: 0.18), value: metrics.canScrollBackward)
    .animation(.easeOut(duration: 0.18), value: metrics.canScrollForward)
  }

  private var scrollStep: CGFloat {
    max(metrics.visibleWidth * 0.78, 280)
  }

  private func scroll(by delta: CGFloat) {
    let target = min(max(0, metrics.offsetX + delta), metrics.maxOffset)
    withAnimation(.smooth(duration: 0.42)) {
      scrollPosition.scrollTo(x: target)
    }
  }
  #endif
}
