import CryptoKit
import Foundation
@testable import Kinelum
import Testing

private final class RelayMockURLProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let handler = Self.handler else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
      return
    }
    do {
      let (response, data) = try handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

private final class LockedValue<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var storage: Value

  init(_ initial: Value) {
    self.storage = initial
  }

  var value: Value {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }

  func withLock<R>(_ body: (inout Value) -> R) -> R {
    lock.lock()
    defer { lock.unlock() }
    return body(&storage)
  }
}

@Suite(.serialized)
struct RelayCatalogTests {
  private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [RelayMockURLProtocol.self]
    return URLSession(configuration: config)
  }

  @Test func signerMatchesCanonicalHMACSpecAndNormalizesLanguages() throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "test-relay-secret-key"
    )
    var request = URLRequest(url: try #require(URL(string: "https://tmdb.pureding.org/v1/tmdb/discover/movie?page=2&language=zh-CN&with_genres=28,878")))
    request.httpMethod = "GET"

    let fixedDate = Date(timeIntervalSince1970: 1_798_115_000)
    RelayRequestSigner.sign(
      request: &request,
      configuration: config,
      clientID: "client-uuid-1",
      clockOffsetSeconds: 0,
      now: fixedDate,
      nonce: "nonce-fixed-001"
    )

    #expect(request.value(forHTTPHeaderField: "X-Kinelum-Key-Id") == "v1")
    #expect(request.value(forHTTPHeaderField: "X-Kinelum-Timestamp") == "1798115000")
    #expect(request.value(forHTTPHeaderField: "X-Kinelum-Nonce") == "nonce-fixed-001")
    #expect(request.value(forHTTPHeaderField: "X-Kinelum-Client-Id") == "client-uuid-1")

    // 手工独立复算规范串，确保协议 100% 一致
    let expectedCanonical = [
      "GET",
      "/v1/tmdb/discover/movie",
      "language=zh-CN&page=2&with_genres=28%2C878",
      "1798115000",
      "nonce-fixed-001",
      "client-uuid-1",
    ].joined(separator: "\n")
    let expectedMAC = HMAC<SHA256>.authenticationCode(
      for: Data(expectedCanonical.utf8),
      using: SymmetricKey(data: Data("test-relay-secret-key".utf8))
    )
    let expectedSig = Data(expectedMAC)
      .base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    #expect(request.value(forHTTPHeaderField: "X-Kinelum-Signature") == expectedSig)

    // 语言归一化验证
    #expect(RelayRequestSigner.normalizedLanguageCode("zh-Hans-CN") == "zh-CN")
    #expect(RelayRequestSigner.normalizedLanguageCode("zh-Hant-HK") == "zh-TW")
    #expect(RelayRequestSigner.normalizedLanguageCode("en-GB") == "en-US")
    #expect(RelayRequestSigner.normalizedLanguageCode("ja") == "ja-JP")
  }

  @Test func clientAutoCalibratesClockOnTimestampExpiredAndUsesFreshNonce() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-abc"
    )
    let session = makeMockSession()
    let client = RelayCatalogClient(
      configuration: config,
      session: session,
      clientIDProvider: StaticClientIDProvider(id: "test-client")
    )

    nonisolated(unsafe) var capturedNonces: [String] = []
    nonisolated(unsafe) var capturedTimestamps: [Int] = []
    let shiftedServerTime = Date.now.timeIntervalSince1970 + 600

    RelayMockURLProtocol.handler = { request in
      capturedNonces.append(request.value(forHTTPHeaderField: "X-Kinelum-Nonce") ?? "")
      capturedTimestamps.append(Int(request.value(forHTTPHeaderField: "X-Kinelum-Timestamp") ?? "0") ?? 0)

      if capturedNonces.count == 1 {
        let resp = HTTPURLResponse(
          url: request.url!,
          statusCode: 401,
          httpVersion: nil,
          headerFields: ["X-Kinelum-Server-Time": String(Int(shiftedServerTime))]
        )!
        let body = """
        {"error":{"code":"ERR_TIMESTAMP_EXPIRED","message":"Clock skew","serverTime":\(Int(shiftedServerTime))}}
        """
        return (resp, Data(body.utf8))
      }

      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      let body = """
      {"page":1,"total_pages":1,"total_results":1,"results":[{"id":693134,"media_type":"movie","title":"Dune: Part Two","release_date":"2024-02-27","vote_average":8.3,"poster_path":"/poster.jpg","genre_ids":[878,12]}]}
      """
      return (resp, Data(body.utf8))
    }
    defer { RelayMockURLProtocol.handler = nil }

    let provider = RelayCatalogProvider(client: client, languageCode: "zh-CN")
    let result = try await provider.fetchTrending(kind: .movie, timeWindow: "week", page: 1)

    #expect(result.items.count == 1)
    #expect(result.items.first?.canonicalID == CanonicalMediaID(kind: .movie, tmdbID: 693134))
    #expect(capturedNonces.count == 2)
    #expect(capturedNonces[0] != capturedNonces[1])
    #expect(abs(capturedTimestamps[1] - Int(shiftedServerTime)) <= 3)
  }

  @Test func missingSecretThrowsClearErrorBeforeNetworkCall() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: ""
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "test-client")
    )
    let provider = RelayCatalogProvider(client: client)

    await #expect(throws: RelayClientError.missingSigningSecret) {
      _ = try await provider.fetchTrending(kind: nil, timeWindow: "week", page: 1)
    }
  }

  @Test func detailAndSeasonDecodingMapsCanonicalMediaAndLogo() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-xyz"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "test-client")
    )

    RelayMockURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      if path == "/v1/tmdb/tv/1399" {
        let json = """
        {
          "id": 1399,
          "name": "权力的游戏",
          "original_name": "Game of Thrones",
          "overview": "Seven noble families fight for control.",
          "first_air_date": "2011-04-17",
          "episode_run_time": [60],
          "vote_average": 8.4,
          "genres": [{"id": 18, "name": "剧情"}],
          "external_ids": {"imdb_id": "tt0944947"},
          "images": {"logos": [{"file_path": "/en-logo.png", "iso_639_1": "en"}, {"file_path": "/zh-logo.png", "iso_639_1": "zh"}]},
          "seasons": [{"season_number": 1, "name": "第 1 季", "episode_count": 10}],
          "credits": {"cast": [{"id": 22970, "name": "Peter Dinklage", "character": "Tyrion"}]}
        }
        """
        return (resp, Data(json.utf8))
      }
      if path == "/v1/tmdb/tv/1399/season/1" {
        let json = """
        {
          "season_number": 1,
          "name": "第 1 季",
          "episodes": [{"season_number": 1, "episode_number": 1, "name": "Winter Is Coming", "runtime": 62}]
        }
        """
        return (resp, Data(json.utf8))
      }
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { RelayMockURLProtocol.handler = nil }

    let provider = RelayCatalogProvider(client: client, languageCode: "zh-CN")
    let tv = try await provider.fetchDetail(for: CanonicalMediaID(kind: .tv, tmdbID: 1399))
    #expect(tv.imdbID == "tt0944947")
    #expect(tv.logoPath == "/zh-logo.png")
    #expect(tv.seasons.count == 1)
    #expect(tv.cast.first?.name == "Peter Dinklage")

    let season = try await provider.fetchSeasonDetail(tvID: 1399, seasonNumber: 1)
    #expect(season.episodes.count == 1)
    #expect(season.episodes.first?.name == "Winter Is Coming")
  }

  @Test func multiSearchReturnsMoviesTVShowsAndPeopleAndPersonDetailIncludesCrew() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-search"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "test-client")
    )

    RelayMockURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      if path == "/v1/tmdb/search/multi" {
        let json = """
        {
          "page": 1,
          "total_pages": 1,
          "total_results": 3,
          "results": [
            {
              "id": 525,
              "media_type": "person",
              "name": "Christopher Nolan",
              "known_for_department": "Directing",
              "profile_path": "/nolan.jpg",
              "known_for": [
                {"id": 27205, "media_type": "movie", "title": "Inception"},
                {"id": 157336, "media_type": "movie", "title": "Interstellar"}
              ]
            },
            {
              "id": 27205,
              "media_type": "movie",
              "title": "Inception",
              "release_date": "2010-07-16",
              "vote_average": 8.4
            },
            {
              "id": 1399,
              "media_type": "tv",
              "name": "Game of Thrones",
              "first_air_date": "2011-04-17",
              "vote_average": 8.4
            }
          ]
        }
        """
        return (resp, Data(json.utf8))
      }
      if path == "/v1/tmdb/person/525" {
        let json = """
        {
          "id": 525,
          "name": "Christopher Nolan",
          "biography": "British-American filmmaker.",
          "combined_credits": {
            "cast": [
              {"id": 99999, "media_type": "tv", "name": "Documentary Series", "first_air_date": "2020-01-01", "popularity": 12.0, "vote_count": 40, "vote_average": 7.5, "poster_path": "/doc.jpg"}
            ],
            "crew": [
              {"id": 27205, "media_type": "movie", "title": "Inception", "release_date": "2010-07-16", "popularity": 95.0, "vote_count": 35000, "vote_average": 8.4, "poster_path": "/inc.jpg"}
            ]
          }
        }
        """
        return (resp, Data(json.utf8))
      }
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { RelayMockURLProtocol.handler = nil }

    let provider = RelayCatalogProvider(client: client, languageCode: "en-US")
    let searchResult = try await provider.search(query: "Nolan", page: 1)
    #expect(searchResult.people.count == 1)
    #expect(searchResult.people.first?.id == 525)
    #expect(searchResult.people.first?.name == "Christopher Nolan")
    #expect(searchResult.people.first?.knownForDepartment == "Directing")
    #expect(searchResult.people.first?.knownForTitles == ["Inception", "Interstellar"])
    #expect(searchResult.media.count == 2)

    let personDetail = try await provider.fetchPersonDetail(personID: 525)
    #expect(personDetail.credits.count == 2)
    #expect(personDetail.credits.first?.canonicalID == CanonicalMediaID(kind: .movie, tmdbID: 27205))
    #expect(personDetail.credits.contains(where: { $0.canonicalID == CanonicalMediaID(kind: .tv, tmdbID: 99999) }))
  }

  @Test func personCreditsFilterByCategoryAndSortByDateAndRatingAscendingDescending() throws {
    let json = """
    {
      "id": 17419,
      "name": "Bryan Cranston",
      "combined_credits": {
        "cast": [
          {"id": 1, "media_type": "movie", "title": "Old Film", "release_date": "1998-07-24", "vote_average": 8.2, "vote_count": 15000, "popularity": 40, "poster_path": "/a.jpg"},
          {"id": 2, "media_type": "movie", "title": "New Film", "release_date": "2024-03-02", "vote_average": 7.1, "vote_count": 2000, "popularity": 30, "poster_path": "/b.jpg"},
          {"id": 3, "media_type": "tv", "name": "Breaking Bad", "first_air_date": "2008-01-20", "vote_average": 8.9, "vote_count": 14000, "popularity": 90, "episode_count": 62, "poster_path": "/c.jpg"},
          {"id": 4, "media_type": "tv", "name": "Late Show", "first_air_date": "2015-09-08", "vote_average": 6.4, "vote_count": 300, "popularity": 120, "genre_ids": [10767], "character": "Self", "poster_path": "/d.jpg"},
          {"id": 5, "media_type": "movie", "title": "Undated Unrated", "release_date": "", "vote_average": 0, "vote_count": 0, "popularity": 1}
        ],
        "crew": []
      }
    }
    """
    let dto = try JSONDecoder().decode(TMDBPersonDetailDTO.self, from: Data(json.utf8))
    let person = dto.toDomain()

    #expect(person.filteredAndSortedCredits(filter: .all, sortField: .relevance, direction: .descending).count == 5)
    #expect(person.filteredAndSortedCredits(filter: .movie, sortField: .relevance, direction: .descending).count == 3)
    #expect(person.filteredAndSortedCredits(filter: .tv, sortField: .relevance, direction: .descending).map(\.media.title) == ["Breaking Bad"])
    #expect(person.filteredAndSortedCredits(filter: .other, sortField: .relevance, direction: .descending).map(\.media.title) == ["Late Show"])

    let dateDesc = person.filteredAndSortedCredits(filter: .all, sortField: .releaseDate, direction: .descending).map(\.media.title)
    #expect(dateDesc == ["New Film", "Late Show", "Breaking Bad", "Old Film", "Undated Unrated"])

    let dateAsc = person.filteredAndSortedCredits(filter: .all, sortField: .releaseDate, direction: .ascending).map(\.media.title)
    #expect(dateAsc == ["Old Film", "Breaking Bad", "Late Show", "New Film", "Undated Unrated"])

    let ratingDesc = person.filteredAndSortedCredits(filter: .all, sortField: .rating, direction: .descending).map(\.media.title)
    #expect(ratingDesc == ["Breaking Bad", "Old Film", "New Film", "Late Show", "Undated Unrated"])

    let ratingAsc = person.filteredAndSortedCredits(filter: .all, sortField: .rating, direction: .ascending).map(\.media.title)
    #expect(ratingAsc == ["Late Show", "New Film", "Old Film", "Breaking Bad", "Undated Unrated"])
  }

  @Test func diskCacheServesColdStartWithoutNetworkAndFallsBackWhenRelayOffline() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("OlyCatalogDiskCacheTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-disk"
    )

    nonisolated(unsafe) var networkCalls = 0
    nonisolated(unsafe) var failNetwork = false
    RelayMockURLProtocol.handler = { request in
      networkCalls += 1
      if failNetwork {
        let resp = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!
        return (resp, Data(#"{"error":{"code":"ERR_UPSTREAM","message":"Service unavailable"}}"#.utf8))
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      let body = """
      {"page":1,"total_pages":1,"total_results":1,"results":[{"id":157336,"media_type":"movie","title":"Interstellar","release_date":"2014-11-05","vote_average":8.4}]}
      """
      return (resp, Data(body.utf8))
    }
    defer { RelayMockURLProtocol.handler = nil }

    // 1. 首次请求写入磁盘缓存
    let clientA = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "disk-client"),
      diskCacheDirectory: tempDir
    )
    let first: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await clientA.getJSON(
      tmdbPath: "/movie/popular",
      queryItems: [URLQueryItem(name: "language", value: "en-US")],
      cacheTTL: 600
    )
    #expect(first.results.first?.id == 157336)
    #expect(networkCalls == 1)
    #expect(await clientA.diskCacheSizeBytes() > 0)

    // 2. 冷启动新客户端命中磁盘新鲜缓存，0 次网络请求
    let clientB = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "disk-client"),
      diskCacheDirectory: tempDir
    )
    let coldHit: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await clientB.getJSON(
      tmdbPath: "/movie/popular",
      queryItems: [URLQueryItem(name: "language", value: "en-US")],
      cacheTTL: 600
    )
    #expect(coldHit.results.first?.id == 157336)
    #expect(networkCalls == 1)

    // 3. 写入短 TTL 缓存并令其过期，随后 Relay 返回 503，验证优雅降级读取过期磁盘缓存并触发离线状态
    let clientC = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "disk-client"),
      diskCacheDirectory: tempDir
    )
    let _: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await clientC.getJSON(
      tmdbPath: "/movie/now_playing",
      queryItems: [URLQueryItem(name: "language", value: "en-US")],
      cacheTTL: 0.05
    )
    #expect(networkCalls == 2)

    try await Task.sleep(for: .milliseconds(90))
    failNetwork = true

    let clientD = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "disk-client"),
      diskCacheDirectory: tempDir
    )
    nonisolated(unsafe) var offlineEvents: [Bool] = []
    await clientD.setOfflineStateHandler { offlineEvents.append($0) }

    let staleFallback: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await clientD.getJSON(
      tmdbPath: "/movie/now_playing",
      queryItems: [URLQueryItem(name: "language", value: "en-US")],
      cacheTTL: 600
    )
    #expect(staleFallback.results.first?.id == 157336)
    #expect(networkCalls == 3)
    #expect(await clientD.currentOfflineFallbackState() == true)
    #expect(offlineEvents.last == true)

    await clientD.clearDiskCache()
    #expect(await clientD.diskCacheSizeBytes() == 0)
  }

  @Test func posterImageLoaderEnforcesDiskLRULimitByModificationDate() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("OlyImageLRUTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-img"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "img-client"),
      enableDiskCache: false
    )
    let loader = PosterImageLoader(
      client: client,
      session: makeMockSession(),
      cacheDirectory: tempDir,
      maxDiskCacheBytes: 1000,
      pruneCheckInterval: 1
    )

    // 预置 3 个缓存文件，总计 1200 字节（超 1000 字节上限），其中 oldest.bin 最旧
    let oldest = tempDir.appendingPathComponent("oldest")
    let middle = tempDir.appendingPathComponent("middle")
    let newest = tempDir.appendingPathComponent("newest")
    try Data(repeating: 0xAA, count: 400).write(to: oldest)
    try Data(repeating: 0xBB, count: 400).write(to: middle)
    try Data(repeating: 0xCC, count: 400).write(to: newest)

    let now = Date.now
    try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-300)], ofItemAtPath: oldest.path)
    try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-100)], ofItemAtPath: middle.path)
    try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: newest.path)

    #expect(await loader.diskCacheSizeBytes() == 1200)
    await loader.enforceDiskCacheLimit()

    // 淘汰到 <= 80% (800 字节)：oldest 应被删除，middle 与 newest 保留
    #expect(await loader.diskCacheSizeBytes() == 800)
    #expect(!FileManager.default.fileExists(atPath: oldest.path))
    #expect(FileManager.default.fileExists(atPath: middle.path))
    #expect(FileManager.default.fileExists(atPath: newest.path))
  }

  @Test func discoverPassesExtendedMultiDimensionalFilterQueryParams() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-discover"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "discover-client")
    )

    nonisolated(unsafe) var capturedItems: [String: String] = [:]
    RelayMockURLProtocol.handler = { request in
      if let url = request.url, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
        for item in comps.queryItems ?? [] {
          capturedItems[item.name] = item.value ?? ""
        }
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, Data(#"{"page":1,"total_pages":2,"total_results":25,"results":[]}"#.utf8))
    }
    defer { RelayMockURLProtocol.handler = nil }

    let provider = RelayCatalogProvider(client: client, languageCode: "zh-CN")
    let filter = DiscoverFilter(
      kind: .tv,
      sortBy: "vote_average.desc",
      genreIDs: [18, 16],
      releaseDateGte: "2020-01-01",
      releaseDateLte: "2029-12-31",
      originalLanguage: "ja",
      networkIDs: [213, 49],
      minVoteAverage: 8.0,
      page: 2
    )
    let page = try await provider.discover(filter)
    #expect(page.totalPages == 2)
    #expect(capturedItems["with_genres"] == "16,18")
    #expect(capturedItems["first_air_date.gte"] == "2020-01-01")
    #expect(capturedItems["first_air_date.lte"] == "2029-12-31")
    #expect(capturedItems["with_original_language"] == "ja")
    #expect(capturedItems["with_networks"] == "49,213")
    #expect(capturedItems["vote_average.gte"] == "8.0")
    #expect(capturedItems["vote_count.gte"] == "50")
    #expect(capturedItems["page"] == "2")
  }

  @Test func movieDetailDecodesDirectorCollectionTrailersAndFetchesCollectionDetail() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-col"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "col-client")
    )

    RelayMockURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      if path == "/v1/tmdb/movie/438631" {
        let json = """
        {
          "id": 438631,
          "title": "Dune",
          "release_date": "2021-09-15",
          "vote_average": 7.8,
          "belongs_to_collection": {
            "id": 726871,
            "name": "Dune Collection",
            "poster_path": "/dune-col.jpg",
            "backdrop_path": "/dune-col-bg.jpg"
          },
          "credits": {
            "cast": [{"id": 1190668, "name": "Timothée Chalamet", "character": "Paul Atreides"}],
            "crew": [
              {"id": 137427, "name": "Denis Villeneuve", "job": "Director", "profile_path": "/denis.jpg"},
              {"id": 999, "name": "Hans Zimmer", "job": "Original Music Composer"}
            ]
          },
          "videos": {
            "results": [
              {"id": "v1", "name": "Clip", "site": "YouTube", "key": "clip123", "type": "Clip", "official": true},
              {"id": "v2", "name": "Official Trailer", "site": "YouTube", "key": "n9xhJrPXop4", "type": "Trailer", "official": true}
            ]
          }
        }
        """
        return (resp, Data(json.utf8))
      }
      if path == "/v1/tmdb/collection/726871" {
        let json = """
        {
          "id": 726871,
          "name": "Dune Collection",
          "overview": "Epic sci-fi saga.",
          "poster_path": "/dune-col.jpg",
          "backdrop_path": "/dune-col-bg.jpg",
          "parts": [
            {"id": 693134, "title": "Dune: Part Two", "release_date": "2024-02-27", "vote_average": 8.3},
            {"id": 438631, "title": "Dune", "release_date": "2021-09-15", "vote_average": 7.8}
          ]
        }
        """
        return (resp, Data(json.utf8))
      }
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    defer { RelayMockURLProtocol.handler = nil }

    let provider = RelayCatalogProvider(client: client, languageCode: "en-US")
    let detail = try await provider.fetchDetail(for: CanonicalMediaID(kind: .movie, tmdbID: 438631))
    #expect(detail.directorsOrCreators.map(\.name) == ["Denis Villeneuve"])
    #expect(detail.collection?.id == 726871)
    #expect(detail.collection?.name == "Dune Collection")
    #expect(detail.trailers.count == 1)
    #expect(detail.trailers.first?.watchURL?.absoluteString == "https://www.youtube.com/watch?v=n9xhJrPXop4")

    let col = try await provider.fetchCollectionDetail(collectionID: 726871)
    #expect(col.name == "Dune Collection")
    #expect(col.parts.map(\.canonicalID.tmdbID) == [438631, 693134])
  }

  @Test func imdbSingleRatingSignsCachesAndNegativelyCaches404() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-imdb"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "imdb-client")
    )

    let requestCount = LockedValue<Int>(0)
    let requestedPaths = LockedValue<[String]>([])
    RelayMockURLProtocol.handler = { request in
      requestCount.withLock { $0 += 1 }
      let path = request.url?.path ?? ""
      requestedPaths.withLock { $0.append(path) }

      #expect(request.value(forHTTPHeaderField: "X-Kinelum-Key-Id") == "v1")
      #expect(request.value(forHTTPHeaderField: "X-Kinelum-Signature")?.isEmpty == false)
      #expect(request.value(forHTTPHeaderField: "X-Kinelum-Nonce")?.isEmpty == false)
      #expect(request.value(forHTTPHeaderField: "X-Kinelum-Client-Id") == "imdb-client")

      if path == "/v1/imdb/ratings/tt0111161" {
        let json = #"{"id":"tt0111161","averageRating":9.3,"numVotes":2900000}"#
        let resp = HTTPURLResponse(
          url: request.url!,
          statusCode: 200,
          httpVersion: nil,
          headerFields: ["X-Kinelum-Cache": "HIT-MEM"]
        )!
        return (resp, Data(json.utf8))
      }

      let notFoundJSON = #"{"error":{"code":"ERR_NOT_FOUND","message":"IMDb rating not found","serverTime":1798115000}}"#
      let resp = HTTPURLResponse(
        url: request.url!,
        statusCode: 404,
        httpVersion: nil,
        headerFields: ["X-Kinelum-Cache": "HIT-MEM"]
      )!
      return (resp, Data(notFoundJSON.utf8))
    }
    defer { RelayMockURLProtocol.handler = nil }

    // 非法 ID 在客户端直接拦截，不发网络请求
    let invalid = try await client.fetchIMDbRating(id: "not-an-imdb-id")
    #expect(invalid == nil)
    #expect(try await client.fetchIMDbRating(id: "tt1234") == nil)
    #expect(requestCount.value == 0)

    // 命中 200 并缓存
    let rating = try await client.fetchIMDbRating(id: "tt0111161")
    #expect(rating?.id == "tt0111161")
    #expect(rating?.averageRating == 9.3)
    #expect(rating?.numVotes == 2_900_000)
    #expect(rating?.formattedVotes == "2.9M")
    #expect(rating?.imdbURL?.absoluteString == "https://www.imdb.com/title/tt0111161/")

    let cachedRating = try await client.fetchIMDbRating(id: "tt0111161")
    #expect(cachedRating == rating)
    #expect(requestCount.value == 1)

    // 404 负缓存，重复请求不回源
    let missing1 = try await client.fetchIMDbRating(id: "tt9999999")
    let missing2 = try await client.fetchIMDbRating(id: "tt9999999")
    #expect(missing1 == nil)
    #expect(missing2 == nil)
    #expect(requestCount.value == 2)
    #expect(requestedPaths.value == ["/v1/imdb/ratings/tt0111161", "/v1/imdb/ratings/tt9999999"])
  }

  @Test func imdbUnavailableDoesNotToggleCatalogOfflineState() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("oly-imdb-offline-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-imdb-503"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "imdb-503-client"),
      diskCacheDirectory: tempDir
    )

    RelayMockURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      if path == "/v1/imdb/ratings/tt0111161" {
        let json = #"{"error":{"code":"ERR_IMDB_UNAVAILABLE","message":"IMDb ratings dataset not ready","serverTime":1798115000}}"#
        let resp = HTTPURLResponse(
          url: request.url!,
          statusCode: 503,
          httpVersion: nil,
          headerFields: ["Retry-After": "60"]
        )!
        return (resp, Data(json.utf8))
      }
      if path == "/v1/imdb/ratings/tt0068646" {
        let json = #"{"id":"tt0068646","averageRating":9.2,"numVotes":2000000}"#
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (resp, Data(json.utf8))
      }
      if path == "/v1/tmdb/trending/all/week" {
        let resp = HTTPURLResponse(url: request.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!
        return (resp, Data())
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
      return (resp, Data())
    }
    defer { RelayMockURLProtocol.handler = nil }

    // 503 ERR_IMDB_UNAVAILABLE 返回专属错误且不置离线状态
    do {
      _ = try await client.fetchIMDbRating(id: "tt0111161")
      Issue.record("Expected imdbUnavailable error")
    } catch let error as RelayClientError {
      #expect(error == .imdbUnavailable(retryAfterSeconds: 60))
      #expect(error.isTransientOrOffline == false)
    }
    #expect(await client.currentOfflineFallbackState() == false)

    // RelayCatalogProvider 对 503 优雅降级返回 nil
    let provider = RelayCatalogProvider(client: client, languageCode: "en-US")
    #expect(await provider.fetchIMDbRating(imdbID: "tt0111161") == nil)

    // 验证当 TMDB 目录处于 stale 离线降级状态时，IMDb 200 不会错误清除 offline 标记
    let sampleTMDB = #"{"page":1,"total_pages":1,"total_results":1,"results":[{"id":693134,"media_type":"movie","title":"Dune: Part Two"}]}"#
    let cacheKey = "/v1/tmdb/trending/all/week?language=en-US&page=1"
    let digest = SHA256.hash(data: Data(cacheKey.utf8)).map { String(format: "%02x", $0) }.joined()
    // 使用较新的 storedAt（1 小时前）确保处于 stale 回退窗口内
    let oneHourAgo = Date.now.addingTimeInterval(-3600)
    let encoder = JSONEncoder()
    struct SeedEnvelope: Encodable {
      let storedAt: Date
      let ttlSeconds: TimeInterval
      let payload: Data
    }
    let envData = try encoder.encode(SeedEnvelope(storedAt: oneHourAgo, ttlSeconds: 60, payload: Data(sampleTMDB.utf8)))
    try envData.write(to: tempDir.appendingPathComponent("\(digest).cache"))

    _ = try await provider.fetchTrending(kind: nil, timeWindow: "week", page: 1)
    #expect(await client.currentOfflineFallbackState() == true)

    let godfather = try await client.fetchIMDbRating(id: "tt0068646")
    #expect(godfather?.averageRating == 9.2)
    #expect(await client.currentOfflineFallbackState() == true)
  }

  @Test func imdbBatchQueryFiltersDuplicatesChunksAndEncodesCommasInSignature() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-batch"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "batch-client")
    )

    let batchSizes = LockedValue<[Int]>([])
    RelayMockURLProtocol.handler = { request in
      let url = try #require(request.url)
      let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
      #expect(components.path == "/v1/imdb/ratings")
      let idsRaw = components.queryItems?.first(where: { $0.name == "ids" })?.value ?? ""
      let ids = idsRaw.split(separator: ",").map(String.init)
      batchSizes.withLock { $0.append(ids.count) }

      // 独立验签，确认逗号被编码为 %2C
      let ts = request.value(forHTTPHeaderField: "X-Kinelum-Timestamp") ?? ""
      let nonce = request.value(forHTTPHeaderField: "X-Kinelum-Nonce") ?? ""
      let cid = request.value(forHTTPHeaderField: "X-Kinelum-Client-Id") ?? ""
      let encodedIDs = idsRaw.replacingOccurrences(of: ",", with: "%2C")
      let canonical = "GET\n/v1/imdb/ratings\nids=\(encodedIDs)\n\(ts)\n\(nonce)\n\(cid)"
      let mac = HMAC<SHA256>.authenticationCode(
        for: Data(canonical.utf8),
        using: SymmetricKey(data: Data("secret-batch".utf8))
      )
      let expectedSig = Data(mac)
        .base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
      #expect(request.value(forHTTPHeaderField: "X-Kinelum-Signature") == expectedSig)

      var ratingsMap: [String: [String: Any]] = [:]
      for id in ids where id != "tt0000999" {
        ratingsMap[id] = ["averageRating": 7.5, "numVotes": 1200]
      }
      let payload = try JSONSerialization.data(withJSONObject: ["ratings": ratingsMap])
      let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, payload)
    }
    defer { RelayMockURLProtocol.handler = nil }

    // 构造 105 个唯一合法 ID + 重复项 + 非法项 -> 应分为 100 与 5 两批
    var input = (0..<105).map { String(format: "tt%07d", $0 + 1) }
    input.append("tt0000001")
    input.append("invalid")
    input[99] = "tt0000999" // 故意让一个缺失，验证负缓存

    let first = try await client.fetchIMDbRatings(ids: input)
    #expect(batchSizes.value == [100, 5])
    #expect(first.count == 104)
    #expect(first["tt0000999"] == nil)
    #expect(first["tt0000001"]?.formattedVotes == "1.2K")

    // 第二次全命中内存正/负缓存，不触发网络请求
    let second = try await client.fetchIMDbRatings(ids: input)
    #expect(second == first)
    #expect(batchSizes.value == [100, 5])
  }

  @Test func healthStatusSupportsLegacyAndIMDbExtendedPayloads() async throws {
    let config = RelayConfiguration(
      baseURL: try #require(URL(string: "https://tmdb.pureding.org")),
      signingKeyID: "v1",
      signingSecretString: "secret-health"
    )
    let client = RelayCatalogClient(
      configuration: config,
      session: makeMockSession(),
      clientIDProvider: StaticClientIDProvider(id: "health-client")
    )

    let mode = LockedValue<Bool>(false)
    RelayMockURLProtocol.handler = { request in
      let json: String
      if mode.value {
        json = #"{"status":"ok","ts":1798115000,"imdb":{"ready":true,"titles":1600000,"updatedAt":1798110000}}"#
      } else {
        json = #"{"status":"ok","ts":1798115000}"#
      }
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, Data(json.utf8))
    }
    defer { RelayMockURLProtocol.handler = nil }

    let legacy = try await client.checkHealthStatus()
    #expect(legacy.status == "ok")
    #expect(legacy.imdb == nil)

    mode.withLock { $0 = true }
    let extended = try await client.checkHealthStatus()
    #expect(extended.imdb == RelayIMDbDatasetStatus(ready: true, titles: 1_600_000, updatedAt: 1_798_110_000))
  }
}
