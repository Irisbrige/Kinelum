import CryptoKit
import Foundation
@testable import Kinelum
import Testing

private final class DanmakuMockURLProtocol: URLProtocol, @unchecked Sendable {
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
struct DanmakuParserAndClientTests {
  private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DanmakuMockURLProtocol.self]
    return URLSession(configuration: config)
  }

  private func makeClient() throws -> RelayCatalogClient {
    let cfg = RelayConfiguration(
      baseURL: try #require(URL(string: "https://relay.example.com")),
      signingKeyID: "v1",
      signingSecretString: "test-danmu-secret"
    )
    return RelayCatalogClient(
      configuration: cfg,
      session: makeMockSession(),
      enableDiskCache: false
    )
  }

  @Test func parsesCommentJSONWithAndWithoutEnvelopeAndMixedTimeTypes() throws {
    let bareJSON = Data("""
    {
      "videoDuration": 2730,
      "count": 3,
      "comments": [
        {"p": "12.50,5,16711680,[qq]", "m": "顶部弹幕", "cid": 2, "t": 12.5},
        {"p": "0.00,1,16777215,[qq]", "m": "第一条\\n换行", "cid": 1, "t": 0},
        {"p": "5.00,4,65535,[bili]", "m": "   ", "cid": 3, "t": 5}
      ]
    }
    """.utf8)

    let pkg1 = try DanmakuParser.parseCommentsJSON(
      bareJSON,
      commentID: 10076,
      animeID: 2125916,
      animeTitle: "庆余年 第二季(2024) from tencent",
      episodeTitle: "第1集"
    )
    #expect(pkg1.videoDurationSeconds == 2730)
    #expect(pkg1.comments.count == 2)
    #expect(pkg1.comments[0].id == 1)
    #expect(pkg1.comments[0].timeSeconds == 0)
    #expect(pkg1.comments[0].text == "第一条 换行")
    #expect(pkg1.comments[0].mode == .scroll)
    #expect(pkg1.comments[1].id == 2)
    #expect(pkg1.comments[1].timeSeconds == 12.5)
    #expect(pkg1.comments[1].mode == .top)
    #expect(pkg1.comments[1].colorRGB == 0xFF0000)
    #expect(pkg1.sourceTag == "tencent")

    let wrappedJSON = Data("""
    {
      "errorCode": 0,
      "success": true,
      "errorMessage": "",
      "count": 1,
      "comments": [
        {"p": "3.25,4,notanumber,[qq]", "m": "底部兜底"}
      ]
    }
    """.utf8)

    let pkg2 = try DanmakuParser.parseCommentsJSON(wrappedJSON, commentID: 99)
    #expect(pkg2.comments.count == 1)
    #expect(pkg2.comments[0].timeSeconds == 3.25)
    #expect(pkg2.comments[0].mode == .bottom)
    #expect(pkg2.comments[0].colorRGB == 0xFFFFFF)

    // 优酷源实测 videoDuration 为浮点（1559.97），同时覆盖字符串数字混用
    let flexibleJSON = Data("""
    {
      "videoDuration": 1559.97,
      "count": "2",
      "comments": [
        {"p": "1.00,1,16777215,[youku]", "m": "有刀子吗？", "cid": "1001", "t": "1.5"},
        {"p": "2.00,1,16777215,[youku]", "m": "没有", "cid": 1002, "t": 2}
      ]
    }
    """.utf8)
    let pkg3 = try DanmakuParser.parseCommentsJSON(flexibleJSON, commentID: 10203)
    #expect(pkg3.videoDurationSeconds == 1560)
    #expect(pkg3.comments.count == 2)
    #expect(pkg3.comments[0].id == 1001)
    #expect(pkg3.comments[0].timeSeconds == 1.5)
    #expect(pkg3.comments[1].id == 1002)
    #expect(pkg3.comments[1].timeSeconds == 2.0)

    let strDurationJSON = Data(#"{"videoDuration":"2730.4","comments":[{"p":"0,1,16777215,[qq]","m":"hi","cid":1,"t":0}]}"#.utf8)
    let pkg4 = try DanmakuParser.parseCommentsJSON(strDurationJSON, commentID: 10076)
    #expect(pkg4.videoDurationSeconds == 2730)

    // bangumi episodeNumber 混用整数与字符串，以及跳过缺失 id 的脏条目
    let mixedBangumiJSON = Data("""
    {
      "bangumi": {
        "animeId": 900,
        "animeTitle": "测试电影(2024) from tencent",
        "episodes": [
          {"episodeId": 11, "episodeTitle": "原声版", "episodeNumber": 1},
          {"episodeId": 12, "episodeTitle": "国语版", "episodeNumber": "2"},
          {"episodeTitle": "无效脏条目"}
        ]
      }
    }
    """.utf8)
    let mixedDetail = try DanmakuParser.parseSeriesDetail(mixedBangumiJSON)
    #expect(mixedDetail.episodes.count == 2)
    #expect(mixedDetail.episodes[0].parsedEpisodeNumber == 1)
    #expect(mixedDetail.episodes[1].parsedEpisodeNumber == 2)
  }

  @Test func filtersFakeMatchResultsAndParsesStringEpisodeNumbers() throws {
    let fakeMatchJSON = Data("""
    {
      "errorCode": 0,
      "success": true,
      "isMatched": true,
      "matches": [
        {
          "episodeId": 10251,
          "animeId": 0,
          "animeTitle": "unknown.mkv",
          "episodeTitle": "【unknown】 unknown.mkv",
          "type": "",
          "typeDescription": "链接解析",
          "shift": 0
        },
        {
          "episodeId": 10113,
          "animeId": 3484607,
          "animeTitle": "庆余年 第一季(2019)【国产剧】from tencent",
          "episodeTitle": "【qq】 庆余年 第1集",
          "type": "国产剧",
          "typeDescription": "国产剧",
          "shift": 1.5
        }
      ]
    }
    """.utf8)

    let candidates = try DanmakuParser.parseMatchCandidates(fakeMatchJSON)
    #expect(candidates.count == 1)
    #expect(candidates[0].animeID == 3484607)
    #expect(candidates[0].episodeID == 10113)
    #expect(candidates[0].shiftSeconds == 1.5)
    #expect(candidates[0].sourceTag == "tencent")

    let bangumiJSON = Data("""
    {
      "errorCode": 0,
      "success": true,
      "bangumi": {
        "animeId": 2125916,
        "animeTitle": "庆余年 第二季(2024) from tencent",
        "typeDescription": "国产剧",
        "episodes": [
          {"seasonId": "s1", "episodeId": 1, "episodeTitle": "第1集", "episodeNumber": "1"},
          {"seasonId": "s1", "episodeId": 2, "episodeTitle": "第2集 花絮", "episodeNumber": "2"},
          {"seasonId": "s1", "episodeId": 3, "episodeTitle": "SP1 特别篇", "episodeNumber": "SP1"},
          {"seasonId": "s1", "episodeId": 4, "episodeTitle": "PV 预告", "episodeNumber": "3"}
        ]
      }
    }
    """.utf8)

    let detail = try DanmakuParser.parseSeriesDetail(bangumiJSON)
    #expect(detail.episodes.count == 4)
    #expect(detail.episodes[0].parsedEpisodeNumber == 1)
    #expect(detail.episodes[0].episodeNumberRaw == "1")
    #expect(detail.episodes[2].parsedEpisodeNumber == nil)
    #expect(detail.episodes[3].parsedEpisodeNumber == nil)
    #expect(DanmakuParser.parseEpisodeNumber(from: "", fallbackTitle: "第08话 激战") == 8)
  }

  @Test func postRequestSignsWithoutBodyRetriesClockSkewAndDoesNotMarkCatalogOffline() async throws {
    let client = try makeClient()
    var attempt = 0
    var seenTimeout: TimeInterval = 0
    var seenBody: Data?

    DanmakuMockURLProtocol.handler = { req in
      attempt += 1
      seenTimeout = req.timeoutInterval
      if let stream = req.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var buf = Data()
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
        defer { chunk.deallocate() }
        while stream.hasBytesAvailable {
          let read = stream.read(chunk, maxLength: 1024)
          if read > 0 { buf.append(chunk, count: read) } else { break }
        }
        seenBody = buf
      } else {
        seenBody = req.httpBody
      }

      if attempt == 1 {
        let resp = HTTPURLResponse(
          url: req.url!,
          statusCode: 401,
          httpVersion: nil,
          headerFields: ["X-Kinelum-Server-Time": "1800000000"]
        )!
        let body = Data(#"{"error":{"code":"ERR_TIMESTAMP_EXPIRED","message":"expired","serverTime":1800000000}}"#.utf8)
        return (resp, body)
      }

      let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, Data(#"{"errorCode":0,"success":true,"matches":[]}"#.utf8))
    }

    let payload = DanmuMatchRequestDTO(
      fileName: "测试剧 S01E01.mkv",
      fileHash: "",
      fileSize: 0,
      videoDuration: 1200,
      matchMode: "fileNameOnly"
    )
    let data = try await client.postDanmuJSON(path: "/v1/danmu/api/v2/match", body: payload)
    #expect(attempt == 2)
    #expect(seenTimeout == 35)
    #expect(seenBody?.isEmpty == false)
    #expect(String(data: data, encoding: .utf8)?.contains("matches") == true)

    // 验证 503 ERR_DANMU_UNAVAILABLE 与 400 ERR_BAD_REQUEST 分类，且不污染目录离线状态
    DanmakuMockURLProtocol.handler = { req in
      let resp = HTTPURLResponse(
        url: req.url!,
        statusCode: 503,
        httpVersion: nil,
        headerFields: ["Retry-After": "45"]
      )!
      return (resp, Data(#"{"error":{"code":"ERR_DANMU_UNAVAILABLE","message":"disabled"}}"#.utf8))
    }
    await #expect(throws: RelayClientError.danmuUnavailable(retryAfterSeconds: 45)) {
      _ = try await client.getDanmuData(path: "/v1/danmu/api/v2/search/anime", queryItems: [URLQueryItem(name: "keyword", value: "a")])
    }
    #expect(await client.currentOfflineFallbackState() == false)

    DanmakuMockURLProtocol.handler = { req in
      let resp = HTTPURLResponse(url: req.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
      return (resp, Data(#"{"error":{"code":"ERR_BAD_REQUEST","message":"keyword is required"}}"#.utf8))
    }
    await #expect(throws: RelayClientError.badRequest("keyword is required")) {
      _ = try await client.getDanmuData(path: "/v1/danmu/api/v2/search/anime")
    }
  }

  @Test func healthStatusSupportsOptionalDanmuField() async throws {
    let client = try makeClient()
    DanmakuMockURLProtocol.handler = { req in
      let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, Data(#"{"status":"ok","ts":1798541458,"danmu":{"enabled":true,"upstreams":2}}"#.utf8))
    }
    let withDanmu = try await client.checkHealthStatus()
    #expect(withDanmu.danmu == RelayDanmuStatus(enabled: true, upstreams: 2))

    DanmakuMockURLProtocol.handler = { req in
      let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, Data(#"{"status":"ok","ts":1798541458}"#.utf8))
    }
    let legacy = try await client.checkHealthStatus()
    #expect(legacy.danmu == nil)
  }

  @Test func danmakuDiskCacheHandlesFreshStaleRejectionAndLRU() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("DanmakuCacheTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let cache = DanmakuDiskCache(
      directory: tempDir,
      maxBytes: 2_000,
      maxEntryBytes: 1_000,
      staleMaxAgeSeconds: 100
    )

    let t0 = Date(timeIntervalSince1970: 1_000)
    let tooBig = Data(repeating: 0xAA, count: 1_200)
    #expect(await cache.write(key: "too-big", data: tooBig, ttlSeconds: 30, now: t0) == false)

    let payload = Data(repeating: 0x01, count: 600)
    #expect(await cache.write(key: "k1", data: payload, ttlSeconds: 10, now: t0) == true)
    let fresh = await cache.read(key: "k1", now: t0.addingTimeInterval(5))
    #expect(fresh?.isFresh == true)
    #expect(fresh?.isUsableStale == true)

    let stale = await cache.read(key: "k1", now: t0.addingTimeInterval(20))
    #expect(stale?.isFresh == false)
    #expect(stale?.isUsableStale == true)

    // 触发 LRU 淘汰
    _ = await cache.write(key: "k2", data: Data(repeating: 0x02, count: 700), ttlSeconds: 60, now: t0.addingTimeInterval(21))
    _ = await cache.write(key: "k3", data: Data(repeating: 0x03, count: 700), ttlSeconds: 60, now: t0.addingTimeInterval(22))
    _ = await cache.write(key: "k4", data: Data(repeating: 0x04, count: 700), ttlSeconds: 60, now: t0.addingTimeInterval(23))
    await cache.forcePrune()
    let sizeAfter = await cache.diskSizeBytes()
    #expect(sizeAfter <= 2_000)
  }
}
