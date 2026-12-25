import Foundation
import OlyPlaybackCore
import OlyPlaybackModel

extension PlaybackError {
  nonisolated var localizedMessage: String {
    switch self {
    case .fileNotFound:
      L10n.t("Video file not found.")
    case .permissionDenied:
      L10n.t("Permission denied when accessing this media.")
    case let .unsupportedFormat(detail):
      L10n.format("Unsupported media format: %@", detail)
    case let .networkFailure(detail):
      L10n.format("Network connection failed: %@", detail)
    case let .decodeFailure(detail):
      L10n.format("Video decoding failed: %@", detail)
    }
  }
}

extension SubtitleParserError {
  nonisolated var localizedMessage: String {
    switch self {
    case .unreadableFile:
      L10n.t("Unable to read the subtitle file.")
    case .invalidEncoding:
      L10n.t("Unsupported subtitle file encoding.")
    case .emptyOrInvalidContent:
      L10n.t("The subtitle file is empty or invalid.")
    }
  }
}
