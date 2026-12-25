import Foundation
import OlyPlaybackModel

/// 外挂字幕解析器（统一支持 SRT / WebVTT / ASS / SSA，以及轨道语言码规范化匹配）
nonisolated enum ExternalSubtitleParser {
  static let supportedExtensions: Set<String> = ["srt", "vtt", "ass", "ssa"]

  static func parse(data: Data, formatHint: String? = nil) throws -> [SubtitleCue] {
    let text = try SubtitleLoader.decodeString(from: data)
    return try parse(text: text, formatHint: formatHint)
  }

  static func parse(text: String, formatHint: String? = nil) throws -> [SubtitleCue] {
    let normalized = SubtitleLoader.normalizeNewlines(text)
    let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw SubtitleParserError.emptyOrInvalidContent
    }

    let hint = formatHint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if hint == "vtt" || trimmed.hasPrefix("WEBVTT") {
      return try WebVTTParser.parse(normalized)
    }
    if hint == "ass" || hint == "ssa" || trimmed.contains("[Script Info]") || trimmed.contains("Dialogue:") {
      return try parseASS(normalized)
    }
    return try SRTParser.parse(normalized)
  }

  /// 解析 ASS/SSA 外挂字幕中的 `[Events]` / `Dialogue:` 条目，清洗特效标签与矢量绘图指令
  static func parseASS(_ content: String) throws -> [SubtitleCue] {
    let lines = SubtitleLoader.normalizeNewlines(content).components(separatedBy: "\n")

    var inEventsSection = false
    var hasEventsHeader = false
    var startColumnIndex = 1
    var endColumnIndex = 2
    var textColumnIndex = 9
    var cues: [SubtitleCue] = []
    var cueIndex = 1

    for rawLine in lines {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty, !line.hasPrefix(";") else { continue }

      if line.hasPrefix("["), line.hasSuffix("]") {
        let section = line.lowercased()
        if section == "[events]" {
          inEventsSection = true
          hasEventsHeader = true
        } else {
          inEventsSection = false
        }
        continue
      }

      if inEventsSection || !hasEventsHeader {
        if line.lowercased().hasPrefix("format:") {
          let body = line.dropFirst("format:".count)
          let fields = body
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
          if let sIdx = fields.firstIndex(of: "start") { startColumnIndex = sIdx }
          if let eIdx = fields.firstIndex(of: "end") { endColumnIndex = eIdx }
          if let tIdx = fields.firstIndex(of: "text") { textColumnIndex = tIdx }
          continue
        }

        if line.lowercased().hasPrefix("dialogue:") {
          let body = String(line.dropFirst("dialogue:".count))
          let fields = splitASSFields(body, maxSplitCount: textColumnIndex)
          let needed = max(startColumnIndex, max(endColumnIndex, textColumnIndex))
          guard fields.count > needed else { continue }

          guard let start = SubtitleLoader.parseTimestamp(fields[startColumnIndex]),
                let end = SubtitleLoader.parseTimestamp(fields[endColumnIndex]),
                end > start
          else { continue }

          guard let cleaned = SubtitleLoader.cleanEmbeddedSubtitleText(fields[textColumnIndex], isASS: false) else {
            continue
          }
          cues.append(SubtitleCue(id: cueIndex, startTime: start, endTime: end, text: cleaned))
          cueIndex += 1
        }
      }
    }

    guard !cues.isEmpty else {
      throw SubtitleParserError.emptyOrInvalidContent
    }
    return cues
  }

  /// 将不同格式的音轨/字幕语言码与标题规范化为稳定语言键（支持精确中文简繁区分与主语言兜底）
  static func canonicalLanguageKey(code: String?, title: String? = nil) -> String? {
    let combined = [code, title]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty }
    guard !combined.isEmpty else { return nil }

    let normalizedTokens = combined.map { $0.replacingOccurrences(of: "_", with: "-") }

    // 优先检查所有字段中的简繁体中文限定词，避免通用代码 "zho"/"chi" 遮蔽标题中的简繁信息
    for token in normalizedTokens {
      if token.contains("zh-hant") || token.contains("zh-tw") || token.contains("zh-hk")
        || token == "cht" || token.contains("繁") || token.contains("traditional")
      {
        return "zh-hant"
      }
      if token.contains("zh-hans") || token.contains("zh-cn") || token.contains("zh-sg")
        || token == "chs" || token.contains("简") || token.contains("simplified")
      {
        return "zh-hans"
      }
    }

    for token in normalizedTokens {
      let primary = token.split(whereSeparator: { $0 == "-" || $0 == " " || $0 == "(" || $0 == ")" }).first.map(String.init) ?? token
      switch primary {
      case "zh", "zho", "chi", "cmn", "chinese", "中文", "国语", "汉语", "粤语", "yue":
        return "zh"
      case "en", "eng", "english", "英语", "英文":
        return "en"
      case "ja", "jpn", "japanese", "日语", "日文":
        return "ja"
      case "ko", "kor", "korean", "韩语", "韩文":
        return "ko"
      case "fr", "fre", "fra", "french", "法语":
        return "fr"
      case "de", "ger", "deu", "german", "德语":
        return "de"
      case "es", "spa", "spanish", "西班牙语":
        return "es"
      case "it", "ita", "italian", "意大利语":
        return "it"
      case "pt", "por", "portuguese", "葡萄牙语":
        return "pt"
      case "ru", "rus", "russian", "俄语":
        return "ru"
      case "vi", "vie", "vietnamese", "越南语":
        return "vi"
      default:
        continue
      }
    }

    if let code = code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !code.isEmpty {
      return code
    }
    return nil
  }

  /// 判断两个语言键是否匹配（精确匹配优先，其次同主语言族如 zh-hans / zh）
  static func languageMatches(preferred: String, candidate: String) -> Int {
    if preferred == candidate { return 2 }
    let pBase = preferred.split(separator: "-").first.map(String.init) ?? preferred
    let cBase = candidate.split(separator: "-").first.map(String.init) ?? candidate
    if pBase == cBase { return 1 }
    return 0
  }

  private static func splitASSFields(_ body: String, maxSplitCount: Int) -> [String] {
    var result: [String] = []
    result.reserveCapacity(maxSplitCount + 1)
    var currentStart = body.startIndex
    var splits = 0
    var idx = body.startIndex

    while idx < body.endIndex && splits < maxSplitCount {
      if body[idx] == "," {
        result.append(String(body[currentStart..<idx]).trimmingCharacters(in: .whitespaces))
        currentStart = body.index(after: idx)
        splits += 1
      }
      idx = body.index(after: idx)
    }
    result.append(String(body[currentStart...]))
    return result
  }
}
