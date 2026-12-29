import Foundation

// MARK: - 宽容弱类型解码辅助（兼容多平台上游 Int / Double / String 混用）

nonisolated struct FlexibleInt: Decodable, Sendable {
  let value: Int

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let intValue = try? container.decode(Int.self) {
      self.value = intValue
    } else if let doubleValue = try? container.decode(Double.self), doubleValue.isFinite {
      self.value = Int(doubleValue.rounded())
    } else if let stringValue = try? container.decode(String.self) {
      let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if let intValue = Int(trimmed) {
        self.value = intValue
      } else if let doubleValue = Double(trimmed), doubleValue.isFinite {
        self.value = Int(doubleValue.rounded())
      } else {
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Cannot decode FlexibleInt from '\(trimmed)'")
      }
    } else {
      throw DecodingError.typeMismatch(Int.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected Int, Double, or numeric String"))
    }
  }
}

nonisolated struct FlexibleInt64: Decodable, Sendable {
  let value: Int64

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let intValue = try? container.decode(Int64.self) {
      self.value = intValue
    } else if let doubleValue = try? container.decode(Double.self), doubleValue.isFinite {
      self.value = Int64(doubleValue.rounded())
    } else if let stringValue = try? container.decode(String.self) {
      let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if let intValue = Int64(trimmed) {
        self.value = intValue
      } else if let doubleValue = Double(trimmed), doubleValue.isFinite {
        self.value = Int64(doubleValue.rounded())
      } else {
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Cannot decode FlexibleInt64 from '\(trimmed)'")
      }
    } else {
      throw DecodingError.typeMismatch(Int64.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected Int64, Double, or numeric String"))
    }
  }
}

nonisolated struct FlexibleDouble: Decodable, Sendable {
  let value: Double

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let doubleValue = try? container.decode(Double.self), doubleValue.isFinite {
      self.value = doubleValue
    } else if let intValue = try? container.decode(Int.self) {
      self.value = Double(intValue)
    } else if let stringValue = try? container.decode(String.self) {
      let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if let doubleValue = Double(trimmed), doubleValue.isFinite {
        self.value = doubleValue
      } else {
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Cannot decode FlexibleDouble from '\(trimmed)'")
      }
    } else {
      throw DecodingError.typeMismatch(Double.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected Double, Int, or numeric String"))
    }
  }
}

nonisolated struct FlexibleString: Decodable, Sendable {
  let value: String

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let stringValue = try? container.decode(String.self) {
      self.value = stringValue
    } else if let intValue = try? container.decode(Int.self) {
      self.value = String(intValue)
    } else if let doubleValue = try? container.decode(Double.self), doubleValue.isFinite {
      self.value = doubleValue.rounded() == doubleValue ? String(Int64(doubleValue)) : String(doubleValue)
    } else {
      throw DecodingError.typeMismatch(String.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected String, Int, or Double"))
    }
  }
}

// MARK: - danmu_api JSON DTOs（仅在 Kinelum/Danmaku/ 内部使用）

nonisolated struct DanmuSearchAnimeResponseDTO: Decodable, Sendable {
  let errorCode: FlexibleInt?
  let success: Bool?
  let errorMessage: String?
  let animes: [DanmuAnimeSummaryDTO]?
}

nonisolated struct DanmuAnimeSummaryDTO: Decodable, Sendable {
  let animeId: FlexibleInt?
  let animeTitle: FlexibleString?
  let typeDescription: String?
  let imageUrl: String?
  let startDate: String?
  let episodeCount: FlexibleInt?
  let source: String?
}

nonisolated struct DanmuBangumiResponseDTO: Decodable, Sendable {
  let errorCode: FlexibleInt?
  let success: Bool?
  let errorMessage: String?
  let bangumi: DanmuBangumiDetailDTO?
}

nonisolated struct DanmuBangumiDetailDTO: Decodable, Sendable {
  let animeId: FlexibleInt?
  let animeTitle: FlexibleString?
  let typeDescription: String?
  let source: String?
  let episodes: [DanmuEpisodeDTO]?
}

nonisolated struct DanmuEpisodeDTO: Decodable, Sendable {
  let seasonId: FlexibleString?
  let episodeId: FlexibleInt?
  let episodeTitle: FlexibleString?
  /// 线上实测通常为字符串（如 "1"），但也兼容整数
  let episodeNumber: FlexibleString?
}

nonisolated struct DanmuMatchRequestDTO: Encodable, Sendable {
  let fileName: String
  let fileHash: String
  let fileSize: Int64
  let videoDuration: Int
  let matchMode: String
}

nonisolated struct DanmuMatchResponseDTO: Decodable, Sendable {
  let errorCode: FlexibleInt?
  let success: Bool?
  let errorMessage: String?
  let isMatched: Bool?
  let matches: [DanmuMatchItemDTO]?
}

nonisolated struct DanmuMatchItemDTO: Decodable, Sendable {
  let episodeId: FlexibleInt?
  let animeId: FlexibleInt?
  let animeTitle: FlexibleString?
  let episodeTitle: FlexibleString?
  let type: String?
  let typeDescription: String?
  let shift: FlexibleDouble?
}

/// 兼容 `comment/{id}`（无外壳）与 `comment?url=`（带外壳）两种响应结构；
/// 实测优酷源 `videoDuration` 可返回浮点（如 `1559.97`）。
nonisolated struct DanmuCommentsResponseDTO: Decodable, Sendable {
  let errorCode: FlexibleInt?
  let success: Bool?
  let errorMessage: String?
  let videoDuration: FlexibleDouble?
  let count: FlexibleInt?
  let comments: [DanmuRawCommentDTO]?
}

nonisolated struct DanmuRawCommentDTO: Decodable, Sendable {
  let cid: FlexibleInt64?
  let p: String?
  let m: String?
  /// 线上实测同时存在 Int 与 Float，宽容兼容 String
  let t: FlexibleDouble?
}
