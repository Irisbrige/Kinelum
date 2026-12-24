import SwiftUI

struct SettingsWindowView: View {
  @Environment(AppContainer.self) private var container
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.autoPlayNextEpisode) private var autoPlayNextEpisode = TheaterSettingsDefaults.autoPlayNextEpisode

  @State private var relayHealthStatus: String?
  @State private var isCheckingHealth = false
  @State private var cacheClearedNotice = false

  var body: some View {
    Form {
      Section("Playback") {
        Picker("Skip Step", selection: $skipIntervalSeconds) {
          Text("5 seconds").tag(5.0)
          Text("10 seconds").tag(10.0)
          Text("15 seconds").tag(15.0)
          Text("30 seconds").tag(30.0)
        }
        Toggle("Auto-Play Next Episode (Up Next)", isOn: $autoPlayNextEpisode)
      }

      Section("Catalog Relay") {
        LabeledContent("Endpoint", value: container.relayConfiguration.baseURL.absoluteString)
        LabeledContent("Key ID", value: container.relayConfiguration.signingKeyID)
        LabeledContent("Signing Secret", value: container.relayConfiguration.isConfigured ? "Configured" : "Missing")

        HStack {
          Button("Check Relay Health") {
            Task { await checkRelayHealth() }
          }
          .disabled(isCheckingHealth)

          if let relayHealthStatus {
            Text(relayHealthStatus)
              .font(.caption)
              .foregroundStyle(relayHealthStatus.hasPrefix("OK") ? .green : .red)
              .textSelection(.enabled)
          }
        }
      }

      Section("Cache") {
        HStack {
          Button("Clear Poster Image Cache") {
            Task {
              await container.imageLoader.clearDiskCache()
              cacheClearedNotice = true
            }
          }
          if cacheClearedNotice {
            Text("Cache cleared")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      }

      Section("About") {
        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Settings")
    #if os(macOS)
    .frame(minWidth: 460, minHeight: 340)
    #endif
  }

  private func checkRelayHealth() async {
    isCheckingHealth = true
    relayHealthStatus = "Checking..."
    defer { isCheckingHealth = false }
    let start = Date.now
    do {
      _ = try await container.relayClient.checkHealth()
      let ms = max(Int(Date.now.timeIntervalSince(start) * 1000), 1)
      relayHealthStatus = "OK · \(ms) ms"
    } catch {
      relayHealthStatus = "Failed: \(error.localizedDescription)"
    }
  }
}
