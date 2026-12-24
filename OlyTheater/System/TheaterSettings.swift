import Foundation

nonisolated enum TheaterSettingsKey {
  static let skipIntervalSeconds = "OlyTheater.skipIntervalSeconds"
  static let autoPlayNextEpisode = "OlyTheater.autoPlayNextEpisode"
}

nonisolated enum TheaterSettingsDefaults {
  static let skipIntervalSeconds: Double = 10.0
  static let autoPlayNextEpisode: Bool = true
}
