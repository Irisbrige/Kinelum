import Foundation

/// 通过 KinelumRelay 转发的在线 danmu_api 提供者
actor RelayDanmakuProvider: DanmakuProvider {
  static let searchCacheTTL: TimeInterval = 15 * 60
  static let seriesCacheTTL: TimeInterval = 12 * 3600
  static let commentsCacheTTL: TimeInterval = 6 * 3600

  private struct SearchCacheEntry {
    let items: [DanmakuSeries]
    let expiresAt: Date
  }

  private struct SeriesCacheEntry {
    let detail: DanmakuSeriesDetail
    let expiresAt: Date
  }

  private let client: RelayCatalogClient
  private let diskCache: DanmakuDiskCache
  private var searchMemoryCache: [String: SearchCacheEntry] = [:]
  private var seriesMemoryCache: [Int: SeriesCacheEntry] = [:]

  init(client: RelayCatalogClient, diskCache: DanmakuDiskCache) {
    self.client = client
    self.diskCache = diskCache
  }

  func match(
    fileName: String,
    fileSizeBytes: Int64?,
    durationSeconds: TimeInterval?
  ) async throws -> [DanmakuMatchCandidate] {
    let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }

    let requestBody = DanmuMatchRequestDTO(
      fileName: trimmed,
      fileHash: "",
      fileSize: max(fileSizeBytes ?? 0, 0),
      videoDuration: max(Int((durationSeconds ?? 0).rounded()), 0),
      matchMode: "fileNameOnly"
    )
    let data = try await client.postDanmuJSON(
      path: "/v1/danmu/api/v2/match",
      body: requestBody
    )
    return try await Task.detached(priority: .userInitiated) {
      try DanmakuParser.parseMatchCandidates(data)
    }.value
  }

  func searchSeries(keyword: String) async throws -> [DanmakuSeries] {
    let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }

    let cacheKey = trimmed.lowercased()
    if let cached = searchMemoryCache[cacheKey], cached.expiresAt > .now {
      return cached.items
    }

    let data = try await client.getDanmuData(
      path: "/v1/danmu/api/v2/search/anime",
      queryItems: [URLQueryItem(name: "keyword", value: trimmed)]
    )
    let items = try await Task.detached(priority: .userInitiated) {
      try DanmakuParser.parseSearchAnimes(data)
    }.value

    searchMemoryCache[cacheKey] = SearchCacheEntry(
      items: items,
      expiresAt: .now.addingTimeInterval(Self.searchCacheTTL)
    )
    if searchMemoryCache.count > 100 {
      let now = Date.now
      searchMemoryCache = searchMemoryCache.filter { $0.value.expiresAt > now }
    }
    return items
  }

  func fetchSeriesDetail(animeID: Int) async throws -> DanmakuSeriesDetail {
    if let cached = seriesMemoryCache[animeID], cached.expiresAt > .now {
      return cached.detail
    }

    let diskKey = "bangumi:\(animeID)"
    let diskEntry = await diskCache.read(key: diskKey)
    if let diskEntry, diskEntry.isFresh,
       let decoded = try? await Task.detached(priority: .userInitiated, operation: {
         try DanmakuParser.parseSeriesDetail(diskEntry.data)
       }).value
    {
      seriesMemoryCache[animeID] = SeriesCacheEntry(
        detail: decoded,
        expiresAt: .now.addingTimeInterval(Self.seriesCacheTTL)
      )
      return decoded
    }

    do {
      let data = try await client.getDanmuData(path: "/v1/danmu/api/v2/bangumi/\(animeID)")
      let detail = try await Task.detached(priority: .userInitiated) {
        try DanmakuParser.parseSeriesDetail(data)
      }.value
      await diskCache.write(key: diskKey, data: data, ttlSeconds: Self.seriesCacheTTL)
      seriesMemoryCache[animeID] = SeriesCacheEntry(
        detail: detail,
        expiresAt: .now.addingTimeInterval(Self.seriesCacheTTL)
      )
      if seriesMemoryCache.count > 80 {
        let now = Date.now
        seriesMemoryCache = seriesMemoryCache.filter { $0.value.expiresAt > now }
      }
      return detail
    } catch {
      if let diskEntry, diskEntry.isUsableStale,
         let fallback = try? await Task.detached(priority: .userInitiated, operation: {
           try DanmakuParser.parseSeriesDetail(diskEntry.data)
         }).value
      {
        return fallback
      }
      throw error
    }
  }

  func fetchComments(
    commentID: Int,
    animeID: Int?,
    animeTitle: String?,
    episodeTitle: String?,
    sourceTag: String?
  ) async throws -> DanmakuCommentPackage {
    let diskKey = "comment:\(commentID)"
    let diskEntry = await diskCache.read(key: diskKey)
    if let diskEntry, diskEntry.isFresh,
       let decoded = try? await Task.detached(priority: .userInitiated, operation: {
         try DanmakuParser.parseCommentsJSON(
           diskEntry.data,
           commentID: commentID,
           animeID: animeID,
           animeTitle: animeTitle,
           episodeTitle: episodeTitle,
           sourceTag: sourceTag
         )
       }).value
    {
      return decoded
    }

    do {
      let data = try await client.getDanmuData(
        path: "/v1/danmu/api/v2/comment/\(commentID)",
        queryItems: [
          URLQueryItem(name: "duration", value: "true"),
          URLQueryItem(name: "format", value: "json"),
        ]
      )
      let package = try await Task.detached(priority: .userInitiated) {
        try DanmakuParser.parseCommentsJSON(
          data,
          commentID: commentID,
          animeID: animeID,
          animeTitle: animeTitle,
          episodeTitle: episodeTitle,
          sourceTag: sourceTag
        )
      }.value
      await diskCache.write(key: diskKey, data: data, ttlSeconds: Self.commentsCacheTTL)
      return package
    } catch {
      if let diskEntry, diskEntry.isUsableStale,
         let fallback = try? await Task.detached(priority: .userInitiated, operation: {
           try DanmakuParser.parseCommentsJSON(
             diskEntry.data,
             commentID: commentID,
             animeID: animeID,
             animeTitle: animeTitle,
             episodeTitle: episodeTitle,
             sourceTag: sourceTag
           )
         }).value
      {
        return fallback
      }
      throw error
    }
  }
}
