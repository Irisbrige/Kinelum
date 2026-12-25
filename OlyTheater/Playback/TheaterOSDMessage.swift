import Foundation

nonisolated struct TheaterOSDMessage: Identifiable, Equatable, Sendable {
  let id: UUID
  let systemImage: String
  let text: String

  init(id: UUID = UUID(), systemImage: String, text: String) {
    self.id = id
    self.systemImage = systemImage
    self.text = text
  }
}
