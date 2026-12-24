import CryptoKit
import Foundation
@testable import OlyTheater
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

    #expect(request.value(forHTTPHeaderField: "X-Oly-Key-Id") == "v1")
    #expect(request.value(forHTTPHeaderField: "X-Oly-Timestamp") == "1798115000")
    #expect(request.value(forHTTPHeaderField: "X-Oly-Nonce") == "nonce-fixed-001")
    #expect(request.value(forHTTPHeaderField: "X-Oly-Client-Id") == "client-uuid-1")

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
    #expect(request.value(forHTTPHeaderField: "X-Oly-Signature") == expectedSig)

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
      capturedNonces.append(request.value(forHTTPHeaderField: "X-Oly-Nonce") ?? "")
      capturedTimestamps.append(Int(request.value(forHTTPHeaderField: "X-Oly-Timestamp") ?? "0") ?? 0)

      if capturedNonces.count == 1 {
        let resp = HTTPURLResponse(
          url: request.url!,
          statusCode: 401,
          httpVersion: nil,
          headerFields: ["X-Oly-Server-Time": String(Int(shiftedServerTime))]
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
}
