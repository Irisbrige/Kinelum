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

/// 来自 OlyTheaterRelay IMDb 数据集的评分信息
nonisolated struct IMDbRating: Hashable, Codable, Sendable {
  let id: String
  let averageRating: Double
  let numVotes: Int

  var imdbURL: URL? {
    URL(string: "https://www.imdb.com/title/\(id)/")
  }

  var formattedVotes: String {
    if numVotes >= 1_000_000 {
      return String(format: "%.1fM", Double(numVotes) / 1_000_000.0)
    } else if numVotes >= 1_000 {
      let k = Double(numVotes) / 1_000.0
      return k >= 100 ? String(format: "%.0fK", k) : String(format: "%.1fK", k)
    }
    return String(numVotes)
  }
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

nonisolated struct CrewMember: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
  let job: String
  let profilePath: String?
}

nonisolated struct CollectionSummary: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
  let posterPath: String?
  let backdropPath: String?
}

nonisolated struct CollectionDetail: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let parts: [MediaSummary]
}

nonisolated struct MediaVideo: Identifiable, Hashable, Codable, Sendable {
  let id: String
  let name: String
  let site: String
  let key: String
  let type: String
  let isOfficial: Bool

  var watchURL: URL? {
    switch site.lowercased() {
    case "youtube":
      URL(string: "https://www.youtube.com/watch?v=\(key)")
    case "vimeo":
      URL(string: "https://vimeo.com/\(key)")
    default:
      nil
    }
  }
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
  let directorsOrCreators: [CrewMember]
  let collection: CollectionSummary?
  let trailers: [MediaVideo]
  let seasons: [SeasonSummary]
  let recommendations: [MediaSummary]

  init(
    canonicalID: CanonicalMediaID,
    imdbID: String?,
    title: String,
    originalTitle: String?,
    tagline: String?,
    overview: String?,
    posterPath: String?,
    backdropPath: String?,
    logoPath: String?,
    releaseDate: String?,
    runtimeMinutes: Int?,
    voteAverage: Double?,
    status: String?,
    genres: [MediaGenre],
    cast: [CastMember],
    directorsOrCreators: [CrewMember] = [],
    collection: CollectionSummary? = nil,
    trailers: [MediaVideo] = [],
    seasons: [SeasonSummary],
    recommendations: [MediaSummary]
  ) {
    self.canonicalID = canonicalID
    self.imdbID = imdbID
    self.title = title
    self.originalTitle = originalTitle
    self.tagline = tagline
    self.overview = overview
    self.posterPath = posterPath
    self.backdropPath = backdropPath
    self.logoPath = logoPath
    self.releaseDate = releaseDate
    self.runtimeMinutes = runtimeMinutes
    self.voteAverage = voteAverage
    self.status = status
    self.genres = genres
    self.cast = cast
    self.directorsOrCreators = directorsOrCreators
    self.collection = collection
    self.trailers = trailers
    self.seasons = seasons
    self.recommendations = recommendations
  }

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

nonisolated struct PersonSummary: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
  let knownForDepartment: String?
  let profilePath: String?
  let knownForTitles: [String]
}

nonisolated enum PersonCreditCategory: String, CaseIterable, Identifiable, Codable, Sendable {
  case movie
  case tv
  case other

  var id: String { rawValue }
}

nonisolated struct PersonCreditItem: Identifiable, Hashable, Codable, Sendable {
  var id: String { media.id }
  let media: MediaSummary
  let category: PersonCreditCategory
  let voteCount: Int
  let popularity: Double
  let relevanceScore: Double
  let roleOrJob: String?
}

nonisolated enum PersonCreditFilter: String, CaseIterable, Identifiable, Sendable {
  case all
  case movie
  case tv
  case other

  var id: String { rawValue }
}

nonisolated enum PersonCreditSortField: String, CaseIterable, Identifiable, Sendable {
  case relevance
  case releaseDate
  case rating

  var id: String { rawValue }
}

nonisolated enum SortDirection: String, CaseIterable, Sendable {
  case descending
  case ascending

  mutating func toggle() {
    self = (self == .descending) ? .ascending : .descending
  }
}

nonisolated struct PersonDetail: Identifiable, Hashable, Codable, Sendable {
  let id: Int
  let name: String
  let biography: String?
  let birthday: String?
  let placeOfBirth: String?
  let profilePath: String?
  let creditItems: [PersonCreditItem]

  var credits: [MediaSummary] {
    creditItems.map(\.media)
  }

  func filteredAndSortedCredits(
    filter: PersonCreditFilter,
    sortField: PersonCreditSortField,
    direction: SortDirection
  ) -> [PersonCreditItem] {
    let filtered: [PersonCreditItem]
    switch filter {
    case .all:
      filtered = creditItems
    case .movie:
      filtered = creditItems.filter { $0.category == .movie }
    case .tv:
      filtered = creditItems.filter { $0.category == .tv }
    case .other:
      filtered = creditItems.filter { $0.category == .other }
    }

    switch sortField {
    case .relevance:
      return filtered.sorted { lhs, rhs in
        if lhs.relevanceScore != rhs.relevanceScore {
          return lhs.relevanceScore > rhs.relevanceScore
        }
        return (lhs.media.releaseDate ?? "") > (rhs.media.releaseDate ?? "")
      }

    case .releaseDate:
      return filtered.sorted { lhs, rhs in
        let lDate = lhs.media.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rDate = rhs.media.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if lDate.isEmpty != rDate.isEmpty {
          return !lDate.isEmpty
        }
        if lDate != rDate {
          return direction == .descending ? (lDate > rDate) : (lDate < rDate)
        }
        return lhs.relevanceScore > rhs.relevanceScore
      }

    case .rating:
      return filtered.sorted { lhs, rhs in
        let lRating = (lhs.media.voteAverage ?? 0) > 0 ? (lhs.media.voteAverage ?? 0) : nil
        let rRating = (rhs.media.voteAverage ?? 0) > 0 ? (rhs.media.voteAverage ?? 0) : nil
        if (lRating == nil) != (rRating == nil) {
          return lRating != nil
        }
        if let lRating, let rRating, abs(lRating - rRating) > 0.001 {
          return direction == .descending ? (lRating > rRating) : (lRating < rRating)
        }
        if lhs.voteCount != rhs.voteCount {
          return lhs.voteCount > rhs.voteCount
        }
        return lhs.relevanceScore > rhs.relevanceScore
      }
    }
  }
}

nonisolated struct PagedSearchResult: Hashable, Sendable {
  let page: Int
  let totalPages: Int
  let totalResults: Int
  let media: [MediaSummary]
  let people: [PersonSummary]

  var isEmpty: Bool {
    media.isEmpty && people.isEmpty
  }

  var totalMatchCount: Int {
    media.count + people.count
  }
}

nonisolated struct DiscoverFilter: Hashable, Sendable {
  var kind: MediaKind
  var sortBy: String
  var genreIDs: [Int]
  var year: Int?
  var releaseDateGte: String?
  var releaseDateLte: String?
  var originalLanguage: String?
  var networkIDs: [Int]
  var minVoteAverage: Double?
  var page: Int

  init(
    kind: MediaKind,
    sortBy: String = "popularity.desc",
    genreIDs: [Int] = [],
    year: Int? = nil,
    releaseDateGte: String? = nil,
    releaseDateLte: String? = nil,
    originalLanguage: String? = nil,
    networkIDs: [Int] = [],
    minVoteAverage: Double? = nil,
    page: Int = 1
  ) {
    self.kind = kind
    self.sortBy = sortBy
    self.genreIDs = genreIDs
    self.year = year
    self.releaseDateGte = releaseDateGte
    self.releaseDateLte = releaseDateLte
    self.originalLanguage = originalLanguage
    self.networkIDs = networkIDs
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
