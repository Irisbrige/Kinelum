import Foundation

/// 弹幕过滤引擎（V1：模式过滤、彩色过滤、普通关键词与 `/regex/` 正则屏蔽 + 整秒聚集打散）
nonisolated enum DanmakuFilterEngine {
  /// 视为同一时间戳聚集簇的最小间隔（秒）
  static let clusterThresholdSeconds: Double = 0.05
  /// 单簇滚动弹幕最大亚秒铺展跨度（秒）
  static let maxClusterSpreadSeconds: Double = 0.92

  private struct CompiledRules {
    let substrings: [String]
    let regexes: [NSRegularExpression]

    var isEmpty: Bool {
      substrings.isEmpty && regexes.isEmpty
    }

    func matches(_ text: String) -> Bool {
      if !substrings.isEmpty {
        let lower = text.lowercased()
        if substrings.contains(where: { lower.contains($0) }) {
          return true
        }
      }
      if !regexes.isEmpty {
        let range = NSRange(text.startIndex..., in: text)
        if regexes.contains(where: { $0.firstMatch(in: text, range: range) != nil }) {
          return true
        }
      }
      return false
    }
  }

  static func filter(_ comments: [DanmakuComment], config: DanmakuConfiguration) -> [DanmakuComment] {
    guard !comments.isEmpty else { return [] }
    let rules = compileRules(from: config.blockedKeywords)
    let allowScroll = config.showScroll
    let allowTop = config.showTop
    let allowBottom = config.showBottom
    let keepColors = config.showColored

    var result: [DanmakuComment] = []
    result.reserveCapacity(comments.count)

    for comment in comments {
      switch comment.mode {
      case .scroll, .reverseScroll:
        guard allowScroll else { continue }
      case .top:
        guard allowTop else { continue }
      case .bottom:
        guard allowBottom else { continue }
      }

      if !rules.isEmpty, rules.matches(comment.text) {
        continue
      }

      if keepColors || comment.colorRGB == 0xFFFFFF {
        result.append(comment)
      } else {
        result.append(
          DanmakuComment(
            id: comment.id,
            timeSeconds: comment.timeSeconds,
            mode: comment.mode,
            colorRGB: 0xFFFFFF,
            text: comment.text,
            sourceTag: comment.sourceTag
          )
        )
      }
    }

    return spreadClusteredScrollTimestamps(result)
  }

  /// 将上游整秒量化或极窄扎堆的滚动弹幕均匀铺展到亚秒区间（保持顶/底固定弹幕原时间戳不变）。
  /// 腾讯等源实测 `integer_ratio = 1.00`，不打散会导致每秒整点爆发一波、整秒之间大段空白。
  static func spreadClusteredScrollTimestamps(_ comments: [DanmakuComment]) -> [DanmakuComment] {
    guard comments.count >= 2 else { return comments }
    var out = comments
    var index = 0
    let count = out.count

    while index < count {
      let baseTime = out[index].timeSeconds
      var end = index + 1
      while end < count && (out[end].timeSeconds - baseTime) < clusterThresholdSeconds {
        end += 1
      }

      // 仅收集簇内的滚动弹幕下标，顶/底固定弹幕保留原时间
      var scrollIndices: [Int] = []
      for i in index..<end where out[i].mode.isScrollLike {
        scrollIndices.append(i)
      }

      if scrollIndices.count >= 2 {
        let gapToNext: Double = end < count ? max(out[end].timeSeconds - baseTime, 0) : maxClusterSpreadSeconds
        let spreadSpan = min(gapToNext * 0.92, maxClusterSpreadSeconds)
        if spreadSpan > 0.01 {
          let total = Double(scrollIndices.count)
          for (offsetIndex, arrayIndex) in scrollIndices.enumerated() {
            let item = out[arrayIndex]
            let spreadTime = baseTime + spreadSpan * (Double(offsetIndex) / total)
            if spreadTime != item.timeSeconds {
              out[arrayIndex] = DanmakuComment(
                id: item.id,
                timeSeconds: spreadTime,
                mode: item.mode,
                colorRGB: item.colorRGB,
                text: item.text,
                sourceTag: item.sourceTag
              )
            }
          }
        }
      }

      index = end
    }

    out.sort { lhs, rhs in
      if lhs.timeSeconds != rhs.timeSeconds {
        return lhs.timeSeconds < rhs.timeSeconds
      }
      return lhs.id < rhs.id
    }
    return out
  }

  private static func compileRules(from keywords: [String]) -> CompiledRules {
    var substrings: [String] = []
    var regexes: [NSRegularExpression] = []

    for raw in keywords {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      if trimmed.count >= 2, trimmed.hasPrefix("/"), trimmed.hasSuffix("/") {
        let pattern = String(trimmed.dropFirst().dropLast())
        guard !pattern.isEmpty else { continue }
        // 非法正则安全忽略，防止用户输入崩掉过滤管线
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
          regexes.append(regex)
        }
      } else {
        substrings.append(trimmed.lowercased())
      }
    }
    return CompiledRules(substrings: substrings, regexes: regexes)
  }
}
