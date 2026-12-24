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
        .preferredColorScheme(.dark)
    }
    .modelContainer(container.modelContainer)
    #if os(macOS)
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1260, height: 820)
    #endif

    #if os(macOS)
    WindowGroup("Player", id: "theater-player", for: UUID.self) { $requestID in
      if let requestID, let launchRequest = container.playbackRequest(for: requestID) {
        TheaterPlayerView(launchRequest: launchRequest, container: container)
          .environment(container)
          .preferredColorScheme(.dark)
          .onDisappear {
            container.releasePlaybackRequest(id: requestID)
          }
      } else {
        ZStack {
          Color.black.ignoresSafeArea()
          Text("No Active Playback")
            .foregroundStyle(.white.opacity(0.6))
        }
        .frame(minWidth: 640, minHeight: 360)
      }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1180, height: 664)

    Settings {
      SettingsWindowView()
        .environment(container)
        .preferredColorScheme(.dark)
    }
    #endif
  }
}
