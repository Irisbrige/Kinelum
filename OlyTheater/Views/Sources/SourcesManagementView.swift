import SwiftUI

struct SourcesManagementView: View {
  @Environment(AppContainer.self) private var container

  @State private var sources: [MediaSourceConfig] = []
  @State private var connectionStatuses: [UUID: String] = [:]
  @State private var showingAddSheet = false
  @State private var errorMessage: String?

  var body: some View {
    Group {
      if sources.isEmpty {
        ContentUnavailableView {
          Label("No Playback Sources", systemImage: "server.rack")
        } description: {
          Text("Add one or more Emby servers to aggregate playable streams across movies and TV shows. Credentials are encrypted with AES-256-GCM inside the app.")
        } actions: {
          Button("Add Emby Source") {
            showingAddSheet = true
          }
          .buttonStyle(.borderedProminent)
        }
      } else {
        List {
          Section {
            ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
              sourceRow(source, index: index)
            }
          } header: {
            Text("Configured Sources (Ordered by Priority)")
          } footer: {
            Text("When multiple sources have the same movie or episode, OlyTheater resolves all enabled sources concurrently and ranks them by priority and video quality.")
          }

          if let errorMessage {
            Section("Error") {
              Text(errorMessage)
                .foregroundStyle(.red)
                .textSelection(.enabled)
            }
          }
        }
      }
    }
    .navigationTitle("Sources")
    .toolbar {
      ToolbarItem {
        Button {
          showingAddSheet = true
        } label: {
          Label("Add Source", systemImage: "plus")
        }
      }
    }
    .sheet(isPresented: $showingAddSheet) {
      AddEmbySourceSheet(nextPriority: sources.count) {
        reloadSources()
      }
    }
    .task {
      reloadSources()
    }
  }

  private func sourceRow(_ source: MediaSourceConfig, index: Int) -> some View {
    HStack(spacing: 14) {
      Image(systemName: "server.rack")
        .font(.title3)
        .foregroundStyle(source.isEnabled ? Color.accentColor : Color.secondary)

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(source.displayName)
            .font(.headline)
          Text(source.kind.rawValue.uppercased())
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.16), in: Capsule())
          Text("#\(index + 1)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }

        Text(source.baseURL.absoluteString)
          .font(.caption)
          .foregroundStyle(.secondary)

        if let status = connectionStatuses[source.id] {
          Text(status)
            .font(.caption2)
            .foregroundStyle(status.hasPrefix("OK") ? .green : .orange)
        }
      }

      Spacer()

      HStack(spacing: 8) {
        Button {
          moveSource(at: index, delta: -1)
        } label: {
          Image(systemName: "arrow.up")
        }
        .buttonStyle(.borderless)
        .disabled(index == 0)

        Button {
          moveSource(at: index, delta: 1)
        } label: {
          Image(systemName: "arrow.down")
        }
        .buttonStyle(.borderless)
        .disabled(index >= sources.count - 1)

        Button("Test") {
          Task { await testSource(source) }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)

        Toggle("", isOn: Binding(
          get: { source.isEnabled },
          set: { enabled in
            Task { await toggleSource(source, isEnabled: enabled) }
          }
        ))
        .labelsHidden()

        Button(role: .destructive) {
          deleteSource(source)
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
      }
    }
    .padding(.vertical, 4)
  }

  private func reloadSources() {
    do {
      sources = try container.store.fetchSources()
      errorMessage = nil
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func toggleSource(_ source: MediaSourceConfig, isEnabled: Bool) async {
    guard let secret = try? await container.store.loadSecret(for: source.id) else { return }
    let updated = MediaSourceConfig(
      id: source.id,
      kind: source.kind,
      displayName: source.displayName,
      baseURL: source.baseURL,
      isEnabled: isEnabled,
      priority: source.priority,
      syncWatchProgress: source.syncWatchProgress,
      enablePlayableIndex: source.enablePlayableIndex,
      includedLibraryIDs: source.includedLibraryIDs
    )
    do {
      try await container.store.saveSource(config: updated, secret: secret)
      reloadSources()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func moveSource(at index: Int, delta: Int) {
    let target = index + delta
    guard sources.indices.contains(index), sources.indices.contains(target) else { return }
    var reordered = sources
    reordered.swapAt(index, target)
    Task {
      for (newPriority, item) in reordered.enumerated() {
        guard let secret = try? await container.store.loadSecret(for: item.id) else { continue }
        let updated = MediaSourceConfig(
          id: item.id,
          kind: item.kind,
          displayName: item.displayName,
          baseURL: item.baseURL,
          isEnabled: item.isEnabled,
          priority: newPriority,
          syncWatchProgress: item.syncWatchProgress,
          enablePlayableIndex: item.enablePlayableIndex,
          includedLibraryIDs: item.includedLibraryIDs
        )
        _ = try? await container.store.saveSource(config: updated, secret: secret)
      }
      reloadSources()
    }
  }

  private func testSource(_ source: MediaSourceConfig) async {
    connectionStatuses[source.id] = "Testing..."
    guard let provider = container.sourceRegistry.provider(for: source.kind),
          let secret = try? await container.store.loadSecret(for: source.id)
    else {
      connectionStatuses[source.id] = "Failed: Missing credentials"
      return
    }
    do {
      let info = try await provider.testConnection(config: source, secret: secret)
      connectionStatuses[source.id] = "OK · \(info.serverName) · \(info.latencyMs) ms"
    } catch {
      connectionStatuses[source.id] = "Failed: \(error.localizedDescription)"
    }
  }

  private func deleteSource(_ source: MediaSourceConfig) {
    do {
      try container.store.deleteSource(id: source.id)
      connectionStatuses.removeValue(forKey: source.id)
      reloadSources()
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
