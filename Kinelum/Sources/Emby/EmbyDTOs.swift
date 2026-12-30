import Foundation

nonisolated struct EmbySystemInfoDTO: Decodable, Sendable {
  let serverName: String?
  let productName: String?
  let version: String?
  let id: String?

  private enum CodingKeys: String, CodingKey {
    case serverName = "ServerName"
    case productName = "ProductName"
    case version = "Version"
    case id = "Id"
  }
}

nonisolated struct EmbyServerDomainDTO: Decodable, Equatable, Sendable {
  let name: String
  let url: String
}

nonisolated struct EmbyServerDomainsResponseDTO: Decodable, Sendable {
  let ok: Bool?
  let data: [EmbyServerDomainDTO]?
}

nonisolated struct EmbyStructuredErrorEnvelopeDTO: Decodable, Sendable {
  nonisolated struct Detail: Decodable, Sendable {
    let code: String?
    let message: String?
  }

  let error: Detail?
}

nonisolated struct EmbyUserDTO: Decodable, Sendable {
  let id: String
  let name: String

  private enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
  }
}

nonisolated struct EmbyAuthResponseDTO: Decodable, Sendable {
  let user: EmbyUserDTO
  let accessToken: String

  private enum CodingKeys: String, CodingKey {
    case user = "User"
    case accessToken = "AccessToken"
  }
}

nonisolated struct EmbyItemsResponseDTO: Decodable, Sendable {
  let items: [EmbyItemDTO]
  let totalRecordCount: Int?

  private enum CodingKeys: String, CodingKey {
    case items = "Items"
    case totalRecordCount = "TotalRecordCount"
  }
}

nonisolated struct EmbyItemDTO: Decodable, Sendable {
  let id: String
  let name: String
  let seriesName: String?
  let type: String?
  let collectionType: String?
  let overview: String?
  let isFolder: Bool?
  let childCount: Int?
  let productionYear: Int?
  let indexNumber: Int?
  let parentIndexNumber: Int?
  let seriesId: String?
  let runTimeTicks: Int64?
  let imageTags: [String: String]?
  let providerIds: [String: String]?
  let mediaSources: [EmbyMediaSourceDTO]?
  let userData: EmbyUserDataDTO?
  let chapters: [EmbyChapterDTO]?

  private enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
    case seriesName = "SeriesName"
    case type = "Type"
    case collectionType = "CollectionType"
    case overview = "Overview"
    case isFolder = "IsFolder"
    case childCount = "ChildCount"
    case productionYear = "ProductionYear"
    case indexNumber = "IndexNumber"
    case parentIndexNumber = "ParentIndexNumber"
    case seriesId = "SeriesId"
    case runTimeTicks = "RunTimeTicks"
    case imageTags = "ImageTags"
    case providerIds = "ProviderIds"
    case mediaSources = "MediaSources"
    case userData = "UserData"
    case chapters = "Chapters"
  }
}

nonisolated struct EmbyMediaSourceOriginDTO: Decodable, Equatable, Sendable {
  let drive: String?
  let directory: String?
  let fileName: String?

  private enum CodingKeys: String, CodingKey {
    case drive = "Drive"
    case directory = "Directory"
    case fileName = "FileName"
  }
}

nonisolated struct EmbyMediaSourceDTO: Decodable, Sendable {
  let id: String
  let name: String?
  let path: String?
  let sourceProtocol: String?
  let container: String?
  let size: Int64?
  let bitrate: Int64?
  let directStreamUrl: String?
  let requiredHttpHeaders: [String: String]?
  let supportsDirectPlay: Bool?
  let mediaStreams: [EmbyMediaStreamDTO]?
  let origin: EmbyMediaSourceOriginDTO?

  private enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
    case path = "Path"
    case sourceProtocol = "Protocol"
    case container = "Container"
    case size = "Size"
    case bitrate = "Bitrate"
    case directStreamUrl = "DirectStreamUrl"
    case requiredHttpHeaders = "RequiredHttpHeaders"
    case supportsDirectPlay = "SupportsDirectPlay"
    case mediaStreams = "MediaStreams"
    case origin = "Origin"
  }
}

nonisolated struct EmbyMediaStreamDTO: Decodable, Sendable {
  let index: Int
  let type: String
  let codec: String?
  let displayTitle: String?
  let language: String?
  let width: Int?
  let height: Int?
  let videoRange: String?
  let videoRangeType: String?
  let channels: Int?
  let channelLayout: String?
  let isExternal: Bool?
  let deliveryUrl: String?

  private enum CodingKeys: String, CodingKey {
    case index = "Index"
    case type = "Type"
    case codec = "Codec"
    case displayTitle = "DisplayTitle"
    case language = "Language"
    case width = "Width"
    case height = "Height"
    case videoRange = "VideoRange"
    case videoRangeType = "VideoRangeType"
    case channels = "Channels"
    case channelLayout = "ChannelLayout"
    case isExternal = "IsExternal"
    case deliveryUrl = "DeliveryUrl"
  }
}

nonisolated struct EmbyUserDataDTO: Decodable, Sendable {
  let playbackPositionTicks: Int64?
  let played: Bool?
  let lastPlayedDate: String?

  private enum CodingKeys: String, CodingKey {
    case playbackPositionTicks = "PlaybackPositionTicks"
    case played = "Played"
    case lastPlayedDate = "LastPlayedDate"
  }
}

nonisolated struct EmbyChapterDTO: Decodable, Sendable {
  let startPositionTicks: Int64?
  let name: String?
  let markerType: String?

  private enum CodingKeys: String, CodingKey {
    case startPositionTicks = "StartPositionTicks"
    case name = "Name"
    case markerType = "MarkerType"
  }
}

nonisolated struct EmbyPlaybackInfoResponseDTO: Decodable, Sendable {
  let mediaSources: [EmbyMediaSourceDTO]?
  let playSessionId: String?

  private enum CodingKeys: String, CodingKey {
    case mediaSources = "MediaSources"
    case playSessionId = "PlaySessionId"
  }
}
