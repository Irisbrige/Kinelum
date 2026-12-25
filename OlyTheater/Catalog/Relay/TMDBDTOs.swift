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
  let voteCount: Int?
  let popularity: Double?
  let genreIds: [Int]?
  let character: String?
  let job: String?
  let episodeCount: Int?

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
    case voteCount = "vote_count"
    case popularity
    case genreIds = "genre_ids"
    case character
    case job
    case episodeCount = "episode_count"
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

nonisolated struct TMDBCrewDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let job: String?
  let profilePath: String?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case job
    case profilePath = "profile_path"
  }

  func toDomain() -> CrewMember {
    CrewMember(id: id, name: name, job: job ?? "Crew", profilePath: profilePath)
  }
}

nonisolated struct TMDBCreatorDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let profilePath: String?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case profilePath = "profile_path"
  }

  func toDomain() -> CrewMember {
    CrewMember(id: id, name: name, job: "Creator", profilePath: profilePath)
  }
}

nonisolated struct TMDBCollectionSummaryDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let posterPath: String?
  let backdropPath: String?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
  }

  func toDomain() -> CollectionSummary {
    CollectionSummary(id: id, name: name, posterPath: posterPath, backdropPath: backdropPath)
  }
}

nonisolated struct TMDBCollectionDetailDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let parts: [TMDBMediaSummaryDTO]?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case overview
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
    case parts
  }

  func toDomain() -> CollectionDetail {
    let items = (parts ?? [])
      .compactMap { $0.toDomain(defaultKind: .movie) }
      .sorted { lhs, rhs in
        let l = lhs.releaseDate ?? "9999-99-99"
        let r = rhs.releaseDate ?? "9999-99-99"
        if l != r { return l < r }
        return lhs.title < rhs.title
      }
    return CollectionDetail(
      id: id,
      name: name,
      overview: overview?.isEmpty == true ? nil : overview,
      posterPath: posterPath,
      backdropPath: backdropPath,
      parts: items
    )
  }
}

nonisolated struct TMDBVideoDTO: Decodable, Sendable {
  let id: String
  let name: String
  let site: String
  let key: String
  let type: String
  let official: Bool?

  func toDomain() -> MediaVideo? {
    let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedKey.isEmpty else { return nil }
    let lowerSite = site.lowercased()
    guard lowerSite == "youtube" || lowerSite == "vimeo" else { return nil }
    return MediaVideo(
      id: id,
      name: name,
      site: site,
      key: trimmedKey,
      type: type,
      isOfficial: official ?? false
    )
  }
}

nonisolated struct TMDBVideosDTO: Decodable, Sendable {
  let results: [TMDBVideoDTO]?

  func sortedTrailers() -> [MediaVideo] {
    let all = (results ?? []).compactMap { $0.toDomain() }
    let preferred = all.filter {
      let t = $0.type.lowercased()
      return t == "trailer" || t == "teaser"
    }
    let source = preferred.isEmpty ? all : preferred
    return source.sorted { lhs, rhs in
      let lhsTrailer = lhs.type.lowercased() == "trailer"
      let rhsTrailer = rhs.type.lowercased() == "trailer"
      if lhsTrailer != rhsTrailer { return lhsTrailer }
      if lhs.isOfficial != rhs.isOfficial { return lhs.isOfficial }
      return lhs.name < rhs.name
    }
  }
}

nonisolated struct TMDBCreditsDTO: Decodable, Sendable {
  let cast: [TMDBCastDTO]?
  let crew: [TMDBCrewDTO]?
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
  let videos: TMDBVideosDTO?
  let belongsToCollection: TMDBCollectionSummaryDTO?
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
    case videos
    case belongsToCollection = "belongs_to_collection"
    case recommendations
  }

  func toDomain(preferredLanguage: String) -> MediaDetail {
    var seenDirectorIDs = Set<Int>()
    let directors = (credits?.crew ?? [])
      .filter { $0.job?.caseInsensitiveCompare("Director") == .orderedSame }
      .filter { seenDirectorIDs.insert($0.id).inserted }
      .prefix(4)
      .map { $0.toDomain() }

    return MediaDetail(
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
      directorsOrCreators: Array(directors),
      collection: belongsToCollection?.toDomain(),
      trailers: Array((videos?.sortedTrailers() ?? []).prefix(5)),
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
  let createdBy: [TMDBCreatorDTO]?
  let externalIds: TMDBExternalIDsDTO?
  let images: TMDBImagesDTO?
  let videos: TMDBVideosDTO?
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
    case createdBy = "created_by"
    case externalIds = "external_ids"
    case images
    case videos
    case seasons
    case recommendations
  }

  func toDomain(preferredLanguage: String) -> MediaDetail {
    var seenCreatorIDs = Set<Int>()
    let creators = (createdBy ?? [])
      .filter { seenCreatorIDs.insert($0.id).inserted }
      .prefix(4)
      .map { $0.toDomain() }

    return MediaDetail(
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
      directorsOrCreators: Array(creators),
      collection: nil,
      trailers: Array((videos?.sortedTrailers() ?? []).prefix(5)),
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

nonisolated struct TMDBSearchMultiItemDTO: Decodable, Sendable {
  let id: Int
  let mediaType: String?
  let title: String?
  let name: String?
  let originalTitle: String?
  let originalName: String?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let profilePath: String?
  let releaseDate: String?
  let firstAirDate: String?
  let voteAverage: Double?
  let genreIds: [Int]?
  let knownForDepartment: String?
  let knownFor: [TMDBMediaSummaryDTO]?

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
    case profilePath = "profile_path"
    case releaseDate = "release_date"
    case firstAirDate = "first_air_date"
    case voteAverage = "vote_average"
    case genreIds = "genre_ids"
    case knownForDepartment = "known_for_department"
    case knownFor = "known_for"
  }

  func toMediaSummary() -> MediaSummary? {
    guard mediaType == "movie" || mediaType == "tv" else { return nil }
    let kind: MediaKind = (mediaType == "movie") ? .movie : .tv
    let resolvedTitle = title ?? name ?? originalTitle ?? originalName ?? ""
    guard !resolvedTitle.isEmpty else { return nil }
    return MediaSummary(
      canonicalID: CanonicalMediaID(kind: kind, tmdbID: id),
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

  func toPersonSummary() -> PersonSummary? {
    guard mediaType == "person" else { return nil }
    let resolvedName = name ?? originalName ?? ""
    guard !resolvedName.isEmpty else { return nil }
    let titles = (knownFor ?? [])
      .compactMap { $0.title ?? $0.name ?? $0.originalTitle ?? $0.originalName }
      .filter { !$0.isEmpty }
    return PersonSummary(
      id: id,
      name: resolvedName,
      knownForDepartment: knownForDepartment?.isEmpty == true ? nil : knownForDepartment,
      profilePath: profilePath,
      knownForTitles: Array(titles.prefix(3))
    )
  }
}

nonisolated struct TMDBPersonCreditsDTO: Decodable, Sendable {
  let cast: [TMDBMediaSummaryDTO]?
  let crew: [TMDBMediaSummaryDTO]?
}

nonisolated struct TMDBPersonDetailDTO: Decodable, Sendable {
  let id: Int
  let name: String
  let biography: String?
  let birthday: String?
  let placeOfBirth: String?
  let profilePath: String?
  let credits: TMDBPersonCreditsDTO?
  let combinedCredits: TMDBPersonCreditsDTO?

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case biography
    case birthday
    case placeOfBirth = "place_of_birth"
    case profilePath = "profile_path"
    case credits
    case combinedCredits = "combined_credits"
  }

  func toDomain() -> PersonDetail {
    var itemsByID: [String: PersonCreditItem] = [:]

    func classifyCategory(raw: TMDBMediaSummaryDTO, kind: MediaKind) -> (category: PersonCreditCategory, isTalkOrNews: Bool, isSelf: Bool) {
      let genres = Set(raw.genreIds ?? [])
      // TMDB 10767=Talk, 10763=News, 10764=Reality
      let isTalkOrNews = genres.contains(10767) || genres.contains(10763)
      let isReality = genres.contains(10764)
      let role = (raw.character ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let isSelf = role == "self"
        || role.hasPrefix("self ")
        || role.hasPrefix("self -")
        || role.hasPrefix("self(")
        || role.hasPrefix("himself")
        || role.hasPrefix("herself")
        || role.contains("archive footage")

      if isTalkOrNews || isReality || isSelf {
        return (.other, isTalkOrNews, isSelf)
      }
      return (kind == .movie ? .movie : .tv, false, false)
    }

    func ingest(_ items: [TMDBMediaSummaryDTO], defaultKind: MediaKind?) {
      for raw in items {
        guard let summary = raw.toDomain(defaultKind: defaultKind) else { continue }
        let (category, isTalkOrNews, isSelfAppearance) = classifyCategory(raw: raw, kind: summary.canonicalID.kind)

        let pop = min(raw.popularity ?? 0, 120.0)
        let votes = max(raw.voteCount ?? 0, 0)
        var score = log10(Double(votes + 1)) * 30.0
          + (pop * 0.4)
          + ((votes >= 50 ? (raw.voteAverage ?? 0) : 0) * 2.5)
          + ((raw.posterPath?.isEmpty == false) ? 20 : 0)

        if summary.canonicalID.kind == .tv, let epCount = raw.episodeCount {
          if epCount >= 5 {
            score += 18
          } else if epCount == 1 {
            score -= 12
          }
        }
        if isTalkOrNews { score -= 120 }
        if isSelfAppearance { score -= 90 }

        let roleOrJob = (raw.character?.isEmpty == false ? raw.character : nil)
          ?? (raw.job?.isEmpty == false ? raw.job : nil)

        let candidate = PersonCreditItem(
          media: summary,
          category: category,
          voteCount: votes,
          popularity: raw.popularity ?? 0,
          relevanceScore: score,
          roleOrJob: roleOrJob
        )

        if let existing = itemsByID[candidate.id] {
          // 若同一作品在 cast/crew 同时出现，优先保留非 other 分类或更高相关性分
          let prefersCandidate: Bool
          if existing.category == .other && candidate.category != .other {
            prefersCandidate = true
          } else if existing.category != .other && candidate.category == .other {
            prefersCandidate = false
          } else {
            prefersCandidate = candidate.relevanceScore > existing.relevanceScore
          }
          if prefersCandidate {
            itemsByID[candidate.id] = candidate
          }
        } else {
          itemsByID[candidate.id] = candidate
        }
      }
    }

    if let combinedCredits {
      ingest(combinedCredits.cast ?? [], defaultKind: nil)
      ingest(combinedCredits.crew ?? [], defaultKind: nil)
    } else if let credits {
      ingest(credits.cast ?? [], defaultKind: .movie)
      ingest(credits.crew ?? [], defaultKind: .movie)
    }

    let sortedItems = itemsByID.values.sorted { lhs, rhs in
      if lhs.relevanceScore != rhs.relevanceScore { return lhs.relevanceScore > rhs.relevanceScore }
      return (lhs.media.releaseDate ?? "") > (rhs.media.releaseDate ?? "")
    }

    return PersonDetail(
      id: id,
      name: name,
      biography: biography?.isEmpty == true ? nil : biography,
      birthday: birthday,
      placeOfBirth: placeOfBirth,
      profilePath: profilePath,
      creditItems: sortedItems
    )
  }
}
