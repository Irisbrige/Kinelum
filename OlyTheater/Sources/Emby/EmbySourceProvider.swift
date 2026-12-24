import Foundation
import OlyPlaybackModel

/// Emby 播放源协议实现（完整支持多服务器并发匹配、Direct Play 与进度回写）
nonisolated final class EmbySourceProvider: MediaSourceProvider {
  let kind: MediaSourceKind = .emby
  let apiClient: EmbyAPIClient

  init(apiClient: EmbyAPIClient = EmbyAPIClient()) {
    self.apiClient = apiClient
  }

  func testConnection(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceConnectionInfo {
    let start = Date.now
    let info = try await apiClient.fetchSystemInfo(baseURL: config.baseURL, secret: secret)
    var userDisplayName: String?
    if let users = try? await apiClient.fetchUsers(baseURL: config.baseURL, secret: secret) {
      if let userID = secret.userID, let match = users.first(where: { $0.id == userID }) {
        userDisplayName = match.name
      } else {
        userDisplayName = users.first?.name
      }
    }
    let elapsedMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
    return SourceConnectionInfo(
      serverName: info.serverName ?? config.displayName,
      serverVersion: info.version,
      userDisplayName: userDisplayName,
      latencyMs: elapsedMs
    )
  }

  func resolveMovieStreams(
    context: MediaLookupContext,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] {
    let userID = try await resolveUserID(config: config, secret: secret)
    let start = Date.now

    let providerQuery = Self.providerIDQuery(for: context)
    var items = try await apiClient.fetchItems(
      baseURL: config.baseURL,
      userID: userID,
      secret: secret,
      queryItems: [
        URLQueryItem(name: "AnyProviderIdEquals", value: providerQuery),
        URLQueryItem(name: "IncludeItemTypes", value: "Movie"),
        URLQueryItem(name: "Recursive", value: "true"),
        URLQueryItem(name: "Fields", value: "MediaSources,ProviderIds,UserData,Path"),
      ]
    )

    // 若服务端未写入 TMDB/IMDb ID，降级按片名 + 年份二次校验
    if items.isEmpty {
      var fallbackQuery: [URLQueryItem] = [
        URLQueryItem(name: "SearchTerm", value: context.title),
        URLQueryItem(name: "IncludeItemTypes", value: "Movie"),
        URLQueryItem(name: "Recursive", value: "true"),
        URLQueryItem(name: "Fields", value: "MediaSources,ProviderIds,UserData,Path"),
      ]
      if let year = context.releaseYear {
        fallbackQuery.append(URLQueryItem(name: "Years", value: "\(year - 1),\(year),\(year + 1)"))
      }
      let candidates = try await apiClient.fetchItems(
        baseURL: config.baseURL,
        userID: userID,
        secret: secret,
        queryItems: fallbackQuery
      )
      items = candidates.filter { Self.matchesFallbackTitle($0, context: context) }
    }

    let latencyMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
    return items.flatMap { Self.mapToStreams(item: $0, config: config, latencyMs: latencyMs) }
  }

  func resolveEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    episode: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] {
    let userID = try await resolveUserID(config: config, secret: secret)
    let start = Date.now

    let providerQuery = Self.providerIDQuery(for: context)
    var seriesItems = try await apiClient.fetchItems(
      baseURL: config.baseURL,
      userID: userID,
      secret: secret,
      queryItems: [
        URLQueryItem(name: "AnyProviderIdEquals", value: providerQuery),
        URLQueryItem(name: "IncludeItemTypes", value: "Series"),
        URLQueryItem(name: "Recursive", value: "true"),
        URLQueryItem(name: "Fields", value: "ProviderIds"),
      ]
    )

    if seriesItems.isEmpty {
      let candidates = try await apiClient.fetchItems(
        baseURL: config.baseURL,
        userID: userID,
        secret: secret,
        queryItems: [
          URLQueryItem(name: "SearchTerm", value: context.title),
          URLQueryItem(name: "IncludeItemTypes", value: "Series"),
          URLQueryItem(name: "Recursive", value: "true"),
          URLQueryItem(name: "Fields", value: "ProviderIds"),
        ]
      )
      seriesItems = candidates.filter { Self.matchesFallbackTitle($0, context: context) }
    }

    guard let series = seriesItems.first else { return [] }
    let episodes = try await apiClient.fetchEpisodes(
      baseURL: config.baseURL,
      seriesID: series.id,
      season: season,
      userID: userID,
      secret: secret
    )
    let matched = episodes.filter { $0.indexNumber == episode }
    let latencyMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
    return matched.flatMap { Self.mapToStreams(item: $0, config: config, latencyMs: latencyMs) }
  }

  func buildPlaybackTicket(
    for stream: ResolvedStream,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> PlaybackTicket {
    let userID = try await resolveUserID(config: config, secret: secret)
    let info = try await apiClient.fetchPlaybackInfo(
      baseURL: config.baseURL,
      itemID: stream.remoteItemID,
      userID: userID,
      mediaSourceID: stream.mediaSourceID,
      secret: secret
    )
    let mediaSource = info.mediaSources?.first(where: { $0.id == stream.mediaSourceID })
      ?? info.mediaSources?.first
    let headers = await apiClient.authHeaders(secret: secret)

    let playURL: URL
    if let direct = mediaSource?.directStreamUrl, !direct.isEmpty {
      if direct.hasPrefix("http://") || direct.hasPrefix("https://"), let abs = URL(string: direct) {
        playURL = abs
      } else if let rel = URL(string: direct, relativeTo: config.baseURL)?.absoluteURL {
        playURL = rel
      } else {
        playURL = try await apiClient.directPlayURL(
          baseURL: config.baseURL,
          itemID: stream.remoteItemID,
          mediaSourceID: stream.mediaSourceID,
          token: secret.accessToken
        )
      }
    } else if mediaSource?.sourceProtocol?.caseInsensitiveCompare("Http") == .orderedSame,
              let path = mediaSource?.path,
              let directHTTP = URL(string: path)
    {
      playURL = directHTTP
    } else {
      playURL = try await apiClient.directPlayURL(
        baseURL: config.baseURL,
        itemID: stream.remoteItemID,
        mediaSourceID: stream.mediaSourceID,
        token: secret.accessToken
      )
    }

    var externalSubtitles: [ExternalSubtitleOption] = []
    for sub in (mediaSource?.mediaStreams ?? []) where sub.type == "Subtitle" && sub.isExternal == true {
      let format = (sub.codec ?? "srt").lowercased()
      if let subURL = await apiClient.externalSubtitleURL(
        baseURL: config.baseURL,
        itemID: stream.remoteItemID,
        mediaSourceID: stream.mediaSourceID,
        streamIndex: sub.index,
        codec: format,
        deliveryPath: sub.deliveryUrl
      ) {
        externalSubtitles.append(
          ExternalSubtitleOption(
            id: "\(stream.mediaSourceID)-sub-\(sub.index)",
            title: sub.displayTitle ?? sub.language?.uppercased() ?? "Subtitle \(sub.index)",
            languageCode: sub.language,
            url: subURL,
            httpHeaders: headers,
            format: format
          )
        )
      }
    }

    return PlaybackTicket(
      stream: stream,
      playbackSource: PlaybackSource(url: playURL, httpHeaders: headers),
      externalSubtitles: externalSubtitles,
      introRange: nil,
      creditsStart: nil,
      playSessionID: info.playSessionId
    )
  }

  func reportPlaybackProgress(
    _ report: PlaybackProgressReport,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async {
    guard config.syncWatchProgress,
          let userID = try? await resolveUserID(config: config, secret: secret)
    else { return }
    await apiClient.reportPlayback(
      baseURL: config.baseURL,
      userID: userID,
      secret: secret,
      report: report
    )
  }

  func fetchContinueWatching(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [RemoteProgressItem] {
    guard config.syncWatchProgress else { return [] }
    let userID = try await resolveUserID(config: config, secret: secret)
    let items = try await apiClient.fetchResumeItems(
      baseURL: config.baseURL,
      userID: userID,
      secret: secret
    )

    let isoFormatter = ISO8601DateFormatter()
    var results: [RemoteProgressItem] = []
    for item in items {
      guard let tmdbStr = item.providerIds?["Tmdb"] ?? item.providerIds?["tmdb"],
            let tmdbID = Int(tmdbStr)
      else { continue }
      let kind: MediaKind = (item.type == "Episode") ? .tv : .movie
      let posSec = Double(item.userData?.playbackPositionTicks ?? 0) / 10_000_000.0
      let durSec = Double(item.runTimeTicks ?? 0) / 10_000_000.0
      let playedAt = item.userData?.lastPlayedDate.flatMap { isoFormatter.date(from: $0) } ?? .now

      results.append(
        RemoteProgressItem(
          sourceID: config.id,
          canonicalID: CanonicalMediaID(kind: kind, tmdbID: tmdbID),
          seasonNumber: item.parentIndexNumber,
          episodeNumber: item.indexNumber,
          positionSeconds: posSec,
          durationSeconds: durSec,
          isWatched: item.userData?.played ?? false,
          lastPlayedAt: playedAt
        )
      )
    }
    return results
  }

  // MARK: - Helpers

  private func resolveUserID(config: MediaSourceConfig, secret: MediaSourceSecret) async throws -> String {
    if let userID = secret.userID, !userID.isEmpty {
      return userID
    }
    let users = try await apiClient.fetchUsers(baseURL: config.baseURL, secret: secret)
    guard let first = users.first else {
      throw EmbyAPIError.missingUserID
    }
    return first.id
  }

  private static func providerIDQuery(for context: MediaLookupContext) -> String {
    var ids = ["tmdb.\(context.canonicalID.tmdbID)"]
    if let imdbID = context.imdbID, !imdbID.isEmpty {
      ids.append("imdb.\(imdbID)")
    }
    return ids.joined(separator: ",")
  }

  private static func matchesFallbackTitle(_ item: EmbyItemDTO, context: MediaLookupContext) -> Bool {
    let lhs = normalizeTitle(item.name)
    let targets = [context.title, context.originalTitle].compactMap { $0.map(normalizeTitle) }
    guard targets.contains(lhs) else { return false }
    if let expectedYear = context.releaseYear, let actualYear = item.productionYear {
      return abs(expectedYear - actualYear) <= 1
    }
    return true
  }

  private static func normalizeTitle(_ raw: String) -> String {
    raw.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .joined()
  }

  private static func mapToStreams(
    item: EmbyItemDTO,
    config: MediaSourceConfig,
    latencyMs: Int
  ) -> [ResolvedStream] {
    let sources = item.mediaSources ?? []
    if sources.isEmpty {
      return [
        ResolvedStream(
          id: "\(config.id.uuidString):\(item.id):\(item.id)",
          sourceID: config.id,
          sourceName: config.displayName,
          sourceKind: .emby,
          remoteItemID: item.id,
          mediaSourceID: item.id,
          displayLabel: item.name,
          container: nil,
          width: nil,
          height: nil,
          videoCodec: nil,
          hdrFormat: nil,
          audioSummary: nil,
          bitRate: nil,
          fileSizeBytes: nil,
          latencyMs: latencyMs
        ),
      ]
    }

    return sources.map { ms in
      let videoStream = ms.mediaStreams?.first(where: { $0.type == "Video" })
      let audioStream = ms.mediaStreams?.first(where: { $0.type == "Audio" })

      let hdrFormat: String? = {
        let rangeType = (videoStream?.videoRangeType ?? videoStream?.videoRange ?? "").uppercased()
        if rangeType.contains("DOVI") || rangeType.contains("DOLBY") { return "Dolby Vision" }
        if rangeType.contains("HDR10PLUS") { return "HDR10+" }
        if rangeType.contains("HDR") || rangeType.contains("HLG") { return "HDR" }
        return nil
      }()

      let audioSummary: String? = {
        guard let audioStream else { return nil }
        if let title = audioStream.displayTitle, !title.isEmpty { return title }
        let codec = audioStream.codec?.uppercased() ?? "Audio"
        if let layout = audioStream.channelLayout { return "\(codec) \(layout)" }
        if let ch = audioStream.channels { return "\(codec) \(ch)ch" }
        return codec
      }()

      let label = ms.name?.isEmpty == false ? ms.name! : item.name
      return ResolvedStream(
        id: "\(config.id.uuidString):\(item.id):\(ms.id)",
        sourceID: config.id,
        sourceName: config.displayName,
        sourceKind: .emby,
        remoteItemID: item.id,
        mediaSourceID: ms.id,
        displayLabel: label,
        container: ms.container?.uppercased(),
        width: videoStream?.width,
        height: videoStream?.height,
        videoCodec: videoStream?.codec?.uppercased(),
        hdrFormat: hdrFormat,
        audioSummary: audioSummary,
        bitRate: ms.bitrate,
        fileSizeBytes: ms.size,
        latencyMs: latencyMs
      )
    }
  }
}
