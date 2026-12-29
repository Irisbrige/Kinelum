import Foundation
import SwiftData

enum PersistenceStore {
  static var schema: Schema {
    Schema([
      MediaSourceRecord.self,
      WatchProgressRecord.self,
      WatchlistRecord.self,
      SourcePlayableIndexRecord.self,
      DanmakuBindingRecord.self,
    ])
  }

  static func makeContainer(inMemory: Bool = false, name: String = "Kinelum") throws -> ModelContainer {
    let configuration = ModelConfiguration(
      name,
      schema: schema,
      isStoredInMemoryOnly: inMemory
    )
    return try ModelContainer(for: schema, configurations: [configuration])
  }
}
