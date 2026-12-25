import SwiftUI

struct SourcesManagementView: View {
  private enum ConnectionBanner {
    case testing
    case ok(String)
    case unauthorized
    case failed(String)
  }

  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  @AppStorage(TheaterSettingsKey.appearanceMode) private var appearanceModeRaw = TheaterSettingsDefaults.appearanceMode

  var onBrowseSource: ((MediaSourceConfig) -> Void)? = nil

  @State private var sources: [MediaSourceConfig] = []
  @State private var connectionStatuses: [UUID: ConnectionBanner] = [:]
  @State private var editorMode: EmbySourceEditorSheet.Mode?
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
          editorMode = .add(nextPriority: sources.count)
        } label: {
          Label(L10n.t("Add Source"), systemImage: "plus")
        }
      }
    }
    .sheet(item: $editorMode) { mode in
      EmbySourceEditorSheet(mode: mode) {
        if let id = mode.editingConfig?.id {
          connectionStatuses.removeValue(forKey: id)
        }
        reloadSources()
      }
      .preferredColorScheme(appearanceMode.preferredColorScheme)
    }
    .task {
      reloadSources()
    }
    .onChange(of: container.addSourceTrigger) { _, _ in
      editorMode = .add(nextPriority: sources.count)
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
        editorMode = .add(nextPriority: sources.count)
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
    let isIndexing = container.indexingSourceIDs.contains(source.id)
    let indexedCount = container.playableIndexCounts[source.id] ?? 0

    return VStack(alignment: .leading, spacing: 12) {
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
          HStack(spacing: 6) {
            Text(source.displayName)
              .font(.system(size: 15, weight: .bold, design: .rounded))
              .foregroundStyle(TheaterTheme.textPrimary)
            CinemaSpecBadge(text: source.kind.rawValue.uppercased(), tint: theaterAccent)
            CinemaSpecBadge(text: "#\(index + 1)", tint: TheaterTheme.textSecondary)
            if !source.includedLibraryIDs.isEmpty {
              CinemaSpecBadge(
                text: L10n.format("%lld libs", source.includedLibraryIDs.count),
                tint: TheaterTheme.dolbyPurple
              )
            }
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

      // 状态与元信息行
      HStack(spacing: 10) {
        statusIndicator(for: source, isIndexing: isIndexing, indexedCount: indexedCount)
        Spacer()
      }

      // 操作按钮栏
      HStack(spacing: 8) {
        if let onBrowseSource {
          Button {
            onBrowseSource(source)
          } label: {
            Label(L10n.t("Browse"), systemImage: "folder")
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
          .disabled(!source.isEnabled)
        }

        Button {
          editorMode = .edit(source, focusReauth: false)
        } label: {
          Label(L10n.t("Edit"), systemImage: "slider.horizontal.3")
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))

        if source.enablePlayableIndex {
          Button {
            Task { await syncIndex(for: source) }
          } label: {
            if isIndexing {
              ProgressView().controlSize(.mini)
            } else {
              Label(L10n.t("Sync Index"), systemImage: "arrow.triangle.2.circlepath")
            }
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
          .disabled(isIndexing || !source.isEnabled)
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

  @ViewBuilder
  private func statusIndicator(for source: MediaSourceConfig, isIndexing: Bool, indexedCount: Int) -> some View {
    if isIndexing {
      HStack(spacing: 6) {
        ProgressView().controlSize(.mini)
        Text(L10n.t("Indexing playable titles..."))
          .font(.caption2.weight(.medium))
          .foregroundStyle(theaterAccent)
      }
    } else if let status = connectionStatuses[source.id] {
      switch status {
      case .testing:
        HStack(spacing: 5) {
          ProgressView().controlSize(.mini)
          Text(L10n.t("Testing..."))
            .font(.caption2.weight(.medium))
            .foregroundStyle(TheaterTheme.textSecondary)
        }
      case let .ok(text):
        HStack(spacing: 5) {
          Circle().fill(TheaterTheme.successGreen).frame(width: 7, height: 7)
          Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(TheaterTheme.successGreen)
        }
      case .unauthorized:
        HStack(spacing: 8) {
          HStack(spacing: 5) {
            Circle().fill(Color.red).frame(width: 7, height: 7)
            Text(L10n.t("Authentication expired (401)"))
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.red)
          }
          Button(L10n.t("Re-Login")) {
            editorMode = .edit(source, focusReauth: true)
          }
          .font(.caption2.weight(.bold))
          .buttonStyle(.borderedProminent)
          .controlSize(.mini)
        }
      case let .failed(message):
        HStack(spacing: 5) {
          Circle().fill(TheaterTheme.hdrAmber).frame(width: 7, height: 7)
          Text(message)
            .font(.caption2.weight(.medium))
            .foregroundStyle(TheaterTheme.hdrAmber)
            .lineLimit(2)
        }
      }
    } else {
      HStack(spacing: 10) {
        Text(source.syncWatchProgress ? L10n.t("Progress sync on") : L10n.t("Progress sync off"))
          .font(.caption2)
          .foregroundStyle(TheaterTheme.textTertiary)

        if source.enablePlayableIndex {
          Text("· \(L10n.format("%lld indexed", indexedCount))")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(TheaterTheme.successGreen)
        }

        if let lastConnected = source.lastConnectedAt {
          Text("· \(lastConnected.formatted(.relative(presentation: .named)))")
            .font(.caption2)
            .foregroundStyle(TheaterTheme.textTertiary)
        }
      }
    }
  }

  private func reloadSources() {
    do {
      sources = try container.store.fetchSources()
      container.reloadPlayableIndexCache()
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
      includedLibraryIDs: source.includedLibraryIDs,
      lastConnectedAt: source.lastConnectedAt
    )
    do {
      try await container.store.saveSource(config: updated, secret: secret)
      await container.invalidateSourceCaches(for: source.id)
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
          includedLibraryIDs: item.includedLibraryIDs,
          lastConnectedAt: item.lastConnectedAt
        )
        _ = try? await container.store.saveSource(config: updated, secret: secret)
      }
      await container.invalidateSourceCaches(for: nil)
      reloadSources()
    }
  }

  private func testSource(_ source: MediaSourceConfig) async {
    connectionStatuses[source.id] = .testing
    guard let provider = container.sourceRegistry.provider(for: source.kind),
          let secret = try? await container.store.loadSecret(for: source.id)
    else {
      connectionStatuses[source.id] = .failed(L10n.t("Failed: Missing credentials"))
      return
    }
    do {
      let info = try await provider.testConnection(config: source, secret: secret)
      try? container.store.updateSourceLastConnected(id: source.id, date: .now)
      connectionStatuses[source.id] = .ok("OK · \(info.serverName) · \(info.latencyMs) ms")
      reloadSources()
    } catch let authError as any MediaSourceAuthClassifiable where authError.isAuthenticationExpired {
      connectionStatuses[source.id] = .unauthorized
    } catch {
      connectionStatuses[source.id] = .failed(L10n.format("Failed: %@", error.localizedDescription))
    }
  }

  private func syncIndex(for source: MediaSourceConfig) async {
    errorMessage = nil
    do {
      let count = try await container.syncPlayableIndex(for: source.id)
      connectionStatuses[source.id] = .ok(L10n.format("Indexed %lld titles", count))
      reloadSources()
    } catch let authError as any MediaSourceAuthClassifiable where authError.isAuthenticationExpired {
      connectionStatuses[source.id] = .unauthorized
    } catch {
      connectionStatuses[source.id] = .failed(L10n.format("Failed: %@", error.localizedDescription))
    }
  }

  private func deleteSource(_ source: MediaSourceConfig) {
    do {
      try container.store.deleteSource(id: source.id)
      connectionStatuses.removeValue(forKey: source.id)
      Task {
        await container.invalidateSourceCaches(for: source.id)
        reloadSources()
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
