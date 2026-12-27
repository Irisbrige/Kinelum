import Foundation
import Testing
@testable import OlyTheater

@Suite("EpisodePagination")
struct EpisodePaginationTests {
  private func makeEpisode(season: Int = 1, number: Int) -> EpisodeDetail {
    EpisodeDetail(
      seasonNumber: season,
      episodeNumber: number,
      name: "Episode \(number)",
      overview: nil,
      stillPath: nil,
      airDate: nil,
      runtimeMinutes: 24,
      voteAverage: nil
    )
  }

  @Test func emptyEpisodesReturnsNoPages() {
    #expect(EpisodePagination.pages(for: []).isEmpty)
  }

  @Test func singlePageWhenAtOrBelowPageSize() {
    let twelve = (1...12).map { makeEpisode(number: $0) }
    let twelvePages = EpisodePagination.pages(for: twelve)
    #expect(twelvePages.count == 1)
    #expect(twelvePages[0].rangeLabel == "1–12")
    #expect(twelvePages[0].episodes.count == 12)

    let twenty = (1...20).map { makeEpisode(number: $0) }
    let twentyPages = EpisodePagination.pages(for: twenty)
    #expect(twentyPages.count == 1)
    #expect(twentyPages[0].rangeLabel == "1–20")
  }

  @Test func singleEpisodeTrailingPageUsesSingleNumberLabel() {
    let episodes = (1...21).map { makeEpisode(number: $0) }
    let pages = EpisodePagination.pages(for: episodes)
    #expect(pages.count == 2)
    #expect(pages[0].rangeLabel == "1–20")
    #expect(pages[0].episodes.count == 20)
    #expect(pages[1].rangeLabel == "21")
    #expect(pages[1].episodes.count == 1)
  }

  @Test func ultraLongSeasonPaginatesIntoChunksOfTwenty() {
    let episodes = (1...1250).map { makeEpisode(number: $0) }
    let pages = EpisodePagination.pages(for: episodes)

    #expect(pages.count == 63)
    #expect(pages.first?.rangeLabel == "1–20")
    #expect(pages[31].rangeLabel == "621–640")
    #expect(pages.last?.rangeLabel == "1241–1250")
    #expect(pages.last?.episodes.count == 10)
    #expect(pages.allSatisfy { $0.episodes.count <= 20 })
    #expect(pages.reduce(0) { $0 + $1.episodes.count } == 1250)

    #expect(EpisodePagination.pageIndex(containing: "1-1", in: pages) == 0)
    #expect(EpisodePagination.pageIndex(containing: "1-20", in: pages) == 0)
    #expect(EpisodePagination.pageIndex(containing: "1-21", in: pages) == 1)
    #expect(EpisodePagination.pageIndex(containing: "1-635", in: pages) == 31)
    #expect(EpisodePagination.pageIndex(containing: "1-1250", in: pages) == 62)
    #expect(EpisodePagination.pageIndex(containing: "1-9999", in: pages) == nil)
  }

  @Test func nonContiguousEpisodeNumbersKeepMaxTwentyPerPage() {
    let numbers = [0, 1, 2, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 22, 25, 30]
    let episodes = numbers.map { makeEpisode(number: $0) }
    let pages = EpisodePagination.pages(for: episodes)

    #expect(pages.count == 2)
    #expect(pages[0].episodes.count == 20)
    #expect(pages[0].rangeLabel == "0–22")
    #expect(pages[1].episodes.count == 2)
    #expect(pages[1].rangeLabel == "25–30")
  }

  @Test func episodeSourceSummaryReflectsSnapshotState() {
    let sourceID = UUID()
    let stream = ResolvedStream(
      id: "s1",
      sourceID: sourceID,
      sourceName: "NAS",
      sourceKind: .emby,
      remoteItemID: "item-1",
      mediaSourceID: "ms-1",
      displayLabel: "4K HDR",
      container: "mkv",
      width: 3840,
      height: 2160,
      videoCodec: "hevc",
      hdrFormat: "HDR10",
      audioSummary: "TrueHD",
      bitRate: 20_000_000,
      fileSizeBytes: nil,
      latencyMs: 12
    )

    let idleSummary = EpisodeSourceSummary.from(episodeNumber: 1, snapshot: nil)
    #expect(idleSummary == .idle)

    let loadingSnap = SeasonSourceResolutionSnapshot(
      streamsByEpisode: [1: [stream]],
      sourceStates: [sourceID: .loading],
      isFinished: false
    )
    #expect(EpisodeSourceSummary.from(episodeNumber: 1, snapshot: loadingSnap) == .available(count: 1, bestBadge: "4K HDR10"))
    #expect(EpisodeSourceSummary.from(episodeNumber: 2, snapshot: loadingSnap) == .loading)

    let finishedSnap = SeasonSourceResolutionSnapshot(
      streamsByEpisode: [1: [stream]],
      sourceStates: [sourceID: .found(1)],
      isFinished: true
    )
    #expect(EpisodeSourceSummary.from(episodeNumber: 2, snapshot: finishedSnap) == .unavailable)
  }
}
