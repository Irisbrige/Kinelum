import Foundation
import KineModel

/// Drivemby 播放源协议实现（与 Emby 同级，严格只读：零进度上报、零远端继续观看拉取、零目录上传）
nonisolated final class DrivembySourceProvider: MediaSourceProvider {
  static let playbackUserAgent = "Kinelum/1.0"
  private static let maxPageSize = 200
  private static let maxEpisodesPerSeason = 2_000

  let kind: MediaSourceKind = .drivemby
  let apiClient: EmbyAPIClient

  init(apiClient: EmbyAPIClient = EmbyAPIClient()) {
    self.apiClient = apiClient
  }

  /// 使用邮箱与控制台「播放器连接」密码登录，仅保存 AccessToken / UserId / Email（不落盘明文密码）。
  func authenticate(
    baseURL: URL,
    email: String,
    connectionPassword: String
  ) async throws -> MediaSourceSecret {
    do {
      let auth = try await apiClient.authenticateByName(
        baseURL: baseURL,
        username: email.trimmingCharacters(in: .whitespacesAndNewlines),
        password: connectionPassword
      )
      return MediaSourceSecret(
        accessToken: auth.accessToken,
        userID: auth.user.id,
        username: auth.user.name
      )
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func fetchServerDomains(
    baseURL: URL,
    secret: MediaSourceSecret
  ) async throws -> [EmbyServerDomainDTO] {
    do {
      return try await apiClient.fetchServerDomains(baseURL: baseURL, secret: secret)
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func testConnection(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceConnectionInfo {
    let start = Date.now
    do {
      let info = try await apiClient.fetchSystemInfo(baseURL: config.baseURL, secret: secret)
      var userDisplayName = secret.username
      if let userID = secret.userID, !userID.isEmpty,
         let user = try? await apiClient.fetchUser(baseURL: config.baseURL, userID: userID, secret: secret)
      {
        userDisplayName = user.name
      }
      let elapsedMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
      return SourceConnectionInfo(
        serverName: info.serverName ?? info.productName ?? config.displayName,
        serverVersion: info.version,
        userDisplayName: userDisplayName,
        latencyMs: elapsedMs
      )
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func fetchLibraries(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceLibrary] {
    do {
      let userID = try requireUserID(from: secret)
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
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func resolveMovieStreams(
    context: MediaLookupContext,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream] {
    do {
      let userID = try requireUserID(from: secret)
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
          URLQueryItem(name: "GroupItemsIntoCollections", value: "false"),
          URLQueryItem(name: "Limit", value: String(Self.maxPageSize)),
        ]
      )

      // Drivemby 不支持 Years 参数，未命中时仅按片名检索并在本地校验年份 ±1
      if items.isEmpty {
        let candidates = try await fetchItemsRespectingLibraries(
          config: config,
          userID: userID,
          secret: secret,
          baseQueryItems: [
            URLQueryItem(name: "SearchTerm", value: context.title),
            URLQueryItem(name: "IncludeItemTypes", value: "Movie"),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "GroupItemsIntoCollections", value: "false"),
            URLQueryItem(name: "Limit", value: "50"),
          ]
        )
        items = candidates.filter { Self.matchesFallbackTitle($0, context: context) }
      }

      let hydratedItems = await hydrateMissingMediaSources(
        items: items,
        config: config,
        userID: userID,
        secret: secret
      )
      let latencyMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
      return hydratedItems.flatMap { Self.mapToStreams(item: $0, config: config, latencyMs: latencyMs) }
    } catch {
      throw DrivembyError.map(error)
    }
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

  /// 整季分页批量拉取（Drivemby 默认单页 50、上限 200，必须显式分页避免长剧/长番截断）
  func resolveSeasonEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [Int: [ResolvedStream]]? {
    do {
      let userID = try requireUserID(from: secret)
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
          URLQueryItem(name: "Limit", value: String(Self.maxPageSize)),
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
            URLQueryItem(name: "Limit", value: "50"),
          ]
        )
        seriesItems = candidates.filter { Self.matchesFallbackTitle($0, context: context) }
      }

      guard let series = seriesItems.first else { return [:] }

      var allEpisodes: [EmbyItemDTO] = []
      var startIndex = 0
      while allEpisodes.count < Self.maxEpisodesPerSeason {
        try Task.checkCancellation()
        let page = try await apiClient.fetchEpisodesPage(
          baseURL: config.baseURL,
          seriesID: series.id,
          season: season,
          userID: userID,
          secret: secret,
          startIndex: startIndex,
          limit: Self.maxPageSize
        )
        allEpisodes.append(contentsOf: page.items)
        let fetched = page.items.count
        startIndex += fetched
        if fetched == 0 || fetched < Self.maxPageSize {
          break
        }
        if let total = page.totalRecordCount, startIndex >= total {
          break
        }
      }

      let latencyMs = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
      var grouped: [Int: [ResolvedStream]] = [:]
      for ep in allEpisodes {
        guard let epNum = ep.indexNumber else { continue }
        let streams = Self.mapToStreams(item: ep, config: config, latencyMs: latencyMs)
        grouped[epNum, default: []].append(contentsOf: streams)
      }
      return grouped
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func buildPlaybackTicket(
    for stream: ResolvedStream,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> PlaybackTicket {
    do {
      let userID = try requireUserID(from: secret)
      let trimmedSourceID = stream.mediaSourceID.trimmingCharacters(in: .whitespacesAndNewlines)
      // 严禁把 item.id 当作 MediaSourceId 发送（Drivemby 使用独立的 32 位 hex ID，误传会导致 404）
      let requestedMediaSourceID: String? = (!trimmedSourceID.isEmpty && trimmedSourceID != stream.remoteItemID)
        ? trimmedSourceID
        : nil

      let info: EmbyPlaybackInfoResponseDTO
      let effectiveMediaSourceID: String?
      do {
        info = try await apiClient.fetchPlaybackInfo(
          baseURL: config.baseURL,
          itemID: stream.remoteItemID,
          userID: userID,
          mediaSourceID: requestedMediaSourceID,
          secret: secret,
          playbackUserAgent: Self.playbackUserAgent,
          useMinimalBody: true
        )
        effectiveMediaSourceID = requestedMediaSourceID
      } catch let apiError as EmbyAPIError where requestedMediaSourceID != nil && Self.isNotFoundError(apiError) {
        // 若缓存/历史中的 MediaSourceId 已失效，回退为不指定 MediaSourceId 重试一次
        info = try await apiClient.fetchPlaybackInfo(
          baseURL: config.baseURL,
          itemID: stream.remoteItemID,
          userID: userID,
          mediaSourceID: nil,
          secret: secret,
          playbackUserAgent: Self.playbackUserAgent,
          useMinimalBody: true
        )
        effectiveMediaSourceID = nil
      }

      guard let mediaSource = effectiveMediaSourceID.flatMap({ id in
        info.mediaSources?.first(where: { $0.id == id })
      }) ?? info.mediaSources?.first else {
        throw DrivembyError.upstreamDriveFailure("")
      }

      if mediaSource.sourceProtocol?.caseInsensitiveCompare("File") == .orderedSame
        || mediaSource.path?.lowercased().hasPrefix("smb://") == true
      {
        throw DrivembyError.unsupportedSMBSource
      }

      let playURL: URL
      if let direct = mediaSource.directStreamUrl, !direct.isEmpty,
         let resolved = Self.resolvePlayURL(direct, baseURL: config.baseURL, token: secret.accessToken)
      {
        playURL = resolved
      } else if let path = mediaSource.path,
                (path.lowercased().hasPrefix("http://") || path.lowercased().hasPrefix("https://")),
                let directHTTP = Self.parseHTTPURL(path)
      {
        playURL = directHTTP
      } else {
        let containerExt = EmbySourceProvider.normalizedContainerExtension(mediaSource.container ?? stream.container)
        playURL = try await apiClient.directPlayURL(
          baseURL: config.baseURL,
          itemID: stream.remoteItemID,
          mediaSourceID: mediaSource.id.isEmpty ? effectiveMediaSourceID : mediaSource.id,
          token: secret.accessToken,
          containerExtension: containerExt
        )
      }

      let authHeaders = await apiClient.authHeaders(secret: secret)
      let playbackHeaders = EmbyAPIClient.mergedPlaybackHeaders(
        targetURL: playURL,
        baseURL: config.baseURL,
        requiredHeaders: mediaSource.requiredHttpHeaders,
        authHeaders: authHeaders,
        defaultUserAgent: Self.playbackUserAgent
      )

      var externalSubtitles: [ExternalSubtitleOption] = []
      for sub in (mediaSource.mediaStreams ?? []) where sub.type == "Subtitle" && sub.isExternal == true {
        guard let delivery = sub.deliveryUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !delivery.isEmpty,
              !delivery.lowercased().hasPrefix("smb://")
        else { continue }

        let format = (sub.codec ?? "srt").lowercased()
        if let subURL = await apiClient.externalSubtitleURL(
          baseURL: config.baseURL,
          itemID: stream.remoteItemID,
          mediaSourceID: mediaSource.id,
          streamIndex: sub.index,
          codec: format,
          deliveryPath: delivery
        ) {
          let subHeaders = EmbyAPIClient.mergedPlaybackHeaders(
            targetURL: subURL,
            baseURL: config.baseURL,
            requiredHeaders: nil,
            authHeaders: authHeaders,
            defaultUserAgent: Self.playbackUserAgent
          )
          externalSubtitles.append(
            ExternalSubtitleOption(
              id: "\(mediaSource.id)-sub-\(sub.index)",
              title: sub.displayTitle ?? sub.language?.uppercased() ?? "Subtitle \(sub.index)",
              languageCode: sub.language,
              url: subURL,
              httpHeaders: subHeaders,
              format: format
            )
          )
        }
      }

      // Drivemby 仅作只读影视库：不额外拉取 Chapters，且 PlaySessionID 仅保留元数据不作任何上报
      return PlaybackTicket(
        stream: stream,
        playbackSource: PlaybackSource(url: playURL, httpHeaders: playbackHeaders),
        externalSubtitles: externalSubtitles,
        introRange: nil,
        creditsStart: nil,
        playSessionID: info.playSessionId
      )
    } catch {
      throw DrivembyError.map(error)
    }
  }

  /// 严格只读：绝不向 Drivemby 上报任何播放状态、进度或已看标记。
  func reportPlaybackProgress(
    _ report: PlaybackProgressReport,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async {}

  /// 严格只读：绝不从 Drivemby 读取继续观看记录。
  func fetchContinueWatching(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [RemoteProgressItem] {
    []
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
      limit: Self.maxPageSize,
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
    do {
      let safeStartIndex = max(startIndex, 0)
      let safeLimit = min(max(limit, 1), Self.maxPageSize)
      let userID = try requireUserID(from: secret)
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
        if page.items.isEmpty,
           safeStartIndex == 0,
           parentKind == .series,
           let seasons = try? await apiClient.fetchSeasons(
             baseURL: config.baseURL,
             seriesID: parentID,
             secret: secret
           ),
           !seasons.isEmpty
        {
          rawItems = seasons
          totalCount = seasons.count
          hasMore = false
        } else {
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
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func fetchBrowseGenres(
    parentID: String?,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [String] {
    do {
      let page = try await apiClient.fetchGenresPage(
        baseURL: config.baseURL,
        secret: secret,
        startIndex: 0,
        limit: Self.maxPageSize
      )
      var seen = Set<String>()
      var names: [String] = []
      names.reserveCapacity(page.items.count)
      for item in page.items {
        let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
        names.append(trimmed)
      }
      return names
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func searchDirectItems(
    query: String,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [SourceBrowseItem] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }

    do {
      let userID = try requireUserID(from: secret)
      let headers = await apiClient.authHeaders(secret: secret)
      let start = Date.now

      let rawItems = try await fetchItemsRespectingLibraries(
        config: config,
        userID: userID,
        secret: secret,
        baseQueryItems: [
          URLQueryItem(name: "SearchTerm", value: trimmed),
          URLQueryItem(name: "IncludeItemTypes", value: "Movie,Series,Episode,Video"),
          URLQueryItem(name: "Recursive", value: "true"),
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
    } catch {
      throw DrivembyError.map(error)
    }
  }

  func fetchPlayableCanonicalKeys(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> Set<String> {
    do {
      let userID = try requireUserID(from: secret)
      let parentScopes: [String?] = config.includedLibraryIDs.isEmpty
        ? [nil]
        : config.includedLibraryIDs.map { Optional($0) }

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
            URLQueryItem(name: "StartIndex", value: String(startIndex)),
            URLQueryItem(name: "Limit", value: String(Self.maxPageSize)),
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
          if fetched == 0 || fetched < Self.maxPageSize {
            break
          }
          if let total = page.totalRecordCount, startIndex >= total {
            break
          }
        }
      }
      return canonicalKeys
    } catch {
      throw DrivembyError.map(error)
    }
  }

  /// 仅生成 Drivemby OpenAPI 明确支持的查询参数（剔除 IsFolder / CommunityRating / Years / MaxPremiereDate / MinCommunityRating）
  nonisolated static func browseQueryItems(
    parentID: String,
    parentKind: SourceBrowseItemKind?,
    startIndex: Int,
    limit: Int,
    filter: SourceBrowseFilter
  ) -> [URLQueryItem] {
    let sortBy: String
    let sortOrder: String
    switch filter.sort {
    case .defaultOrder, .topRated:
      sortBy = "SortName"
      sortOrder = "Ascending"
    case .recentlyAdded:
      sortBy = "DateCreated,SortName"
      sortOrder = "Descending"
    case .newest:
      sortBy = "ProductionYear,SortName"
      sortOrder = "Descending"
    case .name:
      sortBy = "SortName"
      sortOrder = "Ascending"
    }

    var queryItems = [
      URLQueryItem(name: "ParentId", value: parentID),
      URLQueryItem(name: "SortBy", value: sortBy),
      URLQueryItem(name: "SortOrder", value: sortOrder),
      URLQueryItem(name: "StartIndex", value: String(max(startIndex, 0))),
      URLQueryItem(name: "Limit", value: String(min(max(limit, 1), maxPageSize))),
    ]

    let isLibraryOrFolder = parentKind == nil || parentKind == .library || parentKind == .folder
    if isLibraryOrFolder && (filter.sort != .defaultOrder || filter.watchState != .all || (filter.genre?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)) {
      queryItems.append(URLQueryItem(name: "Recursive", value: "true"))
      queryItems.append(URLQueryItem(name: "IncludeItemTypes", value: "Movie,Series,Video"))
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

    return queryItems
  }

  // MARK: - Helpers

  private func requireUserID(from secret: MediaSourceSecret) throws -> String {
    guard let userID = secret.userID?.trimmingCharacters(in: .whitespacesAndNewlines), !userID.isEmpty else {
      throw DrivembyError.missingUserID
    }
    return userID
  }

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
      case "boxset", "folder": return .folder
      default:
        return (item.isFolder == true) ? .folder : .video
      }
    }()

    let canonicalID = Self.extractCanonicalID(from: item)
    let streams: [ResolvedStream] = (browseKind == .movie || browseKind == .episode || browseKind == .video)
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
      sourceKind: .drivemby,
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

  private func hydrateMissingMediaSources(
    items: [EmbyItemDTO],
    config: MediaSourceConfig,
    userID: String,
    secret: MediaSourceSecret
  ) async -> [EmbyItemDTO] {
    guard items.contains(where: { $0.mediaSources?.isEmpty != false }) else {
      return items
    }
    let client = self.apiClient
    let baseURL = config.baseURL
    return await withTaskGroup(of: (Int, EmbyItemDTO).self) { group in
      for (index, item) in items.enumerated() {
        if item.mediaSources?.isEmpty != false {
          group.addTask {
            let detail = try? await client.fetchItemDetail(
              baseURL: baseURL,
              userID: userID,
              itemID: item.id,
              secret: secret,
              includeChaptersField: false
            )
            return (index, detail ?? item)
          }
        } else {
          group.addTask { (index, item) }
        }
      }
      var result = items
      for await (index, hydrated) in group {
        result[index] = hydrated
      }
      return result
    }
  }

  private static func isNotFoundError(_ error: EmbyAPIError) -> Bool {
    switch error {
    case let .structuredFailure(statusCode, _, _, _):
      statusCode == 404
    case let .httpFailure(statusCode, _):
      statusCode == 404
    default:
      false
    }
  }

  private static func parseHTTPURL(_ raw: String) -> URL? {
    if let parsed = URL(string: raw) {
      return parsed
    }
    return URL(string: raw, encodingInvalidCharacters: true)
  }

  private static func resolvePlayURL(_ raw: String, baseURL: URL, token: String) -> URL? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
      return parseHTTPURL(trimmed)
    }
    return EmbySourceProvider.resolveDirectStreamURL(trimmed, baseURL: baseURL, token: token)
  }

  private static func mapToStreams(
    item: EmbyItemDTO,
    config: MediaSourceConfig,
    latencyMs: Int
  ) -> [ResolvedStream] {
    let sources = item.mediaSources ?? []
    if sources.isEmpty {
      // 严禁将 item.id 伪造为 mediaSourceID，否则调用 PlaybackInfo 会触发 404
      return [
        ResolvedStream(
          id: "\(config.id.uuidString):\(item.id):default",
          sourceID: config.id,
          sourceName: config.displayName,
          sourceKind: .drivemby,
          remoteItemID: item.id,
          mediaSourceID: "",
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

      let rawOriginFileName = ms.origin?.fileName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let rawName = ms.name?.trimmingCharacters(in: .whitespacesAndNewlines)
      let fileName = (rawOriginFileName?.isEmpty == false ? rawOriginFileName : nil)
        ?? (rawName?.isEmpty == false ? rawName : nil)
        ?? extractFileName(from: ms.path)

      let originDrive = ms.origin?.drive?.trimmingCharacters(in: .whitespacesAndNewlines)
      let originLabel = (originDrive?.isEmpty == false) ? originDrive : nil

      let parsed = MediaFilenameSpecParser.parse(fileName)

      let streamHDR: String? = {
        let rangeType = (videoStream?.videoRangeType ?? videoStream?.videoRange ?? "").uppercased()
        if rangeType.contains("DOVI") || rangeType.contains("DOLBY") { return "Dolby Vision" }
        if rangeType.contains("HDR10PLUS") { return "HDR10+" }
        if rangeType.contains("HDR") || rangeType.contains("HLG") { return "HDR" }
        return nil
      }()

      let streamAudio: String? = {
        guard let audioStream else { return nil }
        if let title = audioStream.displayTitle, !title.isEmpty { return title }
        let codec = audioStream.codec?.uppercased() ?? "Audio"
        if let layout = audioStream.channelLayout { return "\(codec) \(layout)" }
        if let ch = audioStream.channels { return "\(codec) \(ch)ch" }
        return codec
      }()

      let width = videoStream?.width ?? parsed.width
      let height = videoStream?.height ?? parsed.height
      let videoCodec = videoStream?.codec?.uppercased() ?? parsed.videoCodec
      let hdrFormat = streamHDR ?? parsed.hdrFormat
      let audioSummary = streamAudio ?? parsed.audioSummary

      let label = fileName ?? item.name
      let container = ms.container?.uppercased()
        ?? fileName.flatMap { name -> String? in
          let ext = (name as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
          return ext.isEmpty ? nil : ext.uppercased()
        }

      return ResolvedStream(
        id: "\(config.id.uuidString):\(item.id):\(ms.id)",
        sourceID: config.id,
        sourceName: config.displayName,
        sourceKind: .drivemby,
        remoteItemID: item.id,
        mediaSourceID: ms.id,
        displayLabel: label,
        container: container,
        width: width,
        height: height,
        videoCodec: videoCodec,
        hdrFormat: hdrFormat,
        audioSummary: audioSummary,
        bitRate: ms.bitrate,
        fileSizeBytes: ms.size,
        latencyMs: latencyMs,
        fileName: fileName,
        originLabel: originLabel
      )
    }
  }

  private static func extractFileName(from path: String?) -> String? {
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
