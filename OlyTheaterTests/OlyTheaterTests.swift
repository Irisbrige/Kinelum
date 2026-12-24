import Foundation
import OlyPlaybackCore
import OlyPlaybackModel
@testable import OlyTheater
import Testing

struct CanonicalMediaIDTests {
  @Test func storageKeyAndProgressKeyRoundTrip() {
    let movie = CanonicalMediaID(kind: .movie, tmdbID: 693134)
    #expect(movie.storageKey == "tmdb:movie:693134")
    #expect(movie.progressKey() == "tmdb:movie:693134")
    #expect(CanonicalMediaID(storageKey: movie.storageKey) == movie)

    let tv = CanonicalMediaID(kind: .tv, tmdbID: 1399)
    #expect(tv.storageKey == "tmdb:tv:1399")
    #expect(tv.progressKey(season: 2, episode: 5) == "tmdb:tv:1399:s2:e5")
    #expect(CanonicalMediaID(storageKey: tv.storageKey) == tv)
    #expect(CanonicalMediaID(storageKey: "invalid:key") == nil)
  }

  @Test func playbackCoreLinkingAndSourceHeadersWork() {
    let url = URL(string: "https://emby.example.com/emby/Videos/101/stream?Static=true")!
    let source = PlaybackSource(url: url, httpHeaders: ["X-Emby-Token": "abc"])
    #expect(source.url == url)
    #expect(source.httpHeaders["X-Emby-Token"] == "abc")
    #expect(!PlaybackError.networkFailure("timeout").localizedMessage.isEmpty)
  }
}
