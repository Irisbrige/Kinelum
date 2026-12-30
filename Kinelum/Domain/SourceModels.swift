import Foundation
import KineModel

/// 播放源协议类型（Emby 与 Drivemby 为同级一等公民）
nonisolated enum MediaSourceKind: String, Codable, CaseIterable, Sendable {
  case emby
  case drivemby

  var displayName: String {
    switch self {
    case .emby: "Emby"
    case .drivemby: "Drivemby"
    }
  }

  var defaultServerURLString: String {
    switch self {
    case .emby: "https://"
    case .drivemby: "https://drivemby.com"
    }
  }

  var supportsWatchProgressSync: Bool {
    switch self {
    case .emby: true
    case .drivemby: false
    }
  }

  var supportsAPIKeyAuth: Bool {
    switch self {
    case .emby: true
    case .drivemby: false
    }
  }

  var supportedBrowseSorts: [SourceBrowseSort] {
    switch self {
    case .emby: SourceBrowseSort.allCases
    case .drivemby: [.defaultOrder, .recentlyAdded, .newest, .name]
    }
  }

  var supportsBrowseEraFilter: Bool {
    switch self {
    case .emby: true
    case .drivemby: false
    }
  }

  var supportsBrowseRatingFilter: Bool {
    switch self {
    case .emby: true
    case .drivemby: false
    }
  }
}

/// 协议无关的源查寻/凭据错误
nonisolated enum MediaSourceLookupError: Error, LocalizedError, Equatable, Sendable, MediaSourceAuthClassifiable {
  case missingCredentials

  var isAuthenticationExpired: Bool {
    true
  }

  var errorDescription: String? {
    switch self {
    case .missingCredentials:
      "Missing credentials for this media source. Please sign in again."
    }
  }
}

/// 供不同播放源协议实现认证过期（如 HTTP 401）分类，避免聚合层依赖具体协议错误类型
nonisolated protocol MediaSourceAuthClassifiable: Error {
  var isAuthenticationExpired: Bool { get }
}

/// 播放源非敏感配置（明文存入 SwiftData，不含任何凭据）
nonisolated struct MediaSourceConfig: Identifiable, Hashable, Sendable {
  let id: UUID
  let kind: MediaSourceKind
  let displayName: String
  let baseURL: URL
  let isEnabled: Bool
  /// 数值越小优先级越高（用于多源聚合排序）
  let priority: Int
  let syncWatchProgress: Bool
  let enablePlayableIndex: Bool
  /// 为空表示检索全部媒体库
  let includedLibraryIDs: [String]
  let lastConnectedAt: Date?

  init(
    id: UUID,
    kind: MediaSourceKind,
    displayName: String,
    baseURL: URL,
    isEnabled: Bool,
    priority: Int,
    syncWatchProgress: Bool,
    enablePlayableIndex: Bool,
    includedLibraryIDs: [String],
    lastConnectedAt: Date? = nil
  ) {
    self.id = id
    self.kind = kind
    self.displayName = displayName
    self.baseURL = baseURL
    self.isEnabled = isEnabled
    self.priority = priority
    self.syncWatchProgress = syncWatchProgress
    self.enablePlayableIndex = enablePlayableIndex
    self.includedLibraryIDs = includedLibraryIDs
    self.lastConnectedAt = lastConnectedAt
  }
}

nonisolated struct SourceConnectionInfo: Hashable, Sendable {
  let serverName: String
  let serverVersion: String?
  let userDisplayName: String?
  let latencyMs: Int
}

/// 协议无关的媒体库描述（供白名单勾选与源目录直览使用）
nonisolated struct SourceLibrary: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  let collectionType: String?
  let itemCount: Int?

  /// 是否属于影视/视频类媒体库（默认排除纯音乐、有声书与相册，但仍允许用户手动勾选）
  var isVideoRecommended: Bool {
    guard let type = collectionType?.lowercased(), !type.isEmpty else { return true }
    return !["music", "books", "audiobooks", "photos", "playlists"].contains(type)
  }
}

nonisolated enum SourceBrowseItemKind: String, Hashable, Codable, Sendable {
  case library
  case folder
  case movie
  case series
  case season
  case episode
  case video
}

/// 协议无关的源直览 / 源直搜结果条目（同时支持已刮削 TMDB 影片与未刮削私人视频）
nonisolated struct SourceBrowseItem: Identifiable, Hashable, Sendable {
  let id: String
  let sourceID: UUID
  let sourceName: String
  let sourceKind: MediaSourceKind
  let remoteItemID: String
  let kind: SourceBrowseItemKind
  let title: String
  let subtitle: String?
  let overview: String?
  let year: Int?
  let seasonNumber: Int?
  let episodeNumber: Int?
  let canonicalID: CanonicalMediaID?
  let imageURL: URL?
  let imageHeaders: [String: String]
  let streams: [ResolvedStream]

  var isContainer: Bool {
    switch kind {
    case .library, .folder, .series, .season:
      true
    case .movie, .episode, .video:
      false
    }
  }

  var isPlayable: Bool {
    !streams.isEmpty
  }
}

/// 协议无关的源直览排序方式
nonisolated enum SourceBrowseSort: String, CaseIterable, Identifiable, Hashable, Sendable {
  case defaultOrder
  case recentlyAdded
  case newest
  case topRated
  case name

  var id: String { rawValue }
}

/// 协议无关的源直览观看状态筛选
nonisolated enum SourceBrowseWatchFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
  case all
  case unwatched
  case watched
  case favorite

  var id: String { rawValue }
}

/// 协议无关的源直览年代筛选
nonisolated enum SourceBrowseEraFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
  case all
  case currentYear
  case lastYear
  case decade2020s
  case decade2010s
  case decade2000s
  case decade1990s
  case classic

  var id: String { rawValue }
}

/// 协议无关的源直览评分筛选
nonisolated enum SourceBrowseRatingFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
  case all
  case seven
  case eight
  case eightFive

  var id: String { rawValue }

  var minRating: Double? {
    switch self {
    case .all: nil
    case .seven: 7.0
    case .eight: 8.0
    case .eightFive: 8.5
    }
  }
}

/// 协议无关的源直览筛选与排序条件
nonisolated struct SourceBrowseFilter: Equatable, Hashable, Sendable {
  var sort: SourceBrowseSort = .defaultOrder
  var watchState: SourceBrowseWatchFilter = .all
  var genre: String?
  var era: SourceBrowseEraFilter = .all
  var rating: SourceBrowseRatingFilter = .all

  static let `default` = SourceBrowseFilter()

  var hasActiveFilters: Bool {
    sort != .defaultOrder
      || watchState != .all
      || (genre?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
      || era != .all
      || rating != .all
  }

  /// 是否需要穿透子文件夹递归查询（避免非默认排序或筛选仅作用于顶层目录）
  var requiresRecursive: Bool {
    hasActiveFilters
  }
}

/// 协议无关的源直览分页结果
nonisolated struct SourceBrowsePage: Equatable, Sendable {
  let items: [SourceBrowseItem]
  let startIndex: Int
  let totalCount: Int?
  let hasMore: Bool
}

/// 单个 Emby（或未来协议）解析出的可播线路
nonisolated struct ResolvedStream: Identifiable, Hashable, Sendable {
  let id: String
  let sourceID: UUID
  let sourceName: String
  let sourceKind: MediaSourceKind
  let remoteItemID: String
  let mediaSourceID: String
  let displayLabel: String
  let container: String?
  let width: Int?
  let height: Int?
  let videoCodec: String?
  let hdrFormat: String?
  let audioSummary: String?
  let bitRate: Int64?
  let fileSizeBytes: Int64?
  let latencyMs: Int?
  let fileName: String?
  let originLabel: String?

  init(
    id: String,
    sourceID: UUID,
    sourceName: String,
    sourceKind: MediaSourceKind,
    remoteItemID: String,
    mediaSourceID: String,
    displayLabel: String,
    container: String?,
    width: Int?,
    height: Int?,
    videoCodec: String?,
    hdrFormat: String?,
    audioSummary: String?,
    bitRate: Int64?,
    fileSizeBytes: Int64?,
    latencyMs: Int?,
    fileName: String? = nil,
    originLabel: String? = nil
  ) {
    self.id = id
    self.sourceID = sourceID
    self.sourceName = sourceName
    self.sourceKind = sourceKind
    self.remoteItemID = remoteItemID
    self.mediaSourceID = mediaSourceID
    self.displayLabel = displayLabel
    self.container = container
    self.width = width
    self.height = height
    self.videoCodec = videoCodec
    self.hdrFormat = hdrFormat
    self.audioSummary = audioSummary
    self.bitRate = bitRate
    self.fileSizeBytes = fileSizeBytes
    self.latencyMs = latencyMs
    self.fileName = fileName
    self.originLabel = originLabel
  }

  var resolutionRank: Int {
    let maxSide = max(width ?? 0, height ?? 0)
    if maxSide >= 3840 { return 4 }
    if maxSide >= 2560 { return 3 }
    if maxSide >= 1920 { return 2 }
    if maxSide >= 1280 { return 1 }
    return 0
  }

  var resolutionBadge: String? {
    switch resolutionRank {
    case 4: "4K"
    case 3: "2K"
    case 2: "1080p"
    case 1: "720p"
    default: nil
    }
  }
}

nonisolated struct ExternalSubtitleOption: Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  let languageCode: String?
  let url: URL
  let httpHeaders: [String: String]
  let format: String
  let isLocalFile: Bool

  init(
    id: String,
    title: String,
    languageCode: String?,
    url: URL,
    httpHeaders: [String: String],
    format: String,
    isLocalFile: Bool = false
  ) {
    self.id = id
    self.title = title
    self.languageCode = languageCode
    self.url = url
    self.httpHeaders = httpHeaders
    self.format = format
    self.isLocalFile = isLocalFile
  }
}

/// 可直接交给 KineCore 起播的票据
nonisolated struct PlaybackTicket: Sendable {
  let stream: ResolvedStream
  let playbackSource: PlaybackSource
  let externalSubtitles: [ExternalSubtitleOption]
  let introRange: ClosedRange<TimeInterval>?
  let creditsStart: TimeInterval?
  let playSessionID: String?
}

nonisolated enum PlaybackReportEvent: String, Sendable {
  case started
  case progress
  case paused
  case stopped
}

nonisolated struct PlaybackProgressReport: Sendable {
  let remoteItemID: String
  let mediaSourceID: String
  let playSessionID: String?
  let positionSeconds: TimeInterval
  let durationSeconds: TimeInterval
  let isPaused: Bool
  let event: PlaybackReportEvent
}

nonisolated struct RemoteProgressItem: Hashable, Sendable {
  let sourceID: UUID
  let canonicalID: CanonicalMediaID
  let seasonNumber: Int?
  let episodeNumber: Int?
  let positionSeconds: TimeInterval
  let durationSeconds: TimeInterval
  let isWatched: Bool
  let titleSnapshot: String?
  let episodeTitleSnapshot: String?
  let lastPlayedAt: Date

  init(
    sourceID: UUID,
    canonicalID: CanonicalMediaID,
    seasonNumber: Int? = nil,
    episodeNumber: Int? = nil,
    positionSeconds: TimeInterval,
    durationSeconds: TimeInterval,
    isWatched: Bool,
    titleSnapshot: String? = nil,
    episodeTitleSnapshot: String? = nil,
    lastPlayedAt: Date
  ) {
    self.sourceID = sourceID
    self.canonicalID = canonicalID
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.positionSeconds = positionSeconds
    self.durationSeconds = durationSeconds
    self.isWatched = isWatched
    self.titleSnapshot = titleSnapshot
    self.episodeTitleSnapshot = episodeTitleSnapshot
    self.lastPlayedAt = lastPlayedAt
  }
}

nonisolated enum SourceQueryState: Equatable, Sendable {
  case loading
  case found(Int)
  case notFound
  case unauthorized
  case failed(String)
}

nonisolated struct SourceResolutionSnapshot: Equatable, Sendable {
  let streams: [ResolvedStream]
  let sourceStates: [UUID: SourceQueryState]
  let isFinished: Bool
}

nonisolated struct SeasonSourceResolutionSnapshot: Equatable, Sendable {
  let streamsByEpisode: [Int: [ResolvedStream]]
  let sourceStates: [UUID: SourceQueryState]
  let isFinished: Bool
}

nonisolated struct DirectSourceSearchSnapshot: Equatable, Sendable {
  let items: [SourceBrowseItem]
  let sourceStates: [UUID: SourceQueryState]
  let isFinished: Bool
}
