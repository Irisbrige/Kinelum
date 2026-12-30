import Foundation
import KineModel

/// Emby 播放源协议实现（完整支持多服务器并发匹配、媒体库白名单、整季批量映射、源直览/直搜、可播索引与进度回写）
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
    if let userID = secret.userID, !userID.isEmpty,
       let user = try? await apiClient.fetchUser(baseURL: config.baseURL, userID: userID, secret: secret)
    {
      userDisplayName = user.name
    } else if let users = try? await apiClient.fetchUsers(baseURL: config.baseURL, secret: secret) {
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

  func fetchLibraries(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceLibrary] {
    let userID = try await resolveUserID(config: config, secret: secret)
    let views = try await apiClient.fetchUserViews(
      baseURL: config.baseURL,
      userID: userID,
      secret: secret
    )
    return views.map { view in
      SourceLibrary(
        id: view.id,
        name: view.name,
        collectionType: view.collectionType,
        itemCount: view.childCount
      )
    }
  }

  func resolveMovieStreams(
    context: MediaLookupContext,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] {
    let userID = try await resolveUserID(config: config, secret: secret)
    let start = Date.now

    let providerQuery = Self.providerIDQuery(for: context)
    var items = try await fetchItemsRespectingLibraries(
      config: config,
      userID: userID,
      secret: secret,
      baseQueryItems: [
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
      let candidates = try await fetchItemsRespectingLibraries(
        config: config,
        userID: userID,
        secret: secret,
        baseQueryItems: fallbackQuery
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
    let byEpisode = try await resolveSeasonEpisodeStreams(
      context: context,
      season: season,
      config: config,
      secret: secret
    ) ?? [:]
    return byEpisode[episode] ?? []
  }

  /// 整季批量映射：1 次 Series 查询 + 1 次 Episodes 查询，返回该季全部分集的流列表
  func resolveSeasonEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [Int: [ResolvedStream]]? {
    let userID = try await resolveUserID(config: config, secret: secret)
    let start = Date.now

    let providerQuery = Self.providerIDQuery(for: context)
    var seriesItems = try await fetchItemsRespectingLibraries(
      config: config,
      userID: userID,
      secret: secret,
      baseQueryItems: [
        URLQueryItem(name: "AnyProviderIdEquals", value: providerQuery),
        URLQueryItem(name: "IncludeItemTypes", value: "Series"),
        URLQueryItem(name: "Recursive", value: "true"),
        URLQueryItem(name: "Fields", value: "ProviderIds"),
      ]
    )

    if seriesItems.isEmpty {
      let candidates = try await fetchItemsRespectingLibraries(
        config: config,
        userID: userID,
        secret: secret,
        baseQueryItems: [
          URLQueryItem(name: "SearchTerm", value: context.title),
          URLQueryItem(name: "IncludeItemTypes", value: "Series"),
          URLQueryItem(name: "Recursive", value: "true"),
          URLQueryItem(name: "Fields", value: "ProviderIds"),
        ]
      )
      seriesItems = candidates.filter { Self.matchesFallbackTitle($0, context: context) }
    }

    guard let series = seriesItems.first else { return [:] }
    let episodes = try await apiClient.fetchEpisodes(
      baseURL: config.baseURL,
      seriesID: series.id,
      season: season,
      userID: userID,
      secret: secret
    )
    let latencyMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)

    var grouped: [Int: [ResolvedStream]] = [:]
    for ep in episodes {
      guard let epNum = ep.indexNumber else { continue }
      let streams = Self.mapToStreams(item: ep, config: config, latencyMs: latencyMs)
      grouped[epNum, default: []].append(contentsOf: streams)
    }
    return grouped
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

    let containerExt = Self.normalizedContainerExtension(mediaSource?.container ?? stream.container)
    let playURL: URL
    if let direct = mediaSource?.directStreamUrl, !direct.isEmpty,
       let resolved = Self.resolveDirectStreamURL(direct, baseURL: config.baseURL, token: secret.accessToken)
    {
      playURL = resolved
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
        token: secret.accessToken,
        containerExtension: containerExt
      )
    }

    let authHeaders = await apiClient.authHeaders(secret: secret)
    let playbackHeaders = EmbyAPIClient.mergedPlaybackHeaders(
      targetURL: playURL,
      baseURL: config.baseURL,
      requiredHeaders: mediaSource?.requiredHttpHeaders,
      authHeaders: authHeaders
    )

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
        let subHeaders = EmbyAPIClient.isSameOrigin(subURL, as: config.baseURL) ? authHeaders : [:]
        externalSubtitles.append(
          ExternalSubtitleOption(
            id: "\(stream.mediaSourceID)-sub-\(sub.index)",
            title: sub.displayTitle ?? sub.language?.uppercased() ?? "Subtitle \(sub.index)",
            languageCode: sub.language,
            url: subURL,
            httpHeaders: subHeaders,
            format: format
          )
        )
      }
    }

    let itemDetail = try? await apiClient.fetchItemDetail(
      baseURL: config.baseURL,
      userID: userID,
      itemID: stream.remoteItemID,
      secret: secret
    )
    let markers = Self.extractIntroAndCredits(from: itemDetail?.chapters ?? [], totalDurationTicks: itemDetail?.runTimeTicks)

    return PlaybackTicket(
      stream: stream,
      playbackSource: PlaybackSource(url: playURL, httpHeaders: playbackHeaders),
      externalSubtitles: externalSubtitles,
      introRange: markers.introRange,
      creditsStart: markers.creditsStart,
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

    var results: [RemoteProgressItem] = []
    for item in items {
      guard let tmdbStr = item.providerIds?["Tmdb"] ?? item.providerIds?["tmdb"],
            let tmdbID = Int(tmdbStr)
      else { continue }
      let kind: MediaKind = (item.type == "Episode") ? .tv : .movie
      let posSec = Double(item.userData?.playbackPositionTicks ?? 0) / 10_000_000.0
      let durSec = Double(item.runTimeTicks ?? 0) / 10_000_000.0
      // 严禁在解析失败或缺失时回退到 .now，否则会导致排序错乱且每次刷新都被判定为数据变化
      let playedAt = Self.parseEmbyDate(item.userData?.lastPlayedDate) ?? .distantPast

      results.append(
        RemoteProgressItem(
          sourceID: config.id,
          canonicalID: CanonicalMediaID(kind: kind, tmdbID: tmdbID),
          seasonNumber: item.parentIndexNumber,
          episodeNumber: item.indexNumber,
          positionSeconds: posSec,
          durationSeconds: durSec,
          isWatched: item.userData?.played ?? false,
          titleSnapshot: kind == .tv ? (item.seriesName ?? item.name) : item.name,
          episodeTitleSnapshot: kind == .tv ? item.name : nil,
          lastPlayedAt: playedAt
        )
      )
    }
    return results
  }

  /// 解析 Emby 返回的 ISO-8601 时间字符串（兼容 .NET 7 位小数秒、毫秒、无小数秒及带时区偏移格式）
  static func parseEmbyDate(_ raw: String?) -> Date? {
    guard let raw, !raw.isEmpty else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: raw) {
      return date
    }
    let standard = ISO8601DateFormatter()
    standard.formatOptions = [.withInternetDateTime]
    if let date = standard.date(from: raw) {
      return date
    }
    // 部分 Foundation 版本对超过 3 位的小数秒（如 .1234567Z）解析失败，归一化为毫秒重试
    if let dotIndex = raw.firstIndex(of: ".") {
      let afterDot = raw.index(after: dotIndex)
      let suffixStart = raw[afterDot...].firstIndex(where: { !$0.isNumber }) ?? raw.endIndex
      let fraction = raw[afterDot..<suffixStart]
      if fraction.count > 3 {
        let normalized = String(raw[..<afterDot]) + fraction.prefix(3) + raw[suffixStart...]
        return fractional.date(from: normalized)
      }
    }
    return nil
  }

  func browseItems(
    parentID: String?,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceBrowseItem] {
    try await browseItemsPage(
      parentID: parentID,
      parentKind: nil,
      startIndex: 0,
      limit: 200,
      filter: .default,
      config: config,
      secret: secret
    ).items
  }

  func browseItemsPage(
    parentID: String?,
    parentKind: SourceBrowseItemKind?,
    startIndex: Int,
    limit: Int,
    filter: SourceBrowseFilter,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceBrowsePage {
    let safeStartIndex = max(startIndex, 0)
    let safeLimit = max(limit, 1)

    let userID = try await resolveUserID(config: config, secret: secret)
    let headers = await apiClient.authHeaders(secret: secret)
    let start = Date.now

    let rawItems: [EmbyItemDTO]
    let totalCount: Int?
    let hasMore: Bool
    if let parentID {
      let queryItems = Self.browseQueryItems(
        parentID: parentID,
        parentKind: parentKind,
        startIndex: safeStartIndex,
        limit: safeLimit,
        filter: filter
      )
      let page = try await apiClient.fetchItemsPage(
        baseURL: config.baseURL,
        userID: userID,
        secret: secret,
        queryItems: queryItems
      )
      rawItems = page.items
      totalCount = page.totalRecordCount
      let nextStartIndex = safeStartIndex + rawItems.count
      if rawItems.isEmpty {
        hasMore = false
      } else if let totalCount {
        hasMore = nextStartIndex < totalCount
      } else {
        hasMore = rawItems.count >= safeLimit
      }
    } else {
      guard safeStartIndex == 0 else {
        return SourceBrowsePage(items: [], startIndex: safeStartIndex, totalCount: nil, hasMore: false)
      }
      rawItems = try await apiClient.fetchUserViews(
        baseURL: config.baseURL,
        userID: userID,
        secret: secret
      )
      totalCount = rawItems.count
      hasMore = false
    }

    let latencyMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
    var results: [SourceBrowseItem] = []
    results.reserveCapacity(rawItems.count)
    for item in rawItems {
      let mapped = await mapToBrowseItem(
        item: item,
        isTopLevelView: parentID == nil,
        config: config,
        headers: headers,
        latencyMs: latencyMs
      )
      results.append(mapped)
    }
    return SourceBrowsePage(
      items: results,
      startIndex: safeStartIndex,
      totalCount: totalCount,
      hasMore: hasMore
    )
  }

  func fetchBrowseGenres(
    parentID: String?,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [String] {
    let userID = try await resolveUserID(config: config, secret: secret)
    let items = try await apiClient.fetchGenres(
      baseURL: config.baseURL,
      userID: userID,
      parentID: parentID,
      secret: secret
    )
    var seen = Set<String>()
    var names: [String] = []
    names.reserveCapacity(items.count)
    for item in items {
      let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
      names.append(trimmed)
    }
    return names
  }

  nonisolated static func browseQueryItems(
    parentID: String,
    parentKind: SourceBrowseItemKind?,
    startIndex: Int,
    limit: Int,
    filter: SourceBrowseFilter,
    referenceYear: Int = Calendar.current.component(.year, from: .now)
  ) -> [URLQueryItem] {
    let sortBy: String
    let sortOrder: String
    switch filter.sort {
    case .defaultOrder:
      sortBy = "IsFolder,SortName"
      sortOrder = "Ascending"
    case .recentlyAdded:
      sortBy = "DateCreated,SortName"
      sortOrder = "Descending"
    case .newest:
      sortBy = "ProductionYear,SortName"
      sortOrder = "Descending"
    case .topRated:
      sortBy = "CommunityRating,SortName"
      sortOrder = "Descending"
    case .name:
      sortBy = "SortName"
      sortOrder = "Ascending"
    }

    var queryItems = [
      URLQueryItem(name: "ParentId", value: parentID),
      URLQueryItem(name: "SortBy", value: sortBy),
      URLQueryItem(name: "SortOrder", value: sortOrder),
      URLQueryItem(name: "Fields", value: "MediaSources,ProviderIds,Overview,Path,ChildCount"),
      URLQueryItem(name: "StartIndex", value: String(startIndex)),
      URLQueryItem(name: "Limit", value: String(limit)),
    ]

    let isLibraryOrFolder = parentKind == nil || parentKind == .library || parentKind == .folder
    if isLibraryOrFolder && filter.requiresRecursive {
      queryItems.append(URLQueryItem(name: "Recursive", value: "true"))
      queryItems.append(URLQueryItem(name: "IncludeItemTypes", value: "Movie,Series,Video,MusicVideo"))
    }

    switch filter.watchState {
    case .all:
      break
    case .unwatched:
      queryItems.append(URLQueryItem(name: "Filters", value: "IsUnplayed"))
    case .watched:
      queryItems.append(URLQueryItem(name: "Filters", value: "IsPlayed"))
    case .favorite:
      queryItems.append(URLQueryItem(name: "Filters", value: "IsFavorite"))
    }

    if let genre = filter.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty {
      queryItems.append(URLQueryItem(name: "Genres", value: genre))
    }

    switch filter.era {
    case .all:
      break
    case .currentYear:
      queryItems.append(URLQueryItem(name: "Years", value: String(referenceYear)))
    case .lastYear:
      queryItems.append(URLQueryItem(name: "Years", value: String(referenceYear - 1)))
    case .decade2020s:
      queryItems.append(URLQueryItem(name: "Years", value: (2020...2029).map(String.init).joined(separator: ",")))
    case .decade2010s:
      queryItems.append(URLQueryItem(name: "Years", value: (2010...2019).map(String.init).joined(separator: ",")))
    case .decade2000s:
      queryItems.append(URLQueryItem(name: "Years", value: (2000...2009).map(String.init).joined(separator: ",")))
    case .decade1990s:
      queryItems.append(URLQueryItem(name: "Years", value: (1990...1999).map(String.init).joined(separator: ",")))
    case .classic:
      queryItems.append(URLQueryItem(name: "MaxPremiereDate", value: "1989-12-31"))
    }

    if let minRating = filter.rating.minRating {
      queryItems.append(URLQueryItem(name: "MinCommunityRating", value: String(minRating)))
    }

    return queryItems
  }

  func searchDirectItems(
    query: String,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceBrowseItem] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }

    let userID = try await resolveUserID(config: config, secret: secret)
    let headers = await apiClient.authHeaders(secret: secret)
    let start = Date.now

    let rawItems = try await fetchItemsRespectingLibraries(
      config: config,
      userID: userID,
      secret: secret,
      baseQueryItems: [
        URLQueryItem(name: "SearchTerm", value: trimmed),
        URLQueryItem(name: "IncludeItemTypes", value: "Movie,Series,Episode,Video,MusicVideo"),
        URLQueryItem(name: "Recursive", value: "true"),
        URLQueryItem(name: "Fields", value: "MediaSources,ProviderIds,Overview,Path"),
        URLQueryItem(name: "Limit", value: "60"),
      ]
    )

    let latencyMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
    var results: [SourceBrowseItem] = []
    results.reserveCapacity(rawItems.count)
    for item in rawItems {
      let mapped = await mapToBrowseItem(
        item: item,
        isTopLevelView: false,
        config: config,
        headers: headers,
        latencyMs: latencyMs
      )
      results.append(mapped)
    }
    return results
  }

  func fetchPlayableCanonicalKeys(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> Set<String> {
    let userID = try await resolveUserID(config: config, secret: secret)
    let parentScopes: [String?] = config.includedLibraryIDs.isEmpty
      ? [nil]
      : config.includedLibraryIDs.map { Optional($0) }

    let pageSize = 200
    let maxTotalItems = 20_000
    var scannedTotal = 0
    var canonicalKeys = Set<String>()

    for parentID in parentScopes {
      var startIndex = 0
      while scannedTotal < maxTotalItems {
        try Task.checkCancellation()
        var query = [
          URLQueryItem(name: "IncludeItemTypes", value: "Movie,Series"),
          URLQueryItem(name: "Recursive", value: "true"),
          URLQueryItem(name: "GroupItemsIntoCollections", value: "false"),
          URLQueryItem(name: "Fields", value: "ProviderIds"),
          URLQueryItem(name: "StartIndex", value: String(startIndex)),
          URLQueryItem(name: "Limit", value: String(pageSize)),
        ]
        if let parentID {
          query.append(URLQueryItem(name: "ParentId", value: parentID))
        }
        let page = try await apiClient.fetchItemsPage(
          baseURL: config.baseURL,
          userID: userID,
          secret: secret,
          queryItems: query
        )
        for item in page.items {
          if let canonicalID = Self.extractCanonicalID(from: item) {
            canonicalKeys.insert(canonicalID.storageKey)
          }
        }
        let fetched = page.items.count
        scannedTotal += fetched
        startIndex += fetched
        if fetched < pageSize {
          break
        }
        if let total = page.totalRecordCount, startIndex >= total {
          break
        }
      }
    }
    return canonicalKeys
  }

  // MARK: - Helpers

  /// 遵守 config.includedLibraryIDs 媒体库白名单：为空全局查询，非空按单 ParentId 并发查询并去重
  private func fetchItemsRespectingLibraries(
    config: MediaSourceConfig,
    userID: String,
    secret: MediaSourceSecret,
    baseQueryItems: [URLQueryItem]
  ) async throws -> [EmbyItemDTO] {
    let libraries = config.includedLibraryIDs
    if libraries.isEmpty {
      return try await apiClient.fetchItems(
        baseURL: config.baseURL,
        userID: userID,
        secret: secret,
        queryItems: baseQueryItems
      )
    }

    let client = self.apiClient
    let baseURL = config.baseURL
    let batches: [[EmbyItemDTO]] = try await withThrowingTaskGroup(of: [EmbyItemDTO].self) { group in
      for libraryID in libraries {
        group.addTask {
          var scopedQuery = baseQueryItems
          scopedQuery.append(URLQueryItem(name: "ParentId", value: libraryID))
          return try await client.fetchItems(
            baseURL: baseURL,
            userID: userID,
            secret: secret,
            queryItems: scopedQuery
          )
        }
      }
      var all: [[EmbyItemDTO]] = []
      for try await batch in group {
        all.append(batch)
      }
      return all
    }

    var seen = Set<String>()
    var deduplicated: [EmbyItemDTO] = []
    for batch in batches {
      for item in batch where seen.insert(item.id).inserted {
        deduplicated.append(item)
      }
    }
    return deduplicated
  }

  private func mapToBrowseItem(
    item: EmbyItemDTO,
    isTopLevelView: Bool,
    config: MediaSourceConfig,
    headers: [String: String],
    latencyMs: Int
  ) async -> SourceBrowseItem {
    let browseKind: SourceBrowseItemKind = {
      if isTopLevelView { return .library }
      switch item.type?.lowercased() {
      case "movie": return .movie
      case "series": return .series
      case "season": return .season
      case "episode": return .episode
      case "video", "musicvideo": return .video
      case "collectionfolder", "userview": return .library
      default:
        return (item.isFolder == true) ? .folder : .video
      }
    }()

    let canonicalID = Self.extractCanonicalID(from: item)
    let streams: [ResolvedStream] = browseKind == .movie || browseKind == .episode || browseKind == .video
      ? Self.mapToStreams(item: item, config: config, latencyMs: latencyMs)
      : []

    let imageURL: URL?
    if let primaryTag = item.imageTags?["Primary"] {
      imageURL = await apiClient.itemPrimaryImageURL(
        baseURL: config.baseURL,
        itemID: item.id,
        tag: primaryTag,
        maxWidth: 420
      )
    } else if !isTopLevelView, browseKind == .movie || browseKind == .series || browseKind == .episode {
      imageURL = await apiClient.itemPrimaryImageURL(
        baseURL: config.baseURL,
        itemID: item.id,
        tag: nil,
        maxWidth: 420
      )
    } else {
      imageURL = nil
    }

    let subtitle: String? = {
      if browseKind == .episode {
        let epPrefix: String
        if let s = item.parentIndexNumber, let e = item.indexNumber {
          epPrefix = "S\(s)·E\(e)"
        } else if let e = item.indexNumber {
          epPrefix = "E\(e)"
        } else {
          epPrefix = ""
        }
        let seriesPart = item.seriesName ?? ""
        let parts = [seriesPart, epPrefix].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
      }
      if isTopLevelView, let count = item.childCount, count > 0 {
        return "\(count)"
      }
      if let year = item.productionYear {
        return String(year)
      }
      return nil
    }()

    return SourceBrowseItem(
      id: "\(config.id.uuidString):\(item.id)",
      sourceID: config.id,
      sourceName: config.displayName,
      sourceKind: .emby,
      remoteItemID: item.id,
      kind: browseKind,
      title: item.name,
      subtitle: subtitle,
      overview: item.overview?.isEmpty == true ? nil : item.overview,
      year: item.productionYear,
      seasonNumber: item.parentIndexNumber,
      episodeNumber: item.indexNumber,
      canonicalID: canonicalID,
      imageURL: imageURL,
      imageHeaders: headers,
      streams: streams
    )
  }

  private static func extractCanonicalID(from item: EmbyItemDTO) -> CanonicalMediaID? {
    guard let raw = item.providerIds?["Tmdb"] ?? item.providerIds?["tmdb"],
          let tmdbID = Int(raw),
          tmdbID > 0
    else { return nil }
    switch item.type?.lowercased() {
    case "movie":
      return CanonicalMediaID(kind: .movie, tmdbID: tmdbID)
    case "series":
      return CanonicalMediaID(kind: .tv, tmdbID: tmdbID)
    default:
      return nil
    }
  }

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
    var ids = ["Tmdb.\(context.canonicalID.tmdbID)"]
    if let imdbID = context.imdbID, !imdbID.isEmpty {
      ids.append("Imdb.\(imdbID)")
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

  /// 将 Emby / FFmpeg 返回的容器名规范化为标准文件扩展名（如 "matroska,webm" → "mkv"）
  nonisolated static func normalizedContainerExtension(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let tokens = Set(
      raw
        .lowercased()
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    )
    if tokens.contains("mkv") || tokens.contains("matroska") { return "mkv" }
    if tokens.contains("mp4") { return "mp4" }
    if tokens.contains("webm") { return "webm" }
    if tokens.contains("ts") || tokens.contains("mpegts") { return "ts" }
    if tokens.contains("m2ts") || tokens.contains("mts") { return "m2ts" }
    if tokens.contains("flv") { return "flv" }
    if tokens.contains("m4v") { return "m4v" }
    if tokens.contains("mov") { return "mov" }
    if tokens.contains("avi") { return "avi" }
    if tokens.contains("wmv") || tokens.contains("asf") { return "wmv" }
    if tokens.contains("mpg") || tokens.contains("mpeg") { return "mpg" }
    return nil
  }

  /// 解析 Emby 返回的 DirectStreamUrl，保留反代子路径（如 /emby）并在同源缺少 api_key 时补齐
  nonisolated static func resolveDirectStreamURL(
    _ direct: String,
    baseURL: URL,
    token: String
  ) -> URL? {
    let trimmed = direct.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    let resolved: URL
    if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
      guard let abs = URL(string: trimmed) else { return nil }
      resolved = abs
    } else {
      guard var baseComp = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
            let relComp = URLComponents(string: trimmed)
      else {
        return URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
      }
      let basePath = baseComp.path.hasSuffix("/") ? String(baseComp.path.dropLast()) : baseComp.path
      let relPath = relComp.path.hasPrefix("/") ? relComp.path : "/\(relComp.path)"
      if !basePath.isEmpty, !relPath.lowercased().hasPrefix(basePath.lowercased() + "/") {
        baseComp.path = basePath + relPath
      } else {
        baseComp.path = relPath
      }
      baseComp.percentEncodedQuery = relComp.percentEncodedQuery
      guard let combined = baseComp.url else { return nil }
      resolved = combined
    }

    if resolved.host?.caseInsensitiveCompare(baseURL.host ?? "") == .orderedSame,
       var comp = URLComponents(url: resolved, resolvingAgainstBaseURL: false)
    {
      var items = comp.queryItems ?? []
      let hasKey = items.contains {
        $0.name.caseInsensitiveCompare("api_key") == .orderedSame
          || $0.name.caseInsensitiveCompare("X-Emby-Token") == .orderedSame
      }
      if !hasKey {
        items.append(URLQueryItem(name: "api_key", value: token))
        comp.queryItems = items
        if let updated = comp.url {
          return updated
        }
      }
    }
    return resolved
  }

  /// 从 Emby Chapters / MarkerType 中提取片头区间与片尾起点
  nonisolated static func extractIntroAndCredits(
    from chapters: [EmbyChapterDTO],
    totalDurationTicks: Int64?
  ) -> (introRange: ClosedRange<TimeInterval>?, creditsStart: TimeInterval?) {
    guard !chapters.isEmpty else { return (nil, nil) }

    var introStart: TimeInterval?
    var introEnd: TimeInterval?
    var creditsStart: TimeInterval?

    let sorted = chapters
      .compactMap { ch -> (start: TimeInterval, name: String, marker: String)? in
        guard let ticks = ch.startPositionTicks else { return nil }
        return (
          start: Double(ticks) / 10_000_000.0,
          name: (ch.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
          marker: (ch.markerType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        )
      }
      .sorted { $0.start < $1.start }

    for (idx, chapter) in sorted.enumerated() {
      if chapter.marker == "introstart" {
        introStart = chapter.start
      } else if chapter.marker == "introend" {
        introEnd = chapter.start
      } else if chapter.marker == "creditsstart" {
        creditsStart = chapter.start
      } else if introStart == nil,
                (chapter.name == "intro" || chapter.name == "opening" || chapter.name == "op" || chapter.name.contains("opening credits") || chapter.name.contains("片头"))
      {
        introStart = chapter.start
        if idx + 1 < sorted.count {
          let nextStart = sorted[idx + 1].start
          if nextStart > chapter.start && (nextStart - chapter.start) <= 210 {
            introEnd = nextStart
          }
        }
      } else if creditsStart == nil,
                (chapter.name == "credits" || chapter.name == "outro" || chapter.name == "ed" || chapter.name.contains("end credits") || chapter.name.contains("片尾"))
      {
        creditsStart = chapter.start
      }
    }

    var resolvedIntro: ClosedRange<TimeInterval>?
    if let start = introStart, let end = introEnd, end > start + 5 {
      resolvedIntro = start...end
    } else if let start = introStart, let total = totalDurationTicks {
      let dur = Double(total) / 10_000_000.0
      let fallbackEnd = min(start + 90, dur)
      if fallbackEnd > start + 5 {
        resolvedIntro = start...fallbackEnd
      }
    }
    return (resolvedIntro, creditsStart)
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
      let trimmedDrive = ms.origin?.drive?.trimmingCharacters(in: .whitespacesAndNewlines)
      let originLabel = (trimmedDrive?.isEmpty == false) ? trimmedDrive : nil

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
        latencyMs: latencyMs,
        fileName: Self.extractFileName(from: ms.path) ?? ms.origin?.fileName ?? ms.name,
        originLabel: originLabel
      )
    }
  }

  private nonisolated static func extractFileName(from path: String?) -> String? {
    guard let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    let lower = raw.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("rtsp://") {
      return nil
    }
    let normalized = raw.replacingOccurrences(of: "\\", with: "/")
    let last = normalized.split(separator: "/").last.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let last, !last.isEmpty else { return nil }
    return last
  }
}
