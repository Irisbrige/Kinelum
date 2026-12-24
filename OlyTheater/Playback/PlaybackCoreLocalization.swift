import Foundation
import OlyPlaybackCore
import OlyPlaybackModel

extension PlaybackError {
  nonisolated var localizedMessage: String {
    switch self {
    case .fileNotFound:
      String(localized: "Video file not found.")
    case .permissionDenied:
      String(localized: "Permission denied when accessing this media.")
    case let .unsupportedFormat(detail):
      String(localized: "Unsupported media format: \(detail)")
    case let .networkFailure(detail):
      String(localized: "Network connection failed: \(detail)")
    case let .decodeFailure(detail):
      String(localized: "Video decoding failed: \(detail)")
    }
  }
}

extension SubtitleParserError {
  nonisolated var localizedMessage: String {
    switch self {
    case .unreadableFile:
      String(localized: "Unable to read the subtitle file.")
    case .invalidEncoding:
      String(localized: "Unsupported subtitle file encoding.")
    case .emptyOrInvalidContent:
      String(localized: "The subtitle file is empty or invalid.")
    }
  }
}
