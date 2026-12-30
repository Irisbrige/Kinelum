import Foundation

/// Drivemby 协议专属错误分类（映射结构化 `{error:{code,message}}`、权益/试用限额、SMB 限制与 401 过期）
nonisolated enum DrivembyError: Error, LocalizedError, Equatable, Sendable, MediaSourceAuthClassifiable {
  case invalidURL
  case unauthorized
  case missingUserID
  case unsupportedSMBSource
  case subscriptionOrTrialLimit(String)
  case driveReauthRequired(String)
  case rateLimited(retryAfterSeconds: Int?, message: String)
  case upstreamDriveFailure(String)
  case serverFailure(statusCode: Int, code: String?, message: String)
  case networkFailure(String)

  var isAuthenticationExpired: Bool {
    self == .unauthorized
  }

  var errorDescription: String? {
    switch self {
    case .invalidURL:
      L10n.t("Invalid Drivemby server URL.")
    case .unauthorized:
      L10n.t("Drivemby authentication failed or connection password expired (401).")
    case .missingUserID:
      L10n.t("Missing Drivemby user ID. Please sign in again.")
    case .unsupportedSMBSource:
      L10n.t("NAS SMB sources from Drivemby are not supported for direct playback yet.")
    case let .subscriptionOrTrialLimit(message):
      message.isEmpty ? L10n.t("Drivemby membership or trial playback limit reached.") : message
    case let .driveReauthRequired(message):
      message.isEmpty ? L10n.t("Cloud drive authorization expired on Drivemby. Please re-authorize it in the Drivemby console.") : message
    case let .rateLimited(retryAfter, message):
      if let retryAfter, retryAfter > 0 {
        L10n.format("Drivemby rate limit reached. Try again in %llds.", retryAfter)
      } else {
        message.isEmpty ? L10n.t("Drivemby rate limit reached. Please try again later.") : message
      }
    case let .upstreamDriveFailure(message):
      message.isEmpty ? L10n.t("No playable cloud drive source available from Drivemby.") : message
    case let .serverFailure(statusCode, code, message):
      if let code, !code.isEmpty {
        "Drivemby HTTP \(statusCode) (\(code)): \(message)"
      } else {
        "Drivemby HTTP \(statusCode): \(message)"
      }
    case let .networkFailure(detail):
      detail
    }
  }

  static func map(_ error: any Error) -> DrivembyError {
    if let mapped = error as? DrivembyError {
      return mapped
    }
    guard let apiError = error as? EmbyAPIError else {
      return .networkFailure(error.localizedDescription)
    }
    switch apiError {
    case .invalidURL:
      return .invalidURL
    case .missingUserID:
      return .missingUserID
    case .unauthorized:
      return .unauthorized
    case let .structuredFailure(statusCode, code, message, retryAfter):
      let normalizedCode = code?.lowercased() ?? ""
      if statusCode == 401 {
        return .unauthorized
      }
      if statusCode == 403 {
        return .subscriptionOrTrialLimit(message)
      }
      if statusCode == 409 {
        if normalizedCode == "smb_source" {
          return .unsupportedSMBSource
        }
        if normalizedCode == "reauth_required" {
          return .driveReauthRequired(message)
        }
      }
      if statusCode == 429 {
        return .rateLimited(retryAfterSeconds: retryAfter, message: message)
      }
      if (502...504).contains(statusCode) {
        return .upstreamDriveFailure(message)
      }
      return .serverFailure(statusCode: statusCode, code: code, message: message)
    case let .httpFailure(statusCode, message):
      if statusCode == 401 {
        return .unauthorized
      }
      if statusCode == 403 {
        return .subscriptionOrTrialLimit(message)
      }
      if statusCode == 429 {
        return .rateLimited(retryAfterSeconds: nil, message: message)
      }
      if (502...504).contains(statusCode) {
        return .upstreamDriveFailure(message)
      }
      return .serverFailure(statusCode: statusCode, code: nil, message: message)
    case let .networkFailure(detail), let .decodingFailure(detail):
      return .networkFailure(detail)
    }
  }
}
