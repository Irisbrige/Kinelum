import Foundation
import OSLog

private nonisolated let danmakuLogger = Logger(subsystem: "com.irisbrige.Kinelum", category: "danmaku")

nonisolated enum DanmakuParserError: Error, LocalizedError, Equatable, Sendable {
  case invalidPayload(String)

  var errorDescription: String? {
    switch self {
    case let .invalidPayload(detail):
      "Invalid danmaku payload: \(detail)"
    }
  }
}

/// danmu_api 响应解析器（覆盖线上实测全部弱类型陷阱与假匹配过滤）
nonisolated enum DanmakuParser {
  private static let decoder = JSONDecoder()

  static func parseSearchAnimes(_ data: Data) throws -> [DanmakuSeries] {
    let dto = try decodeWithLogging(DanmuSearchAnimeResponseDTO.self, from: data, context: "search/anime")
    guard let animes = dto.animes else { return [] }
    return animes.compactMap { item in
      guard let animeID = item.animeId?.value, animeID > 0,
            let rawTitle = item.animeTitle?.value
      else { return nil }
      let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !title.isEmpty else { return nil }
      let tag = normalizeSourceTag(item.source) ?? extractSourceTag(fromTitle: title)
      return DanmakuSeries(
        animeID: animeID,
        title: title,
        typeDescription: nonEmpty(item.typeDescription),
        sourceTag: tag,
        releaseYear: parseYear(startDate: item.startDate, title: title),
        episodeCount: item.episodeCount?.value,
        imageURLString: nonEmpty(item.imageUrl)
      )
    }
  }

  static func parseSeriesDetail(_ data: Data) throws -> DanmakuSeriesDetail {
    let dto = try decodeWithLogging(DanmuBangumiResponseDTO.self, from: data, context: "bangumi")
    guard let bangumi = dto.bangumi,
          let animeID = bangumi.animeId?.value, animeID > 0
    else {
      throw DanmakuParserError.invalidPayload("Missing bangumi object")
    }
    let animeTitle = (bangumi.animeTitle?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let tag = normalizeSourceTag(bangumi.source) ?? extractSourceTag(fromTitle: animeTitle)
    let episodes = (bangumi.episodes ?? []).compactMap { ep -> DanmakuEpisode? in
      guard let episodeID = ep.episodeId?.value, episodeID > 0 else { return nil }
      let epTitle = (ep.episodeTitle?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let rawNum = ep.episodeNumber?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return DanmakuEpisode(
        episodeID: episodeID,
        title: epTitle.isEmpty ? "#\(episodeID)" : epTitle,
        episodeNumberRaw: rawNum,
        parsedEpisodeNumber: parseEpisodeNumber(from: rawNum, fallbackTitle: epTitle),
        seasonID: nonEmpty(ep.seasonId?.value)
      )
    }
    return DanmakuSeriesDetail(
      animeID: animeID,
      title: animeTitle.isEmpty ? "#\(animeID)" : animeTitle,
      typeDescription: nonEmpty(bangumi.typeDescription),
      sourceTag: tag,
      episodes: episodes
    )
  }

  /// 过滤 `danmu_api` 对未命中请求返回的占位假匹配（animeId == 0 或 typeDescription == "链接解析"）
  static func parseMatchCandidates(_ data: Data) throws -> [DanmakuMatchCandidate] {
    let dto = try decodeWithLogging(DanmuMatchResponseDTO.self, from: data, context: "match")
    guard let matches = dto.matches, !matches.isEmpty else { return [] }
    return matches.compactMap { item in
      guard let animeID = item.animeId?.value, animeID > 0,
            let episodeID = item.episodeId?.value, episodeID > 0
      else {
        return nil
      }
      let typeDesc = item.typeDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let epTitle = (item.episodeTitle?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let animeTitle = (item.animeTitle?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard typeDesc != "链接解析",
            !epTitle.hasPrefix("【unknown】")
      else {
        return nil
      }
      let tag = extractSourceTag(fromTitle: animeTitle) ?? extractLeadingBracketTag(from: epTitle)
      return DanmakuMatchCandidate(
        episodeID: episodeID,
        animeID: animeID,
        animeTitle: animeTitle,
        episodeTitle: epTitle,
        typeDescription: nonEmpty(typeDesc),
        sourceTag: tag,
        shiftSeconds: item.shift?.value ?? 0
      )
    }
  }

  /// 同时兼容 `comment/{id}`（无外壳）与 `comment?url=`（带外壳）两种 JSON 格式
  static func parseCommentsJSON(
    _ data: Data,
    commentID: Int,
    animeID: Int? = nil,
    animeTitle: String? = nil,
    episodeTitle: String? = nil,
    sourceTag: String? = nil
  ) throws -> DanmakuCommentPackage {
    let dto = try decodeWithLogging(DanmuCommentsResponseDTO.self, from: data, context: "comment/\(commentID)")
    let rawComments = dto.comments ?? []
    var parsed: [DanmakuComment] = []
    parsed.reserveCapacity(rawComments.count)

    for (index, raw) in rawComments.enumerated() {
      guard let message = raw.m else { continue }
      let normalizedText = normalizeCommentText(message)
      guard !normalizedText.isEmpty else { continue }

      let parts = (raw.p ?? "").split(separator: ",", omittingEmptySubsequences: false)
      let parsedTime = raw.t?.value ?? (parts.count > 0 ? Double(parts[0].trimmingCharacters(in: .whitespaces)) : nil) ?? 0
      let safeTime = parsedTime.isFinite ? max(parsedTime, 0) : 0
      let rawMode = parts.count > 1 ? (Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 1) : 1
      let rawColor = parts.count > 2 ? (UInt32(parts[2].trimmingCharacters(in: .whitespaces)) ?? 0xFFFFFF) : 0xFFFFFF
      let commentTag = parts.count > 3 ? nonEmpty(String(parts[3])) : nil

      parsed.append(
        DanmakuComment(
          id: raw.cid?.value ?? Int64(index + 1),
          timeSeconds: safeTime,
          mode: DanmakuMode(rawMode: rawMode),
          colorRGB: rawColor & 0xFFFFFF,
          text: normalizedText,
          sourceTag: commentTag
        )
      )
    }

    parsed.sort { lhs, rhs in
      if lhs.timeSeconds != rhs.timeSeconds {
        return lhs.timeSeconds < rhs.timeSeconds
      }
      return lhs.id < rhs.id
    }

    let resolvedSource = normalizeSourceTag(sourceTag) ?? extractSourceTag(fromTitle: animeTitle ?? "")
    let resolvedDuration = dto.videoDuration.map { Int($0.value.rounded()) }
    return DanmakuCommentPackage(
      commentID: commentID,
      animeID: animeID,
      animeTitle: nonEmpty(animeTitle),
      episodeTitle: nonEmpty(episodeTitle),
      sourceTag: resolvedSource,
      videoDurationSeconds: resolvedDuration,
      comments: parsed
    )
  }

  /// 解析分集号；排除 SP / PV / OVA / OAD / 预告 / 花絮 / 彩蛋 避免误配正片
  static func parseEpisodeNumber(from raw: String?, fallbackTitle: String) -> Int? {
    let trimmedTitle = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let upperTitle = trimmedTitle.uppercased()
    let trimmedRaw = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let upperRaw = trimmedRaw.uppercased()

    let specialTokens = ["SP", "PV", "OVA", "OAD", "NCOP", "NCED", "预告", "花絮", "彩蛋", "特辑", "番外"]
    if specialTokens.contains(where: { upperRaw.contains($0) }) {
      return nil
    }
    if !trimmedRaw.isEmpty, let direct = Int(trimmedRaw), direct > 0 {
      if specialTokens.contains(where: { upperTitle.hasPrefix($0) || upperTitle.contains(" \($0)") || upperTitle.contains("[\($0)") }) {
        return nil
      }
      return direct
    }
    if specialTokens.contains(where: { upperTitle.contains($0) }) {
      return nil
    }

    let patterns = [
      #"第\s*(\d{1,4})\s*[集话話]"#,
      #"(?i)\bEP?\s*(\d{1,4})\b"#,
      #"(?:^|\s|[-_])(\d{1,3})(?:\s|$)"#,
    ]
    for pattern in patterns {
      if let value = firstCapturedInt(in: trimmedRaw.isEmpty ? trimmedTitle : trimmedRaw, pattern: pattern), value > 0 {
        return value
      }
      if !trimmedRaw.isEmpty, let value = firstCapturedInt(in: trimmedTitle, pattern: pattern), value > 0 {
        return value
      }
    }
    return nil
  }

  static func extractSourceTag(fromTitle title: String) -> String? {
    let lower = title.lowercased()
    if let range = lower.range(of: "from ", options: .backwards) {
      let suffix = lower[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
      let token = suffix.split(whereSeparator: { $0.isWhitespace || $0 == ")" || $0 == "]" }).first
      if let token, !token.isEmpty {
        return String(token)
      }
    }
    return extractLeadingBracketTag(from: title)
  }

  static func extractLeadingBracketTag(from text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("【"), let close = trimmed.firstIndex(of: "】") {
      let inner = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !inner.isEmpty, inner.lowercased() != "unknown" {
        return inner.lowercased()
      }
    }
    return nil
  }

  static func parseYear(startDate: String?, title: String) -> Int? {
    if let startDate, startDate.count >= 4, let year = Int(startDate.prefix(4)), (1900...2100).contains(year) {
      return year
    }
    if let year = firstCapturedInt(in: title, pattern: #"\(((?:19|20)\d{2})\)"#), (1900...2100).contains(year) {
      return year
    }
    return nil
  }

  private static func decodeWithLogging<T: Decodable>(
    _ type: T.Type,
    from data: Data,
    context: String
  ) throws -> T {
    do {
      return try decoder.decode(type, from: data)
    } catch let error as DecodingError {
      let pathDetail = codingPathDescription(for: error)
      danmakuLogger.error(
        "Decode failed for \(context, privacy: .public) [bytes=\(data.count), path=\(pathDetail, privacy: .public)]: \(String(describing: error), privacy: .public)"
      )
      throw error
    } catch {
      danmakuLogger.error(
        "Decode failed for \(context, privacy: .public) [bytes=\(data.count)]: \(error.localizedDescription, privacy: .public)"
      )
      throw error
    }
  }

  private static func codingPathDescription(for error: DecodingError) -> String {
    let path: [CodingKey]
    switch error {
    case let .typeMismatch(_, ctx), let .valueNotFound(_, ctx), let .keyNotFound(_, ctx), let .dataCorrupted(ctx):
      path = ctx.codingPath
    @unknown default:
      path = []
    }
    return path.isEmpty ? "<root>" : path.map(\.stringValue).joined(separator: ".")
  }

  private static func normalizeCommentText(_ raw: String) -> String {
    raw
      .replacingOccurrences(of: "\r\n", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func normalizeSourceTag(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
          !trimmed.isEmpty,
          trimmed != "unknown"
    else { return nil }
    return trimmed
  }

  private static func nonEmpty(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    return trimmed
  }

  private static func firstCapturedInt(in text: String, pattern: String) -> Int? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    guard let match = regex.firstMatch(in: text, range: range),
          match.numberOfRanges >= 2,
          let captureRange = Range(match.range(at: 1), in: text)
    else { return nil }
    return Int(text[captureRange])
  }
}
