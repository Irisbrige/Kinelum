import Foundation

/// 四级弹幕匹配编排器（独立 actor，不直接持有 SwiftData ModelContext）
actor DanmakuCoordinator {
  static let autoSearchConfidenceThreshold: Double = 0.70
  static let defaultUnavailableCooldownSeconds: TimeInterval = 60

  private let provider: any DanmakuProvider
  private let nowProvider: @Sendable () -> Date
  private var unavailableUntil: Date?

  init(
    provider: any DanmakuProvider,
    nowProvider: @escaping @Sendable () -> Date = { .now }
  ) {
    self.provider = provider
    self.nowProvider = nowProvider
  }

  func currentUnavailableCooldownRemaining() -> Int? {
    guard let until = unavailableUntil else { return nil }
    let remaining = until.timeIntervalSince(nowProvider())
    guard remaining > 0 else {
      unavailableUntil = nil
      return nil
    }
    return Int(ceil(remaining))
  }

  func clearCooldown() {
    unavailableUntil = nil
  }

  /// 执行四级智能匹配：Level 0 单集记忆 → Level 1 同季复用 → Level 2 POST /match → Level 3 搜片兜底
  func resolve(
    context: DanmakuLookupContext,
    episodeBinding: DanmakuBinding?,
    seriesBinding: DanmakuBinding?
  ) async throws -> DanmakuResolutionOutcome {
    if let remaining = currentUnavailableCooldownRemaining() {
      throw RelayClientError.danmuUnavailable(retryAfterSeconds: remaining)
    }

    do {
      // Level 0: 单集精准记忆
      if let epBinding = episodeBinding, let episodeID = epBinding.episodeID {
        let package = try await provider.fetchComments(
          commentID: episodeID,
          animeID: epBinding.animeID,
          animeTitle: epBinding.animeTitle,
          episodeTitle: epBinding.episodeTitle,
          sourceTag: epBinding.sourceTag
        )
        let result = DanmakuLoadResult(
          package: package,
          resolvedEpisodeID: episodeID,
          resolvedAnimeID: epBinding.animeID,
          resolvedAnimeTitle: epBinding.animeTitle,
          resolvedEpisodeTitle: epBinding.episodeTitle,
          resolvedSourceTag: epBinding.sourceTag ?? package.sourceTag,
          timeOffsetSeconds: epBinding.timeOffsetSeconds,
          candidates: [],
          matchLevel: .episodeBinding
        )
        return DanmakuResolutionOutcome(result: result, candidates: [], searchSuggestions: [])
      }

      // Level 1: 同剧同季系列复用
      if let sBinding = seriesBinding,
         context.canonicalID?.kind == .tv,
         let currentEp = context.episodeNumber
      {
        let targetEp = currentEp + sBinding.episodeNumberOffset
        if targetEp > 0, let detail = try? await provider.fetchSeriesDetail(animeID: sBinding.animeID),
           let matchedEp = detail.episodes.first(where: { $0.parsedEpisodeNumber == targetEp })
        {
          let package = try await provider.fetchComments(
            commentID: matchedEp.episodeID,
            animeID: detail.animeID,
            animeTitle: detail.title,
            episodeTitle: matchedEp.title,
            sourceTag: detail.sourceTag ?? sBinding.sourceTag
          )
          let result = DanmakuLoadResult(
            package: package,
            resolvedEpisodeID: matchedEp.episodeID,
            resolvedAnimeID: detail.animeID,
            resolvedAnimeTitle: detail.title,
            resolvedEpisodeTitle: matchedEp.title,
            resolvedSourceTag: detail.sourceTag ?? sBinding.sourceTag ?? package.sourceTag,
            timeOffsetSeconds: sBinding.timeOffsetSeconds,
            candidates: [],
            matchLevel: .seriesBinding
          )
          return DanmakuResolutionOutcome(result: result, candidates: [], searchSuggestions: [])
        }
      }

      try Task.checkCancellation()

      // Level 2: POST /api/v2/match
      let matchCandidates = try await runAutoMatch(context: context)
      if let best = bestMatchCandidate(matchCandidates, for: context) {
        let package = try await provider.fetchComments(
          commentID: best.episodeID,
          animeID: best.animeID,
          animeTitle: best.animeTitle,
          episodeTitle: best.episodeTitle,
          sourceTag: best.sourceTag
        )
        let result = DanmakuLoadResult(
          package: package,
          resolvedEpisodeID: best.episodeID,
          resolvedAnimeID: best.animeID,
          resolvedAnimeTitle: best.animeTitle,
          resolvedEpisodeTitle: best.episodeTitle,
          resolvedSourceTag: best.sourceTag ?? package.sourceTag,
          timeOffsetSeconds: best.shiftSeconds,
          candidates: matchCandidates,
          matchLevel: .autoMatch
        )
        return DanmakuResolutionOutcome(result: result, candidates: matchCandidates, searchSuggestions: [])
      }

      try Task.checkCancellation()

      // Level 3: search/anime + 置信度打分兜底
      var suggestions = try await provider.searchSeries(keyword: context.title)
      if suggestions.isEmpty,
         let original = context.originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
         !original.isEmpty,
         original.lowercased() != context.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      {
        suggestions = try await provider.searchSeries(keyword: original)
      }

      if let bestSeries = scoredBestSeries(suggestions, for: context),
         bestSeries.score >= Self.autoSearchConfidenceThreshold
      {
        let detail = try await provider.fetchSeriesDetail(animeID: bestSeries.series.animeID)
        let targetEp: DanmakuEpisode? = {
          if context.canonicalID?.kind == .tv, let epNum = context.episodeNumber {
            return detail.episodes.first(where: { $0.parsedEpisodeNumber == epNum })
          }
          if context.canonicalID?.kind == .movie {
            return detail.episodes.first(where: { $0.title.contains("原声") || $0.title.contains("正片") })
              ?? detail.episodes.first
          }
          if detail.episodes.count == 1 {
            return detail.episodes.first
          }
          return nil
        }()
        if let targetEp {
          let package = try await provider.fetchComments(
            commentID: targetEp.episodeID,
            animeID: detail.animeID,
            animeTitle: detail.title,
            episodeTitle: targetEp.title,
            sourceTag: detail.sourceTag ?? bestSeries.series.sourceTag
          )
          let result = DanmakuLoadResult(
            package: package,
            resolvedEpisodeID: targetEp.episodeID,
            resolvedAnimeID: detail.animeID,
            resolvedAnimeTitle: detail.title,
            resolvedEpisodeTitle: targetEp.title,
            resolvedSourceTag: detail.sourceTag ?? bestSeries.series.sourceTag ?? package.sourceTag,
            timeOffsetSeconds: 0,
            candidates: [],
            matchLevel: .searchFallback
          )
          return DanmakuResolutionOutcome(result: result, candidates: [], searchSuggestions: suggestions)
        }
      }

      return DanmakuResolutionOutcome(result: nil, candidates: matchCandidates, searchSuggestions: suggestions)
    } catch let error as RelayClientError {
      if case let .danmuUnavailable(retryAfter) = error {
        let delay = TimeInterval(max(retryAfter ?? Int(Self.defaultUnavailableCooldownSeconds), 5))
        unavailableUntil = nowProvider().addingTimeInterval(delay)
      }
      throw error
    }
  }

  func searchSeries(keyword: String) async throws -> [DanmakuSeries] {
    if let remaining = currentUnavailableCooldownRemaining() {
      throw RelayClientError.danmuUnavailable(retryAfterSeconds: remaining)
    }
    do {
      return try await provider.searchSeries(keyword: keyword)
    } catch let error as RelayClientError {
      if case let .danmuUnavailable(retryAfter) = error {
        let delay = TimeInterval(max(retryAfter ?? Int(Self.defaultUnavailableCooldownSeconds), 5))
        unavailableUntil = nowProvider().addingTimeInterval(delay)
      }
      throw error
    }
  }

  func fetchSeriesDetail(animeID: Int) async throws -> DanmakuSeriesDetail {
    if let remaining = currentUnavailableCooldownRemaining() {
      throw RelayClientError.danmuUnavailable(retryAfterSeconds: remaining)
    }
    do {
      return try await provider.fetchSeriesDetail(animeID: animeID)
    } catch let error as RelayClientError {
      if case let .danmuUnavailable(retryAfter) = error {
        let delay = TimeInterval(max(retryAfter ?? Int(Self.defaultUnavailableCooldownSeconds), 5))
        unavailableUntil = nowProvider().addingTimeInterval(delay)
      }
      throw error
    }
  }

  func loadComments(
    commentID: Int,
    animeID: Int?,
    animeTitle: String?,
    episodeTitle: String?,
    sourceTag: String?
  ) async throws -> DanmakuCommentPackage {
    if let remaining = currentUnavailableCooldownRemaining() {
      throw RelayClientError.danmuUnavailable(retryAfterSeconds: remaining)
    }
    do {
      return try await provider.fetchComments(
        commentID: commentID,
        animeID: animeID,
        animeTitle: animeTitle,
        episodeTitle: episodeTitle,
        sourceTag: sourceTag
      )
    } catch let error as RelayClientError {
      if case let .danmuUnavailable(retryAfter) = error {
        let delay = TimeInterval(max(retryAfter ?? Int(Self.defaultUnavailableCooldownSeconds), 5))
        unavailableUntil = nowProvider().addingTimeInterval(delay)
      }
      throw error
    }
  }

  // MARK: - Matching & Scoring Helpers

  nonisolated static func syntheticFileName(for context: DanmakuLookupContext) -> String {
    let cleanTitle = context.title.trimmingCharacters(in: .whitespacesAndNewlines)
    if context.canonicalID?.kind == .tv,
       let season = context.seasonNumber,
       let episode = context.episodeNumber
    {
      let sStr = String(format: "%02d", max(season, 0))
      let eStr = String(format: "%02d", max(episode, 0))
      return "\(cleanTitle) S\(sStr)E\(eStr).mkv"
    }
    if let year = context.releaseYear, (1900...2100).contains(year) {
      return "\(cleanTitle) (\(year)).mkv"
    }
    return "\(cleanTitle).mkv"
  }

  private func runAutoMatch(context: DanmakuLookupContext) async throws -> [DanmakuMatchCandidate] {
    if context.isCatalogBacked {
      let synthetic = Self.syntheticFileName(for: context)
      let first = try await provider.match(
        fileName: synthetic,
        fileSizeBytes: context.fileSizeBytes,
        durationSeconds: context.durationSeconds
      )
      if !first.isEmpty {
        return first
      }
      if let realName = context.fileName?.trimmingCharacters(in: .whitespacesAndNewlines),
         !realName.isEmpty,
         realName.lowercased() != synthetic.lowercased()
      {
        return try await provider.match(
          fileName: realName,
          fileSizeBytes: context.fileSizeBytes,
          durationSeconds: context.durationSeconds
        )
      }
      return []
    }

    let rawName = context.fileName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let fallback = (rawName?.isEmpty == false ? rawName! : context.title)
    return try await provider.match(
      fileName: fallback,
      fileSizeBytes: context.fileSizeBytes,
      durationSeconds: context.durationSeconds
    )
  }

  private func bestMatchCandidate(
    _ candidates: [DanmakuMatchCandidate],
    for context: DanmakuLookupContext
  ) -> DanmakuMatchCandidate? {
    guard !candidates.isEmpty else { return nil }
    return candidates.max { lhs, rhs in
      matchCandidateScore(lhs, for: context) < matchCandidateScore(rhs, for: context)
    }
  }

  private func matchCandidateScore(_ candidate: DanmakuMatchCandidate, for context: DanmakuLookupContext) -> Double {
    var score = Self.titleSimilarity(
      query: context.title,
      candidate: Self.stripSourceAnnotations(candidate.animeTitle)
    ) * 0.65
    if let year = context.releaseYear,
       let candYear = DanmakuParser.parseYear(startDate: nil, title: candidate.animeTitle)
    {
      if candYear == year { score += 0.2 }
      else if abs(candYear - year) == 1 { score += 0.08 }
      else { score -= 0.15 }
    }
    if context.canonicalID?.kind == .tv, let season = context.seasonNumber {
      if Self.matchesSeasonNumber(candidate.animeTitle, season: season) {
        score += 0.15
      } else if let detected = Self.detectedSeasonNumber(in: candidate.animeTitle), detected != season {
        score -= 0.25
      }
    }
    return score
  }

  nonisolated static func scoreSeries(_ series: DanmakuSeries, for context: DanmakuLookupContext) -> Double {
    let cleanCandidate = stripSourceAnnotations(series.title)
    let primarySim = titleSimilarity(query: context.title, candidate: cleanCandidate)
    let origSim = context.originalTitle.map { titleSimilarity(query: $0, candidate: cleanCandidate) } ?? 0
    var score = max(primarySim, origSim) * 0.72

    if let targetYear = context.releaseYear, let candYear = series.releaseYear {
      let diff = abs(targetYear - candYear)
      if diff == 0 {
        score += 0.16
      } else if diff == 1 {
        score += 0.08
      } else {
        score -= 0.20
      }
    }

    if let kind = context.canonicalID?.kind {
      let typeDesc = (series.typeDescription ?? "").lowercased()
      let isMovieType = typeDesc.contains("电影") || typeDesc.contains("movie") || typeDesc.contains("剧场")
      if kind == .movie {
        score += isMovieType ? 0.12 : -0.15
      } else if kind == .tv {
        score += isMovieType ? -0.15 : 0.06
        if let season = context.seasonNumber {
          if matchesSeasonNumber(series.title, season: season) {
            score += 0.08
          } else if let detected = detectedSeasonNumber(in: series.title), detected != season {
            score -= 0.30
          }
        }
      }
    }

    return min(max(score, 0), 1.0)
  }

  private func scoredBestSeries(
    _ list: [DanmakuSeries],
    for context: DanmakuLookupContext
  ) -> (series: DanmakuSeries, score: Double)? {
    guard !list.isEmpty else { return nil }
    return list
      .map { (series: $0, score: Self.scoreSeries($0, for: context)) }
      .max { $0.score < $1.score }
  }

  nonisolated static func stripSourceAnnotations(_ raw: String) -> String {
    var text = raw
    if let idx = text.lowercased().range(of: "from ") {
      text = String(text[..<idx.lowerBound])
    }
    text = text.replacingOccurrences(of: #"【[^】]*】"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\((?:19|20)\d{2}\)"#, with: "", options: .regularExpression)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  nonisolated static func titleSimilarity(query: String, candidate: String) -> Double {
    let q = normalizeTitleForComparison(query)
    let c = normalizeTitleForComparison(candidate)
    guard !q.isEmpty, !c.isEmpty else { return 0 }
    if q == c { return 1.0 }
    if c.contains(q) || q.contains(c) {
      let minLen = Double(min(q.count, c.count))
      let maxLen = Double(max(q.count, c.count))
      return 0.72 + 0.25 * (minLen / maxLen)
    }
    let qSet = Set(q)
    let cSet = Set(c)
    let intersection = Double(qSet.intersection(cSet).count)
    let union = Double(qSet.union(cSet).count)
    return union > 0 ? (intersection / union) * 0.8 : 0
  }

  private nonisolated static func normalizeTitleForComparison(_ raw: String) -> String {
    let stripped = stripSourceAnnotations(raw).lowercased()
    return stripped.filter { $0.isLetter || $0.isNumber }
  }

  private nonisolated static func matchesSeasonNumber(_ title: String, season: Int) -> Bool {
    guard let detected = detectedSeasonNumber(in: title) else {
      return season == 1
    }
    return detected == season
  }

  private nonisolated static func detectedSeasonNumber(in title: String) -> Int? {
    let chineseMap: [(String, Int)] = [
      ("第一季", 1), ("第二季", 2), ("第三季", 3), ("第四季", 4), ("第五季", 5),
      ("第六季", 6), ("第七季", 7), ("第八季", 8), ("第九季", 9), ("第十季", 10),
    ]
    for (token, num) in chineseMap where title.contains(token) {
      return num
    }
    let patterns = [
      #"第\s*(\d{1,2})\s*季"#,
      #"(?i)season\s*(\d{1,2})"#,
      #"(?i)\bS(\d{1,2})\b"#,
    ]
    for pattern in patterns {
      if let regex = try? NSRegularExpression(pattern: pattern),
         let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
         match.numberOfRanges >= 2,
         let range = Range(match.range(at: 1), in: title),
         let value = Int(title[range])
      {
        return value
      }
    }
    return nil
  }
}
