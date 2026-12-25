import SwiftUI

struct SourcesManagementView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode

  @State private var sources: [MediaSourceConfig] = []
  @State private var connectionStatuses: [UUID: String] = [:]
  @State private var showingAddSheet = false
  @State private var errorMessage: String?

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    28
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if sources.isEmpty {
            emptyStateCard
          } else {
            CinemaSectionHeader(
              title: L10n.t("Playback Sources"),
              subtitle: L10n.format("%lld of %lld enabled", sources.filter(\.isEnabled).count, sources.count)
            )

            VStack(spacing: 12) {
              ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                sourceCard(source, index: index)
              }
            }

            HStack(spacing: 10) {
              Image(systemName: "lock.shield.fill")
                .foregroundStyle(TheaterTheme.successGreen)
              Text(L10n.t("All server tokens and credentials are encrypted locally inside the app with AES-256-GCM. Enabled sources are queried concurrently and ranked by priority and video quality."))
                .font(.caption)
                .foregroundStyle(TheaterTheme.textSecondary)
            }
            .padding(14)
            .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
          }

          if let errorMessage {
            Text(errorMessage)
              .font(.callout)
              .foregroundStyle(.red)
              .textSelection(.enabled)
              .padding(12)
              .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 20)
      }
    }
    .navigationTitle(L10n.t("Sources"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem {
        Button {
          showingAddSheet = true
        } label: {
          Label(L10n.t("Add Source"), systemImage: "plus")
        }
      }
    }
    .sheet(isPresented: $showingAddSheet) {
      AddEmbySourceSheet(nextPriority: sources.count) {
        reloadSources()
      }
      .preferredColorScheme(appearanceMode.preferredColorScheme)
    }
    .task {
      reloadSources()
    }
    .onChange(of: container.addSourceTrigger) { _, _ in
      showingAddSheet = true
    }
    .onChange(of: container.catalogRefreshRevision) { _, _ in
      reloadSources()
    }
  }

  private var emptyStateCard: some View {
    VStack(spacing: 16) {
      ZStack {
        Circle()
          .fill(theaterAccent.opacity(0.16))
          .frame(width: 72, height: 72)
        Image(systemName: "server.rack")
          .font(.system(size: 30))
          .foregroundStyle(theaterAccent)
      }
      Text(L10n.t("Connect Your Emby Servers"))
        .font(.title3.weight(.bold))
        .foregroundStyle(TheaterTheme.textPrimary)
      Text(L10n.t("Add one or more Emby servers to unlock Direct Play streaming and live multi-source selection across the entire catalog."))
        .font(.callout)
        .foregroundStyle(TheaterTheme.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
      Button {
        showingAddSheet = true
      } label: {
        Label(L10n.t("Add Emby Source"), systemImage: "plus")
      }
      .buttonStyle(CinemaPrimaryButtonStyle())
      .padding(.top, 4)
    }
    .padding(32)
    .frame(maxWidth: .infinity, minHeight: 340)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.9))
  }

  private func sourceCard(_ source: MediaSourceConfig, index: Int) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(source.isEnabled ? theaterAccent.opacity(0.18) : TheaterTheme.surfacePlaceholder)
            .frame(width: 42, height: 42)
          Image(systemName: "server.rack")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(source.isEnabled ? theaterAccent : TheaterTheme.textTertiary)
        }

        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 8) {
            Text(source.displayName)
              .font(.system(size: 15, weight: .bold, design: .rounded))
              .foregroundStyle(TheaterTheme.textPrimary)
            CinemaSpecBadge(text: source.kind.rawValue.uppercased(), tint: theaterAccent)
            CinemaSpecBadge(text: "#\(index + 1)", tint: TheaterTheme.textSecondary)
          }
          Text(source.baseURL.absoluteString)
            .font(.caption)
            .foregroundStyle(TheaterTheme.textTertiary)
            .lineLimit(1)
        }

        Spacer()

        Toggle("", isOn: Binding(
          get: { source.isEnabled },
          set: { enabled in
            Task { await toggleSource(source, isEnabled: enabled) }
          }
        ))
        .labelsHidden()
        .tint(theaterAccent)
      }

      HStack(spacing: 10) {
        if let status = connectionStatuses[source.id] {
          HStack(spacing: 5) {
            Circle()
              .fill(status.hasPrefix("OK") ? TheaterTheme.successGreen : TheaterTheme.hdrAmber)
              .frame(width: 7, height: 7)
            Text(status)
              .font(.caption2.weight(.medium))
              .foregroundStyle(status.hasPrefix("OK") ? TheaterTheme.successGreen : TheaterTheme.hdrAmber)
          }
        } else {
          Text(source.syncWatchProgress ? L10n.t("Progress sync on") : L10n.t("Progress sync off"))
            .font(.caption2)
            .foregroundStyle(TheaterTheme.textTertiary)
        }

        Spacer()

        Button {
          moveSource(at: index, delta: -1)
        } label: {
          Image(systemName: "arrow.up")
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))
        .disabled(index == 0)

        Button {
          moveSource(at: index, delta: 1)
        } label: {
          Image(systemName: "arrow.down")
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))
        .disabled(index >= sources.count - 1)

        Button(L10n.t("Test")) {
          Task { await testSource(source) }
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))

        Button(role: .destructive) {
          deleteSource(source)
        } label: {
          Image(systemName: "trash")
            .foregroundStyle(.red.opacity(0.9))
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))
      }
    }
    .padding(16)
    .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.9))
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
    connectionStatuses[source.id] = L10n.t("Testing...")
    guard let provider = container.sourceRegistry.provider(for: source.kind),
          let secret = try? await container.store.loadSecret(for: source.id)
    else {
      connectionStatuses[source.id] = L10n.t("Failed: Missing credentials")
      return
    }
    do {
      let info = try await provider.testConnection(config: source, secret: secret)
      connectionStatuses[source.id] = "OK · \(info.serverName) · \(info.latencyMs) ms"
    } catch {
      connectionStatuses[source.id] = L10n.format("Failed: %@", error.localizedDescription)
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
