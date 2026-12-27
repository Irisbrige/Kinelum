import Foundation

/// 影视目录层统一协议（V1.0 由 RelayCatalogProvider 实现，后续可扩展 Trakt / 榜单等）
nonisolated protocol CatalogProvider: Sendable {
  func fetchTrending(kind: MediaKind?, timeWindow: String, page: Int) async throws -> PagedMediaResult
  func fetchMovieList(category: String, page: Int) async throws -> PagedMediaResult
  func fetchTVList(category: String, page: Int) async throws -> PagedMediaResult
  func discover(_ filter: DiscoverFilter) async throws -> PagedMediaResult
  func fetchDetail(for id: CanonicalMediaID) async throws -> MediaDetail
  func fetchSeasonDetail(tvID: Int, seasonNumber: Int) async throws -> SeasonDetail
  func fetchCollectionDetail(collectionID: Int) async throws -> CollectionDetail
  func fetchPersonDetail(personID: Int) async throws -> PersonDetail
  func fetchGenres(kind: MediaKind) async throws -> [MediaGenre]
  func search(query: String, page: Int) async throws -> PagedSearchResult
  func fetchIMDbRating(imdbID: String) async -> IMDbRating?
  func fetchIMDbRatings(imdbIDs: [String]) async -> [String: IMDbRating]
}

extension CatalogProvider {
  nonisolated func fetchCollectionDetail(collectionID: Int) async throws -> CollectionDetail {
    throw URLError(.unsupportedURL)
  }

  nonisolated func fetchIMDbRating(imdbID: String) async -> IMDbRating? {
    nil
  }

  nonisolated func fetchIMDbRatings(imdbIDs: [String]) async -> [String: IMDbRating] {
    [:]
  }
}
