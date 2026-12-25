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

extension PlaybackDecodingInfo {
  nonisolated var localizedModeLabel: String {
    switch backend {
    case .avFoundation:
      return L10n.t("Native Hardware (AVFoundation)")
    case .directSampleBuffer:
      if isDolbyVisionPassthrough {
        return L10n.t("Hardware Direct Play · Dolby Vision")
      }
      return L10n.t("Hardware Direct Play (VideoToolbox)")
    case .mpv:
      if isHardwareAccelerated {
        let suffix = decoderName?.isEmpty == false ? " · \(decoderName!)" : ""
        return L10n.format("Hardware (libmpv%@)", suffix)
      }
      return L10n.t("Software (libmpv)")
    }
  }
}

extension VideoRotation {
  nonisolated var localizedLabel: String {
    switch self {
    case .degrees0: L10n.t("Rotation 0°")
    case .degrees90: L10n.t("Rotation 90°")
    case .degrees180: L10n.t("Rotation 180°")
    case .degrees270: L10n.t("Rotation 270°")
    }
  }
}
