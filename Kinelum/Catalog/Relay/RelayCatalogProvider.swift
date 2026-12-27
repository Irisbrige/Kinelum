import Foundation

/// 通过 OlyTheaterRelay 提供的完整全球电影/剧集目录实现
nonisolated final class RelayCatalogProvider: CatalogProvider {
  private let client: RelayCatalogClient
  private let languageCodeProvider: @Sendable () -> String

  private var currentLanguageCode: String {
    RelayRequestSigner.normalizedLanguageCode(languageCodeProvider())
  }

  init(
    client: RelayCatalogClient,
    languageCode: String? = nil
  ) {
    self.client = client
    if let languageCode {
      let fixed = RelayRequestSigner.normalizedLanguageCode(languageCode)
      self.languageCodeProvider = { fixed }
    } else {
      self.languageCodeProvider = { L10n.currentLanguage.relayLanguageCode }
    }
  }

  func fetchTrending(
    kind: MediaKind? = nil,
    timeWindow: String = "week",
    page: Int = 1
  ) async throws -> PagedMediaResult {
    let typeSegment = kind?.rawValue ?? "all"
    let window = (timeWindow == "day" || timeWindow == "week") ? timeWindow : "week"
    let dto: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await client.getJSON(
      tmdbPath: "/trending/\(typeSegment)/\(window)",
      queryItems: [
        URLQueryItem(name: "language", value: currentLanguageCode),
        URLQueryItem(name: "page", value: String(max(page, 1))),
      ],
      cacheTTL: 600
    )
    return PagedMediaResult(
      page: dto.page,
      totalPages: dto.totalPages,
      totalResults: dto.totalResults,
      items: dto.results.compactMap { $0.toDomain(defaultKind: kind) }
    )
  }

  func fetchMovieList(category: String, page: Int = 1) async throws -> PagedMediaResult {
    let dto: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await client.getJSON(
      tmdbPath: "/movie/\(category)",
      queryItems: [
        URLQueryItem(name: "language", value: currentLanguageCode),
        URLQueryItem(name: "page", value: String(max(page, 1))),
      ],
      cacheTTL: 900
    )
    return PagedMediaResult(
      page: dto.page,
      totalPages: dto.totalPages,
      totalResults: dto.totalResults,
      items: dto.results.compactMap { $0.toDomain(defaultKind: .movie) }
    )
  }

  func fetchTVList(category: String, page: Int = 1) async throws -> PagedMediaResult {
    let dto: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await client.getJSON(
      tmdbPath: "/tv/\(category)",
      queryItems: [
        URLQueryItem(name: "language", value: currentLanguageCode),
        URLQueryItem(name: "page", value: String(max(page, 1))),
      ],
      cacheTTL: 900
    )
    return PagedMediaResult(
      page: dto.page,
      totalPages: dto.totalPages,
      totalResults: dto.totalResults,
      items: dto.results.compactMap { $0.toDomain(defaultKind: .tv) }
    )
  }

  func discover(_ filter: DiscoverFilter) async throws -> PagedMediaResult {
    var items: [URLQueryItem] = [
      URLQueryItem(name: "language", value: currentLanguageCode),
      URLQueryItem(name: "page", value: String(min(max(filter.page, 1), 500))),
      URLQueryItem(name: "sort_by", value: filter.sortBy),
    ]
    if !filter.genreIDs.isEmpty {
      let sortedGenres = filter.genreIDs.sorted().map(String.init).joined(separator: ",")
      items.append(URLQueryItem(name: "with_genres", value: sortedGenres))
    }
    if let year = filter.year {
      let key = filter.kind == .movie ? "primary_release_year" : "first_air_date_year"
      items.append(URLQueryItem(name: key, value: String(year)))
    }
    if let gte = filter.releaseDateGte, !gte.isEmpty {
      let key = filter.kind == .movie ? "primary_release_date.gte" : "first_air_date.gte"
      items.append(URLQueryItem(name: key, value: gte))
    }
    if let lte = filter.releaseDateLte, !lte.isEmpty {
      let key = filter.kind == .movie ? "primary_release_date.lte" : "first_air_date.lte"
      items.append(URLQueryItem(name: key, value: lte))
    }
    if let origLang = filter.originalLanguage, !origLang.isEmpty {
      items.append(URLQueryItem(name: "with_original_language", value: origLang))
    }
    if !filter.networkIDs.isEmpty {
      let sortedNetworks = filter.networkIDs.sorted().map(String.init).joined(separator: ",")
      items.append(URLQueryItem(name: "with_networks", value: sortedNetworks))
    }
    if let minVote = filter.minVoteAverage, minVote > 0 {
      items.append(URLQueryItem(name: "vote_average.gte", value: String(format: "%.1f", minVote)))
      items.append(URLQueryItem(name: "vote_count.gte", value: "50"))
    }

    let dto: TMDBPagedResponseDTO<TMDBMediaSummaryDTO> = try await client.getJSON(
      tmdbPath: "/discover/\(filter.kind.rawValue)",
      queryItems: items,
      cacheTTL: 600
    )
    return PagedMediaResult(
      page: dto.page,
      totalPages: dto.totalPages,
      totalResults: dto.totalResults,
      items: dto.results.compactMap { $0.toDomain(defaultKind: filter.kind) }
    )
  }

  func fetchDetail(for id: CanonicalMediaID) async throws -> MediaDetail {
    let lang = currentLanguageCode
    let queryItems = [
      URLQueryItem(name: "language", value: lang),
      URLQueryItem(name: "append_to_response", value: "credits,external_ids,images,recommendations,videos"),
      URLQueryItem(name: "include_image_language", value: "\(String(lang.prefix(2))),en,null"),
    ]
    switch id.kind {
    case .movie:
      let dto: TMDBMovieDetailDTO = try await client.getJSON(
        tmdbPath: "/movie/\(id.tmdbID)",
        queryItems: queryItems,
        cacheTTL: 1800
      )
      return dto.toDomain(preferredLanguage: lang)
    case .tv:
      let dto: TMDBTVDetailDTO = try await client.getJSON(
        tmdbPath: "/tv/\(id.tmdbID)",
        queryItems: queryItems,
        cacheTTL: 1800
      )
      return dto.toDomain(preferredLanguage: lang)
    }
  }

  func fetchSeasonDetail(tvID: Int, seasonNumber: Int) async throws -> SeasonDetail {
    let dto: TMDBSeasonDetailDTO = try await client.getJSON(
      tmdbPath: "/tv/\(tvID)/season/\(seasonNumber)",
      queryItems: [URLQueryItem(name: "language", value: currentLanguageCode)],
      cacheTTL: 1800
    )
    return dto.toDomain()
  }

  func fetchCollectionDetail(collectionID: Int) async throws -> CollectionDetail {
    let dto: TMDBCollectionDetailDTO = try await client.getJSON(
      tmdbPath: "/collection/\(collectionID)",
      queryItems: [URLQueryItem(name: "language", value: currentLanguageCode)],
      cacheTTL: 3600
    )
    return dto.toDomain()
  }

  func fetchPersonDetail(personID: Int) async throws -> PersonDetail {
    let dto: TMDBPersonDetailDTO = try await client.getJSON(
      tmdbPath: "/person/\(personID)",
      queryItems: [
        URLQueryItem(name: "language", value: currentLanguageCode),
        URLQueryItem(name: "append_to_response", value: "combined_credits"),
      ],
      cacheTTL: 1800
    )
    return dto.toDomain()
  }

  func fetchGenres(kind: MediaKind) async throws -> [MediaGenre] {
    let dto: TMDBGenreListDTO = try await client.getJSON(
      tmdbPath: "/genre/\(kind.rawValue)/list",
      queryItems: [URLQueryItem(name: "language", value: currentLanguageCode)],
      cacheTTL: 86_400
    )
    return dto.genres.map { $0.toDomain() }
  }

  func search(query: String, page: Int = 1) async throws -> PagedSearchResult {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return PagedSearchResult(page: 1, totalPages: 0, totalResults: 0, media: [], people: [])
    }
    let dto: TMDBPagedResponseDTO<TMDBSearchMultiItemDTO> = try await client.getJSON(
      tmdbPath: "/search/multi",
      queryItems: [
        URLQueryItem(name: "language", value: currentLanguageCode),
        URLQueryItem(name: "page", value: String(max(page, 1))),
        URLQueryItem(name: "query", value: trimmed),
      ],
      cacheTTL: 300
    )
    var seenMedia = Set<String>()
    let media = dto.results
      .compactMap { $0.toMediaSummary() }
      .filter { seenMedia.insert($0.id).inserted }
    var seenPeople = Set<Int>()
    let people = dto.results
      .compactMap { $0.toPersonSummary() }
      .filter { seenPeople.insert($0.id).inserted }

    return PagedSearchResult(
      page: dto.page,
      totalPages: dto.totalPages,
      totalResults: dto.totalResults,
      media: media,
      people: people
    )
  }

  func fetchIMDbRating(imdbID: String) async -> IMDbRating? {
    try? await client.fetchIMDbRating(id: imdbID)
  }

  func fetchIMDbRatings(imdbIDs: [String]) async -> [String: IMDbRating] {
    (try? await client.fetchIMDbRatings(ids: imdbIDs)) ?? [:]
  }
}
