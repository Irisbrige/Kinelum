import CoreGraphics
import CoreText
import Foundation

nonisolated struct DanmakuSprite: @unchecked Sendable {
  let image: CGImage
  let pointSize: CGSize
  let scale: CGFloat
}

/// 跨平台弹幕文字精灵缓存（仅依赖 CoreText + CoreGraphics）：
/// - 缓存 `CTFont` 与描边色，避免每条弹幕重复查询字体描述符
/// - 提供轻量 `measureSize` 供轨道分配器先判冲突再决定是否光栅化
/// - 采用 `O(1)` `commentID` 索引，样式变化整表重置，离屏精准淘汰
@MainActor
final class DanmakuSpriteCache {
  private struct FontKey: Hashable {
    let fontSizeTenths: Int
    let fontWeightRaw: String
  }

  private struct StyleSignature: Equatable {
    let fontSizeTenths: Int
    let fontWeightRaw: String
    let scaleTenths: Int
  }

  private var cache: [Int64: DanmakuSprite] = [:]
  private var fontCache: [FontKey: CTFont] = [:]
  private var currentSignature: StyleSignature?
  private let colorSpace = CGColorSpaceCreateDeviceRGB()
  private lazy var strokeColor: CGColor? = CGColor(colorSpace: colorSpace, components: [0.0, 0.0, 0.0, 0.78])

  static func strokeWidth(for fontSize: CGFloat) -> CGFloat {
    min(max(fontSize * 0.055, 0.85), 1.5)
  }

  static func spritePadding(for strokeWidth: CGFloat) -> CGFloat {
    ceil(strokeWidth * 0.75 + 1.5)
  }

  var cachedSpriteCount: Int {
    cache.count
  }

  /// 纯排版测宽（不创建 CGContext、不光栅化 CGImage）
  func measureSize(
    for text: String,
    fontSize: CGFloat,
    fontWeight: SubtitleFontWeightOption
  ) -> CGSize {
    let font = resolvedFont(fontSize: fontSize, fontWeight: fontWeight)
    let strokeWidth = Self.strokeWidth(for: fontSize)
    let attrs: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    let pad = Self.spritePadding(for: strokeWidth)
    return CGSize(
      width: max(ceil(lineWidth + pad * 2), 1),
      height: max(ceil(ascent + descent + pad * 2), 1)
    )
  }

  func sprite(
    for comment: DanmakuComment,
    fontSize: CGFloat,
    fontWeight: SubtitleFontWeightOption,
    displayScale: CGFloat
  ) -> DanmakuSprite? {
    let safeScale = max(min(displayScale, 3.0), 1.0)
    let signature = StyleSignature(
      fontSizeTenths: Int((fontSize * 10).rounded()),
      fontWeightRaw: fontWeight.rawValue,
      scaleTenths: Int((safeScale * 10).rounded())
    )
    if currentSignature != signature {
      cache.removeAll(keepingCapacity: false)
      currentSignature = signature
    }
    if let existing = cache[comment.id] {
      return existing
    }
    guard let rendered = renderSprite(
      text: comment.text,
      colorRGB: comment.colorRGB,
      fontSize: fontSize,
      fontWeight: fontWeight,
      displayScale: safeScale
    ) else {
      return nil
    }
    cache[comment.id] = rendered
    return rendered
  }

  /// O(1) 精准淘汰单条弹幕位图
  func evict(commentID: Int64) {
    cache.removeValue(forKey: commentID)
  }

  func clear() {
    cache.removeAll(keepingCapacity: false)
  }

  private func resolvedFont(fontSize: CGFloat, fontWeight: SubtitleFontWeightOption) -> CTFont {
    let key = FontKey(
      fontSizeTenths: Int((fontSize * 10).rounded()),
      fontWeightRaw: fontWeight.rawValue
    )
    if let cached = fontCache[key] {
      return cached
    }
    let ctWeight: CGFloat = switch fontWeight {
    case .regular: 0.0
    case .medium: 0.23
    case .semibold: 0.30
    case .bold: 0.40
    }
    let traits: [CFString: Any] = [kCTFontWeightTrait: ctWeight]
    let font: CTFont
    if let baseFont = CTFontCreateUIFontForLanguage(.system, fontSize, nil) {
      let descriptor = CTFontDescriptorCreateCopyWithAttributes(
        CTFontCopyFontDescriptor(baseFont),
        [kCTFontTraitsAttribute: traits] as CFDictionary
      )
      font = CTFontCreateWithFontDescriptor(descriptor, fontSize, nil)
    } else {
      font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, fontSize, nil)
    }
    if fontCache.count > 16 {
      fontCache.removeAll(keepingCapacity: false)
    }
    fontCache[key] = font
    return font
  }

  private func renderSprite(
    text: String,
    colorRGB: UInt32,
    fontSize: CGFloat,
    fontWeight: SubtitleFontWeightOption,
    displayScale: CGFloat
  ) -> DanmakuSprite? {
    let font = resolvedFont(fontSize: fontSize, fontWeight: fontWeight)
    let strokeWidth = Self.strokeWidth(for: fontSize)
    let red = CGFloat((colorRGB >> 16) & 0xFF) / 255.0
    let green = CGFloat((colorRGB >> 8) & 0xFF) / 255.0
    let blue = CGFloat(colorRGB & 0xFF) / 255.0

    guard let fillColor = CGColor(colorSpace: colorSpace, components: [red, green, blue, 1.0]),
          let strokeColor = strokeColor
    else { return nil }

    let strokeAttrs: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTForegroundColorAttributeName as String): strokeColor,
      NSAttributedString.Key(kCTStrokeColorAttributeName as String): strokeColor,
      NSAttributedString.Key(kCTStrokeWidthAttributeName as String): strokeWidth * 100.0 / max(fontSize, 1.0),
    ]
    let fillAttrs: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTForegroundColorAttributeName as String): fillColor,
    ]

    let strokeLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: strokeAttrs))
    let fillLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: fillAttrs))

    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let lineWidth = CGFloat(CTLineGetTypographicBounds(fillLine, &ascent, &descent, &leading))
    guard lineWidth > 0 else { return nil }

    let pad = Self.spritePadding(for: strokeWidth)
    let pointWidth = ceil(lineWidth + pad * 2)
    let pointHeight = ceil(ascent + descent + pad * 2)
    let pixelWidth = max(Int(ceil(pointWidth * displayScale)), 1)
    let pixelHeight = max(Int(ceil(pointHeight * displayScale)), 1)

    guard let ctx = CGContext(
      data: nil,
      width: pixelWidth,
      height: pixelHeight,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.scaleBy(x: displayScale, y: displayScale)
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldSmoothFonts(false)
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.setTextDrawingMode(.stroke)
    ctx.textPosition = CGPoint(x: pad, y: pad + descent)
    CTLineDraw(strokeLine, ctx)

    ctx.setTextDrawingMode(.fill)
    ctx.textPosition = CGPoint(x: pad, y: pad + descent)
    CTLineDraw(fillLine, ctx)

    guard let cgImage = ctx.makeImage() else { return nil }
    return DanmakuSprite(
      image: cgImage,
      pointSize: CGSize(width: pointWidth, height: pointHeight),
      scale: displayScale
    )
  }
}
