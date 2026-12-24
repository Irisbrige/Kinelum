import Foundation

/// 海报/剧照白名单尺寸（严格与 OlyTheaterRelay 对齐，禁用 original 原图）
nonisolated enum CatalogImageSize: String, Codable, Sendable {
  case w185
  case w342
  case w500
  case w780
  case w1280
}

nonisolated struct MediaGenre: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
}

nonisolated struct MediaSummary: Identifiable, Hashable, Codable, Sendable {
  var id: String { canonicalID.storageKey }
  let canonicalID: CanonicalMediaID
  let title: String
  let originalTitle: String?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let releaseDate: String?
  let voteAverage: Double?
  let genreIDs: [Int]

  var releaseYear: Int? {
    guard let releaseDate, releaseDate.count >= 4 else { return nil }
    return Int(releaseDate.prefix(4))
  }
}

nonisolated struct CastMember: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
  let character: String?
  let profilePath: String?
}

nonisolated struct SeasonSummary: Identifiable, Hashable, Codable, Sendable {
  var id: Int { seasonNumber }
  let seasonNumber: Int
  let name: String
  let overview: String?
  let posterPath: String?
  let airDate: String?
  let episodeCount: Int
}

nonisolated struct EpisodeDetail: Identifiable, Hashable, Codable, Sendable {
  var id: String { "\(seasonNumber)-\(episodeNumber)" }
  let seasonNumber: Int
  let episodeNumber: Int
  let name: String
  let overview: String?
  let stillPath: String?
  let airDate: String?
  let runtimeMinutes: Int?
  let voteAverage: Double?
}

nonisolated struct SeasonDetail: Identifiable, Hashable, Codable, Sendable {
  var id: Int { seasonNumber }
  let seasonNumber: Int
  let name: String
  let overview: String?
  let posterPath: String?
  let episodes: [EpisodeDetail]
}

nonisolated struct MediaDetail: Identifiable, Hashable, Codable, Sendable {
  var id: String { canonicalID.storageKey }
  let canonicalID: CanonicalMediaID
  let imdbID: String?
  let title: String
  let originalTitle: String?
  let tagline: String?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let logoPath: String?
  let releaseDate: String?
  let runtimeMinutes: Int?
  let voteAverage: Double?
  let status: String?
  let genres: [MediaGenre]
  let cast: [CastMember]
  let seasons: [SeasonSummary]
  let recommendations: [MediaSummary]

  var releaseYear: Int? {
    guard let releaseDate, releaseDate.count >= 4 else { return nil }
    return Int(releaseDate.prefix(4))
  }

  var lookupContext: MediaLookupContext {
    MediaLookupContext(
      canonicalID: canonicalID,
      imdbID: imdbID,
      title: title,
      originalTitle: originalTitle,
      releaseYear: releaseYear
    )
  }
}

nonisolated struct PersonDetail: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
  let biography: String?
  let birthday: String?
  let placeOfBirth: String?
  let profilePath: String?
  let credits: [MediaSummary]
}

nonisolated struct DiscoverFilter: Hashable, Sendable {
  var kind: MediaKind
  var sortBy: String
  var genreIDs: [Int]
  var year: Int?
  var minVoteAverage: Double?
  var page: Int

  init(
    kind: MediaKind,
    sortBy: String = "popularity.desc",
    genreIDs: [Int] = [],
    year: Int? = nil,
    minVoteAverage: Double? = nil,
    page: Int = 1
  ) {
    self.kind = kind
    self.sortBy = sortBy
    self.genreIDs = genreIDs
    self.year = year
    self.minVoteAverage = minVoteAverage
    self.page = page
  }
}

nonisolated struct PagedMediaResult: Hashable, Sendable {
  let page: Int
  let totalPages: Int
  let totalResults: Int
  let items: [MediaSummary]
}
