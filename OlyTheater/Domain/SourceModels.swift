import Foundation
import OlyPlaybackModel

/// 播放源协议类型（V1.0 聚焦 Emby，预留后续多协议扩展）
nonisolated enum MediaSourceKind: String, Codable, CaseIterable, Sendable {
  case emby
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
}

nonisolated struct SourceConnectionInfo: Hashable, Sendable {
  let serverName: String
  let serverVersion: String?
  let userDisplayName: String?
  let latencyMs: Int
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

/// 可直接交给 OlyPlaybackCore 起播的票据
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
  case failed(String)
}

nonisolated struct SourceResolutionSnapshot: Equatable, Sendable {
  let streams: [ResolvedStream]
  let sourceStates: [UUID: SourceQueryState]
  let isFinished: Bool
}
