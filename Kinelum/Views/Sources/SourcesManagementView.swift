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
  @State private var editorMode: MediaSourceEditorSheet.Mode?
  @State private var errorMessage: String?

  private var appearanceMode: AppearanceMode {
    AppearanceMode(rawValue: appearanceModeRaw) ?? .auto
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    36
    #endif
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          #if os(macOS)
          MacGalleryPageHeader(
            title: L10n.t("Sources"),
            subtitle: sources.isEmpty
              ? nil
              : L10n.format("%lld of %lld enabled", sources.filter(\.isEnabled).count, sources.count)
          ) {
            Menu {
              ForEach(MediaSourceKind.allCases, id: \.self) { kind in
                Button {
                  editorMode = .add(kind: kind, nextPriority: sources.count)
                } label: {
                  Label(kind.displayName, systemImage: kind == .drivemby ? "cloud" : "server.rack")
                }
              }
            } label: {
              Label(L10n.t("Add Source"), systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .buttonStyle(CinemaGlassButtonStyle(compact: true))
            .padding(.trailing, 40)
          }
          #endif

          if sources.isEmpty {
            emptyStateCard
          } else {
            #if os(macOS)
            macGroupedSourcesList
            #else
            iosSourcesList
            #endif

            Text(L10n.t("All server tokens and credentials are encrypted locally inside the app with AES-256-GCM. Enabled sources are queried concurrently and ranked by priority and video quality."))
              .font(.system(size: 12))
              .lineSpacing(3)
              .foregroundStyle(TheaterTheme.textTertiary)
              .padding(.horizontal, 4)
          }

          if let errorMessage {
            Text(errorMessage)
              .font(.callout)
              .foregroundStyle(.red)
              .textSelection(.enabled)
              .padding(14)
              .gallerySculptedSurface(cornerRadius: 12)
          }
        }
        #if os(macOS)
        .frame(maxWidth: 820, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, horizontalPadding)
        .padding(.top, 26)
        .padding(.bottom, 48)
        #else
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 20)
        #endif
      }
    }
    .navigationTitle(L10n.t("Sources"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem {
        Menu {
          ForEach(MediaSourceKind.allCases, id: \.self) { kind in
            Button {
              editorMode = .add(kind: kind, nextPriority: sources.count)
            } label: {
              Label(kind.displayName, systemImage: kind == .drivemby ? "cloud" : "server.rack")
            }
          }
        } label: {
          Label(L10n.t("Add Source"), systemImage: "plus")
        }
      }
    }
    #endif
    .sheet(item: $editorMode) { mode in
      MediaSourceEditorSheet(mode: mode) {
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
    VStack(spacing: 14) {
      Image(systemName: "server.rack")
        .font(.system(size: 32, weight: .ultraLight))
        .foregroundStyle(TheaterTheme.textTertiary)
      Text(L10n.t("Connect Your Media Sources"))
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(TheaterTheme.textPrimary)
      Text(L10n.t("Add one or more Emby or Drivemby sources to unlock Direct Play streaming and live multi-source selection across the entire catalog."))
        .font(.system(size: 13))
        .foregroundStyle(TheaterTheme.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 400)
      Button {
        editorMode = .add(kind: .emby, nextPriority: sources.count)
      } label: {
        Label(L10n.t("Add Source"), systemImage: "plus")
      }
      .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
      .padding(.top, 6)
    }
    .padding(36)
    .frame(maxWidth: .infinity, minHeight: 300)
    .gallerySculptedSurface(cornerRadius: 16)
  }

  // MARK: - macOS「静谧画廊」纯净分组列表（告别巨型卡片与 7 个并排胶囊）

  #if os(macOS)
  private var macGroupedSourcesList: some View {
    VStack(spacing: 0) {
      ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
        macSourceRow(source, index: index)
        if index < sources.count - 1 {
          GalleryHairline()
            .padding(.horizontal, 20)
        }
      }
    }
    .gallerySculptedSurface(cornerRadius: 16)
  }

  private func macSourceRow(_ source: MediaSourceConfig, index: Int) -> some View {
    let isIndexing = container.indexingSourceIDs.contains(source.id)
    let indexedCount = container.playableIndexCounts[source.id] ?? 0
    let statusDotColor: Color = {
      if case .unauthorized = connectionStatuses[source.id] { return .red }
      if case .failed = connectionStatuses[source.id] { return TheaterTheme.hdrAmber }
      return source.isEnabled ? TheaterTheme.successGreen : TheaterTheme.textTertiary.opacity(0.45)
    }()

    return HStack(spacing: 14) {
      Circle()
        .fill(statusDotColor)
        .frame(width: 7, height: 7)

      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(source.displayName)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(TheaterTheme.textPrimary)

          Text(source.kind.displayName)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(TheaterTheme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(TheaterTheme.surfacePlaceholder, in: Capsule())

          Text(source.baseURL.host ?? source.baseURL.absoluteString)
            .font(.system(size: 11.5))
            .foregroundStyle(TheaterTheme.textTertiary)
            .lineLimit(1)

          if !source.includedLibraryIDs.isEmpty {
            Text("· \(L10n.format("%lld libs", source.includedLibraryIDs.count))")
              .font(.system(size: 11.5))
              .foregroundStyle(TheaterTheme.textTertiary)
          }
        }

        statusIndicator(for: source, isIndexing: isIndexing, indexedCount: indexedCount)
      }

      Spacer(minLength: 12)

      HStack(spacing: 10) {
        if let onBrowseSource {
          Button(L10n.t("Browse")) {
            onBrowseSource(source)
          }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
          .disabled(!source.isEnabled)
        }

        Menu {
          Button {
            editorMode = .edit(source, focusReauth: false)
          } label: {
            Label(L10n.t("Edit"), systemImage: "slider.horizontal.3")
          }

          Button {
            Task { await testSource(source) }
          } label: {
            Label(L10n.t("Test"), systemImage: "network")
          }

          if source.enablePlayableIndex {
            Button {
              Task { await syncIndex(for: source) }
            } label: {
              Label(L10n.t("Sync Index"), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isIndexing || !source.isEnabled)
          }

          if sources.count > 1 {
            Divider()

            Button {
              moveSource(at: index, delta: -1)
            } label: {
              Label(L10n.t("Move Up"), systemImage: "arrow.up")
            }
            .disabled(index == 0)

            Button {
              moveSource(at: index, delta: 1)
            } label: {
              Label(L10n.t("Move Down"), systemImage: "arrow.down")
            }
            .disabled(index >= sources.count - 1)
          }

          Divider()

          Button(role: .destructive) {
            deleteSource(source)
          } label: {
            Label(L10n.t("Delete"), systemImage: "trash")
          }
        } label: {
          Image(systemName: "ellipsis")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(TheaterTheme.textSecondary)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("More"))

        Toggle("", isOn: Binding(
          get: { source.isEnabled },
          set: { enabled in
            Task { await toggleSource(source, isEnabled: enabled) }
          }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(TheaterTheme.successGreen)
      }
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 15)
  }
  #endif

  // MARK: - iOS Source Cards

  #if !os(macOS)
  private var iosSourcesList: some View {
    VStack(spacing: 12) {
      ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
        iosSourceCard(source, index: index)
      }
    }
  }

  private func iosSourceCard(_ source: MediaSourceConfig, index: Int) -> some View {
    let isIndexing = container.indexingSourceIDs.contains(source.id)
    let indexedCount = container.playableIndexCounts[source.id] ?? 0

    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(source.displayName)
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(TheaterTheme.textPrimary)
            Text(source.kind.displayName)
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(TheaterTheme.textSecondary)
              .padding(.horizontal, 6)
              .padding(.vertical, 1.5)
              .background(TheaterTheme.surfacePlaceholder, in: Capsule())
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

      statusIndicator(for: source, isIndexing: isIndexing, indexedCount: indexedCount)

      HStack(spacing: 8) {
        if let onBrowseSource {
          Button(L10n.t("Browse")) { onBrowseSource(source) }
            .buttonStyle(CinemaGlassButtonStyle(compact: true))
            .disabled(!source.isEnabled)
        }
        Button(L10n.t("Edit")) { editorMode = .edit(source, focusReauth: false) }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
        Button(L10n.t("Test")) { Task { await testSource(source) } }
          .buttonStyle(CinemaGlassButtonStyle(compact: true))
        Spacer()
        Button(role: .destructive) { deleteSource(source) } label: {
          Image(systemName: "trash").foregroundStyle(.red)
        }
        .buttonStyle(CinemaGlassButtonStyle(compact: true))
      }
    }
    .padding(16)
    .gallerySculptedSurface(cornerRadius: 16)
  }
  #endif

  @ViewBuilder
  private func statusIndicator(for source: MediaSourceConfig, isIndexing: Bool, indexedCount: Int) -> some View {
    if isIndexing {
      HStack(spacing: 6) {
        ProgressView().controlSize(.mini)
        Text(L10n.t("Indexing playable titles..."))
          .font(.system(size: 12))
          .foregroundStyle(TheaterTheme.textSecondary)
      }
    } else if let status = connectionStatuses[source.id] {
      switch status {
      case .testing:
        HStack(spacing: 6) {
          ProgressView().controlSize(.mini)
          Text(L10n.t("Testing..."))
            .font(.system(size: 12))
            .foregroundStyle(TheaterTheme.textSecondary)
        }
      case let .ok(text):
        Text(text)
          .font(.system(size: 12).monospacedDigit())
          .foregroundStyle(TheaterTheme.successGreen)
      case .unauthorized:
        HStack(spacing: 8) {
          Text(L10n.t("Authentication expired (401)"))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.red)
          Button(L10n.t("Re-Login")) {
            editorMode = .edit(source, focusReauth: true)
          }
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.red)
          .underline()
          .buttonStyle(.plain)
        }
      case let .failed(message):
        Text(message)
          .font(.system(size: 12))
          .foregroundStyle(TheaterTheme.hdrAmber)
          .lineLimit(2)
      }
    } else {
      HStack(spacing: 6) {
        Text(source.enablePlayableIndex ? L10n.format("%lld indexed", indexedCount) : L10n.t("On Demand"))
        Text("·")
        if source.kind.supportsWatchProgressSync {
          Text(source.syncWatchProgress ? L10n.t("Progress sync on") : L10n.t("Progress sync off"))
        } else {
          Text(L10n.t("Read-only"))
        }
        if let lastConnected = source.lastConnectedAt {
          Text("·")
          Text(lastConnected.formatted(.relative(presentation: .named)))
        }
      }
      .font(.system(size: 12).monospacedDigit())
      .foregroundStyle(TheaterTheme.textSecondary)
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
