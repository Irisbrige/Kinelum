import SwiftData
import SwiftUI

@main
struct OlyTheaterApp: App {
  private let container: AppContainer

  init() {
    let modelContainer: ModelContainer
    do {
      modelContainer = try PersistenceStore.makeContainer()
    } catch {
      fatalError("Could not initialize OlyTheater ModelContainer: \(error)")
    }
    self.container = AppContainer(modelContainer: modelContainer)
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
        .environment(container)
    }
    .modelContainer(container.modelContainer)

    #if os(macOS)
    Settings {
      SettingsWindowView()
        .environment(container)
    }
    #endif
  }
}
