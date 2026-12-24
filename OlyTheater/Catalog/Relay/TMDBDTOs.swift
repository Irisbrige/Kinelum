import Foundation

nonisolated struct TMDBPagedResponseDTO<Item: Decodable & Sendable>: Decodable, Sendable {
  let page: Int
  let totalPages: Int
  let totalResults: Int
  let results: [Item]

  private enum CodingKeys: String, CodingKey {
    case page
    case totalPages = "total_pages"
    case totalResults = "total_results"
    case results
  }
}

nonisolated struct TMDBMediaSummaryDTO: Decodable, Sendable {
  let id: Int
  let mediaType: String?
  let title: String?
  let name: String?
  let originalTitle: String?
  let originalName: String?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let releaseDate: String?
  let firstAirDate: String?
  let voteAverage: Double?
  let genreIds: [Int]?

  private enum CodingKeys: String, CodingKey {
    case id
    case mediaType = "media_type"
    case title
    case name
    case originalTitle = "original_title"
    case originalName = "original_name"
    case overview
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
    case releaseDate = "release_date"
    case firstAirDate = "first_air_date"
    case voteAverage = "vote_average"
    case genreIds = "genre_ids"
  }

  func toDomain(defaultKind: MediaKind?) -> MediaSummary? {
    let resolvedKind: MediaKind
    if let mediaType {
      switch mediaType {
      case "movie": resolvedKind = .movie
      case "tv": resolvedKind = .tv
      default: return nil
      }
    } else if let defaultKind {
      resolvedKind = defaultKind
    } else {
      resolvedKind = (title != nil) ? .movie : .tv
    }

    let resolvedTitle = title ?? name ?? originalTitle ?? originalName ?? ""
    guard !resolvedTitle.isEmpty else { return nil }

    return MediaSummary(
      canonicalID: CanonicalMediaID(kind: resolvedKind, tmdbID: id),
      title: resolvedTitle,
      originalTitle: originalTitle ?? originalName,
      overview: overview?.isEmpty == true ? nil : overview,
      posterPath: posterPath,
      backdropPath: backdropPath,
      releaseDate: releaseDate ?? firstAirDate,
      voteAverage: voteAverage,
      genreIDs: genreIds ?? []
    )
  }
}

nonisolated struct TMDBGenreDTO: Decodable, Sendable {
  let id: Int
  let name: String

  func toDomain() -> MediaGenre {
    MediaGenre(id: id, name: name)
  }
}

nonisolated struct TMDBGenreListDTO: Decodable, Sendable {
  let genres: [TMDBGenreDTO]
}

nonisolated struct TMDBCastDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let character: String?
  let profilePath: String?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case character
    case profilePath = "profile_path"
  }

  func toDomain() -> CastMember {
    CastMember(
      id: id,
      name: name,
      character: character?.isEmpty == true ? nil : character,
      profilePath: profilePath
    )
  }
}

nonisolated struct TMDBCreditsDTO: Decodable, Sendable {
  let cast: [TMDBCastDTO]?
}

nonisolated struct TMDBExternalIDsDTO: Decodable, Sendable {
  let imdbId: String?

  private enum CodingKeys: String, CodingKey {
    case imdbId = "imdb_id"
  }
}

nonisolated struct TMDBImageItemDTO: Decodable, Sendable {
  let filePath: String
  let iso6391: String?
  let voteAverage: Double?

  private enum CodingKeys: String, CodingKey {
    case filePath = "file_path"
    case iso6391 = "iso_639_1"
    case voteAverage = "vote_average"
  }
}

nonisolated struct TMDBImagesDTO: Decodable, Sendable {
  let logos: [TMDBImageItemDTO]?
}

nonisolated struct TMDBSeasonSummaryDTO: Decodable, Sendable {
  let seasonNumber: Int
  let name: String
  let overview: String?
  let posterPath: String?
  let airDate: String?
  let episodeCount: Int?

  private enum CodingKeys: String, CodingKey {
    case seasonNumber = "season_number"
    case name
    case overview
    case posterPath = "poster_path"
    case airDate = "air_date"
    case episodeCount = "episode_count"
  }

  func toDomain() -> SeasonSummary {
    SeasonSummary(
      seasonNumber: seasonNumber,
      name: name,
      overview: overview?.isEmpty == true ? nil : overview,
      posterPath: posterPath,
      airDate: airDate,
      episodeCount: episodeCount ?? 0
    )
  }
}

nonisolated struct TMDBMovieDetailDTO: Decodable, Sendable {
  let id: Int
  let imdbId: String?
  let title: String
  let originalTitle: String?
  let tagline: String?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let releaseDate: String?
  let runtime: Int?
  let voteAverage: Double?
  let status: String?
  let genres: [TMDBGenreDTO]?
  let credits: TMDBCreditsDTO?
  let externalIds: TMDBExternalIDsDTO?
  let images: TMDBImagesDTO?
  let recommendations: TMDBPagedResponseDTO<TMDBMediaSummaryDTO>?

  private enum CodingKeys: String, CodingKey {
    case id
    case imdbId = "imdb_id"
    case title
    case originalTitle = "original_title"
    case tagline
    case overview
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
    case releaseDate = "release_date"
    case runtime
    case voteAverage = "vote_average"
    case status
    case genres
    case credits
    case externalIds = "external_ids"
    case images
    case recommendations
  }

  func toDomain(preferredLanguage: String) -> MediaDetail {
    MediaDetail(
      canonicalID: CanonicalMediaID(kind: .movie, tmdbID: id),
      imdbID: externalIds?.imdbId ?? imdbId,
      title: title,
      originalTitle: originalTitle,
      tagline: tagline?.isEmpty == true ? nil : tagline,
      overview: overview?.isEmpty == true ? nil : overview,
      posterPath: posterPath,
      backdropPath: backdropPath,
      logoPath: Self.selectLogoPath(from: images?.logos, preferredLanguage: preferredLanguage),
      releaseDate: releaseDate,
      runtimeMinutes: runtime,
      voteAverage: voteAverage,
      status: status,
      genres: (genres ?? []).map { $0.toDomain() },
      cast: Array((credits?.cast ?? []).prefix(20)).map { $0.toDomain() },
      seasons: [],
      recommendations: (recommendations?.results ?? []).compactMap { $0.toDomain(defaultKind: .movie) }
    )
  }

  static func selectLogoPath(from logos: [TMDBImageItemDTO]?, preferredLanguage: String) -> String? {
    guard let logos, !logos.isEmpty else { return nil }
    let shortLang = String(preferredLanguage.prefix(2)).lowercased()
    if let match = logos.first(where: { $0.iso6391?.lowercased() == shortLang }) {
      return match.filePath
    }
    if let english = logos.first(where: { $0.iso6391?.lowercased() == "en" }) {
      return english.filePath
    }
    return logos.first?.filePath
  }
}

nonisolated struct TMDBTVDetailDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let originalName: String?
  let tagline: String?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let firstAirDate: String?
  let episodeRunTime: [Int]?
  let voteAverage: Double?
  let status: String?
  let genres: [TMDBGenreDTO]?
  let credits: TMDBCreditsDTO?
  let externalIds: TMDBExternalIDsDTO?
  let images: TMDBImagesDTO?
  let seasons: [TMDBSeasonSummaryDTO]?
  let recommendations: TMDBPagedResponseDTO<TMDBMediaSummaryDTO>?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case originalName = "original_name"
    case tagline
    case overview
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
    case firstAirDate = "first_air_date"
    case episodeRunTime = "episode_run_time"
    case voteAverage = "vote_average"
    case status
    case genres
    case credits
    case externalIds = "external_ids"
    case images
    case seasons
    case recommendations
  }

  func toDomain(preferredLanguage: String) -> MediaDetail {
    MediaDetail(
      canonicalID: CanonicalMediaID(kind: .tv, tmdbID: id),
      imdbID: externalIds?.imdbId,
      title: name,
      originalTitle: originalName,
      tagline: tagline?.isEmpty == true ? nil : tagline,
      overview: overview?.isEmpty == true ? nil : overview,
      posterPath: posterPath,
      backdropPath: backdropPath,
      logoPath: TMDBMovieDetailDTO.selectLogoPath(from: images?.logos, preferredLanguage: preferredLanguage),
      releaseDate: firstAirDate,
      runtimeMinutes: episodeRunTime?.first,
      voteAverage: voteAverage,
      status: status,
      genres: (genres ?? []).map { $0.toDomain() },
      cast: Array((credits?.cast ?? []).prefix(20)).map { $0.toDomain() },
      seasons: (seasons ?? []).map { $0.toDomain() },
      recommendations: (recommendations?.results ?? []).compactMap { $0.toDomain(defaultKind: .tv) }
    )
  }
}

nonisolated struct TMDBEpisodeDTO: Decodable, Sendable {
  let seasonNumber: Int
  let episodeNumber: Int
  let name: String
  let overview: String?
  let stillPath: String?
  let airDate: String?
  let runtime: Int?
  let voteAverage: Double?

  private enum CodingKeys: String, CodingKey {
    case seasonNumber = "season_number"
    case episodeNumber = "episode_number"
    case name
    case overview
    case stillPath = "still_path"
    case airDate = "air_date"
    case runtime
    case voteAverage = "vote_average"
  }

  func toDomain() -> EpisodeDetail {
    EpisodeDetail(
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      name: name,
      overview: overview?.isEmpty == true ? nil : overview,
      stillPath: stillPath,
      airDate: airDate,
      runtimeMinutes: runtime,
      voteAverage: voteAverage
    )
  }
}

nonisolated struct TMDBSeasonDetailDTO: Decodable, Sendable {
  let seasonNumber: Int
  let name: String
  let overview: String?
  let posterPath: String?
  let episodes: [TMDBEpisodeDTO]?

  private enum CodingKeys: String, CodingKey {
    case seasonNumber = "season_number"
    case name
    case overview
    case posterPath = "poster_path"
    case episodes
  }

  func toDomain() -> SeasonDetail {
    SeasonDetail(
      seasonNumber: seasonNumber,
      name: name,
      overview: overview?.isEmpty == true ? nil : overview,
      posterPath: posterPath,
      episodes: (episodes ?? []).map { $0.toDomain() }
    )
  }
}

nonisolated struct TMDBPersonCreditsDTO: Decodable, Sendable {
  let cast: [TMDBMediaSummaryDTO]?
}

nonisolated struct TMDBPersonDetailDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let biography: String?
  let birthday: String?
  let placeOfBirth: String?
  let profilePath: String?
  let combinedCredits: TMDBPersonCreditsDTO?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case biography
    case birthday
    case placeOfBirth = "place_of_birth"
    case profilePath = "profile_path"
    case combinedCredits = "combined_credits"
  }

  func toDomain() -> PersonDetail {
    var seen = Set<String>()
    let credits = (combinedCredits?.cast ?? [])
      .compactMap { $0.toDomain(defaultKind: nil) }
      .filter { seen.insert($0.id).inserted }

    return PersonDetail(
      id: id,
      name: name,
      biography: biography?.isEmpty == true ? nil : biography,
      birthday: birthday,
      placeOfBirth: placeOfBirth,
      profilePath: profilePath,
      credits: credits
    )
  }
}
