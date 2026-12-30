import SwiftUI

/// 新增或编辑播放源（Emby / Drivemby 同级；支持保留 UUID 编辑配置、401 快捷重登、媒体库白名单勾选与可播索引开关）
typealias EmbySourceEditorSheet = MediaSourceEditorSheet

struct MediaSourceEditorSheet: View {
  enum Mode: Identifiable {
    case add(kind: MediaSourceKind = .emby, nextPriority: Int)
    case edit(MediaSourceConfig, focusReauth: Bool = false)

    var id: String {
      switch self {
      case let .add(kind, priority): "add-\(kind.rawValue)-\(priority)"
      case let .edit(config, focusReauth): "edit-\(config.id.uuidString)-\(focusReauth)"
      }
    }

    var editingConfig: MediaSourceConfig? {
      if case let .edit(config, _) = self { return config }
      return nil
    }

    var isEditing: Bool { editingConfig != nil }

    var shouldFocusReauth: Bool {
      if case let .edit(_, focusReauth) = self { return focusReauth }
      return false
    }

    var initialKind: MediaSourceKind {
      switch self {
      case let .add(kind, _): kind
      case let .edit(config, _): config.kind
      }
    }
  }

  enum AuthMode: String, CaseIterable, Identifiable {
    case credentials = "Account"
    case apiKey = "API Key / Token"
    var id: String { rawValue }
    var displayName: String { L10n.t(rawValue) }
  }

  @Environment(\.dismiss) private var dismiss
  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  let mode: Mode
  let onSaved: () -> Void

  @State private var selectedKind: MediaSourceKind = .emby
  @State private var displayName = ""
  @State private var serverURLString = "https://"
  @State private var authMode: AuthMode = .credentials
  @State private var username = ""
  @State private var password = ""
  @State private var apiToken = ""
  @State private var wantsCredentialUpdate = true
  @State private var existingSecret: MediaSourceSecret?

  @State private var syncWatchProgress = true
  @State private var enablePlayableIndex = false
  @State private var selectedLibraryIDs: Set<String> = []
  @State private var availableLibraries: [SourceLibrary] = []
  @State private var serverDomains: [EmbyServerDomainDTO] = []
  @State private var isLoadingLibraries = false

  @State private var isTesting = false
  @State private var isSaving = false
  @State private var statusMessage: String?
  @State private var errorMessage: String?

  var body: some View {
    let _ = appLanguageRaw

    NavigationStack {
      Form {
        if !mode.isEditing {
          Section(L10n.t("Source Type")) {
            Picker(L10n.t("Source Type"), selection: $selectedKind) {
              ForEach(MediaSourceKind.allCases, id: \.self) { kind in
                Text(kind.displayName).tag(kind)
              }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
          }
        }

        if mode.shouldFocusReauth {
          Section {
            HStack(spacing: 10) {
              Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                .foregroundStyle(TheaterTheme.hdrAmber)
              Text(
                selectedKind == .drivemby
                  ? L10n.t("This source's connection password expired (401). Sign in again to resume streaming without losing source pins.")
                  : L10n.t("This source's token expired (401). Sign in again or enter a new API key to resume streaming without losing source pins.")
              )
              .font(.caption)
              .foregroundStyle(TheaterTheme.textSecondary)
            }
          }
        }

        Section(L10n.t("Server")) {
          TextField(L10n.t("Display Name (optional)"), text: $displayName)
          TextField(
            selectedKind == .drivemby
              ? L10n.t("Server URL (e.g. https://drivemby.com)")
              : L10n.t("Server URL (e.g. https://emby.example.com:8920)"),
            text: $serverURLString
          )
          .autocorrectionDisabled()

          if selectedKind == .drivemby, serverDomains.count > 1 {
            Menu {
              ForEach(serverDomains, id: \.url) { domain in
                Button {
                  serverURLString = domain.url
                } label: {
                  Text("\(domain.name) · \(domain.url)")
                }
              }
            } label: {
              HStack {
                Text(L10n.t("Switch Server Node"))
                  .foregroundStyle(TheaterTheme.textPrimary)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                  .font(.caption)
                  .foregroundStyle(TheaterTheme.textTertiary)
              }
            }
          }
        }

        Section {
          if mode.isEditing && !mode.shouldFocusReauth {
            Toggle(L10n.t("Update Credentials / Re-Login"), isOn: $wantsCredentialUpdate)
              .tint(theaterAccent)
          }

          if wantsCredentialUpdate {
            if selectedKind.supportsAPIKeyAuth {
              Picker(L10n.t("Method"), selection: $authMode) {
                ForEach(AuthMode.allCases) { option in
                  Text(option.displayName).tag(option)
                }
              }
              .pickerStyle(.segmented)
            }

            if authMode == .credentials || !selectedKind.supportsAPIKeyAuth {
              TextField(
                selectedKind == .drivemby ? L10n.t("Email") : L10n.t("Username"),
                text: $username
              )
              .autocorrectionDisabled()
              SecureField(
                selectedKind == .drivemby ? L10n.t("Connection Password") : L10n.t("Password"),
                text: $password
              )
            } else {
              SecureField(L10n.t("Access Token / API Key"), text: $apiToken)
            }
          } else {
            HStack(spacing: 8) {
              Image(systemName: "lock.shield.fill")
                .foregroundStyle(TheaterTheme.successGreen)
              Text(
                existingSecret?.username.map { L10n.format("Keeping encrypted credentials for %@", $0) }
                  ?? L10n.t("Keeping existing encrypted credentials")
              )
              .font(.caption)
              .foregroundStyle(TheaterTheme.textSecondary)
            }
          }
        } header: {
          Text(L10n.t("Authentication"))
        } footer: {
          if selectedKind == .drivemby {
            Text(L10n.t("Create a connection password in Drivemby Console -> Player Connections. Kinelum treats Drivemby as strictly read-only."))
          }
        }

        Section {
          if isLoadingLibraries {
            HStack(spacing: 8) {
              ProgressView().controlSize(.small)
              Text(L10n.t("Loading media libraries..."))
                .font(.caption)
                .foregroundStyle(TheaterTheme.textSecondary)
            }
          } else if availableLibraries.isEmpty {
            HStack {
              Text(L10n.t("Test connection or load libraries to filter which libraries participate in multi-source search."))
                .font(.caption)
                .foregroundStyle(TheaterTheme.textSecondary)
              Spacer()
              Button(L10n.t("Load Libraries")) {
                Task { await loadLibraries() }
              }
              .disabled(!canSubmit || isTesting)
            }
          } else {
            HStack {
              Text(
                selectedLibraryIDs.isEmpty
                  ? L10n.t("All libraries included")
                  : L10n.format("%lld selected", selectedLibraryIDs.count)
              )
              .font(.caption)
              .foregroundStyle(TheaterTheme.textSecondary)
              Spacer()
              if !selectedLibraryIDs.isEmpty {
                Button(L10n.t("Select All")) {
                  selectedLibraryIDs.removeAll()
                }
                .font(.caption)
              }
            }

            ForEach(availableLibraries) { library in
              let isChecked = selectedLibraryIDs.contains(library.id)
              Button {
                if isChecked {
                  selectedLibraryIDs.remove(library.id)
                } else {
                  selectedLibraryIDs.insert(library.id)
                }
              } label: {
                HStack(spacing: 10) {
                  Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isChecked ? theaterAccent : TheaterTheme.textTertiary)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(library.name)
                      .foregroundStyle(TheaterTheme.textPrimary)
                    if let type = library.collectionType, !type.isEmpty {
                      Text(type.capitalized)
                        .font(.caption2)
                        .foregroundStyle(TheaterTheme.textTertiary)
                    }
                  }
                  Spacer()
                }
              }
              .buttonStyle(.plain)
            }
          }
        } header: {
          Text(L10n.t("Library Whitelist"))
        } footer: {
          Text(L10n.t("Leave all unchecked to search every library on this server."))
        }

        Section(L10n.t("Options")) {
          if selectedKind.supportsWatchProgressSync {
            Toggle(L10n.t("Sync Watch Progress with Server"), isOn: $syncWatchProgress)
              .tint(theaterAccent)
          } else {
            HStack(spacing: 8) {
              Image(systemName: "lock.open.fill")
                .font(.caption)
                .foregroundStyle(TheaterTheme.textTertiary)
              Text(L10n.t("Read-only source: watch progress stays local in Kinelum."))
                .font(.caption)
                .foregroundStyle(TheaterTheme.textSecondary)
            }
          }

          Toggle(isOn: $enablePlayableIndex) {
            VStack(alignment: .leading, spacing: 2) {
              Text(L10n.t("Enable Lightweight Playable Index"))
              Text(L10n.t("Recommended for private servers only. Displays playable badges and enables the Playable Only catalog filter."))
                .font(.caption2)
                .foregroundStyle(TheaterTheme.textSecondary)
            }
          }
          .tint(theaterAccent)
        }

        if let statusMessage {
          Section {
            Label(statusMessage, systemImage: "checkmark.circle.fill")
              .foregroundStyle(.green)
          }
        }

        if let errorMessage {
          Section {
            Text(errorMessage)
              .font(.callout)
              .foregroundStyle(.red)
              .textSelection(.enabled)
          }
        }
      }
      .formStyle(.grouped)
      .navigationTitle(navigationTitle)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.t("Cancel")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          HStack(spacing: 8) {
            Button(L10n.t("Test")) {
              Task { await testConnection() }
            }
            .disabled(isTesting || isSaving || !canSubmit)

            Button(L10n.t("Save")) {
              Task { await saveSource() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isTesting || isSaving || !canSubmit)
          }
        }
      }
      .onChange(of: selectedKind) { oldKind, newKind in
        guard !mode.isEditing else { return }
        let trimmed = serverURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == oldKind.defaultServerURLString {
          serverURLString = newKind.defaultServerURLString
        }
        authMode = .credentials
        syncWatchProgress = newKind.supportsWatchProgressSync
        availableLibraries = []
        selectedLibraryIDs.removeAll()
        serverDomains = []
        statusMessage = nil
        errorMessage = nil
      }
      .task {
        await hydrateInitialState()
      }
    }
    #if os(macOS)
    .frame(minWidth: 500, minHeight: 520)
    #endif
  }

  private var navigationTitle: String {
    if mode.isEditing {
      return selectedKind == .drivemby ? L10n.t("Edit Drivemby Source") : L10n.t("Edit Emby Source")
    }
    return L10n.t("Add Media Source")
  }

  private var canSubmit: Bool {
    guard parsedURL != nil else { return false }
    if !wantsCredentialUpdate {
      return existingSecret != nil
    }
    if !selectedKind.supportsAPIKeyAuth || authMode == .credentials {
      return !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    return !apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var parsedURL: URL? {
    let trimmed = serverURLString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed),
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https",
          url.host != nil
    else { return nil }
    return url
  }

  private func hydrateInitialState() async {
    selectedKind = mode.initialKind
    guard case let .edit(config, focusReauth) = mode else {
      serverURLString = selectedKind.defaultServerURLString
      syncWatchProgress = selectedKind.supportsWatchProgressSync
      wantsCredentialUpdate = true
      return
    }
    displayName = config.displayName
    serverURLString = config.baseURL.absoluteString
    syncWatchProgress = config.kind.supportsWatchProgressSync ? config.syncWatchProgress : false
    enablePlayableIndex = config.enablePlayableIndex
    selectedLibraryIDs = Set(config.includedLibraryIDs)
    wantsCredentialUpdate = focusReauth

    if let secret = try? await container.store.loadSecret(for: config.id) {
      existingSecret = secret
      if let savedUser = secret.username {
        username = savedUser
      }
      if !focusReauth {
        await loadLibraries()
      }
    } else {
      wantsCredentialUpdate = true
    }
  }

  private func resolveSecret(for url: URL) async throws -> (MediaSourceSecret, String?) {
    if !wantsCredentialUpdate, let existingSecret {
      return (existingSecret, existingSecret.username)
    }
    switch selectedKind {
    case .drivemby:
      let secret = try await container.drivembyProvider.authenticate(
        baseURL: url,
        email: username,
        connectionPassword: password
      )
      return (secret, secret.username)
    case .emby:
      switch authMode {
      case .credentials:
        let auth = try await container.embyProvider.apiClient.authenticateByName(
          baseURL: url,
          username: username.trimmingCharacters(in: .whitespacesAndNewlines),
          password: password
        )
        let secret = MediaSourceSecret(
          accessToken: auth.accessToken,
          userID: auth.user.id,
          username: auth.user.name
        )
        return (secret, auth.user.name)
      case .apiKey:
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let tempSecret = MediaSourceSecret(accessToken: token)
        let users = try? await container.embyProvider.apiClient.fetchUsers(baseURL: url, secret: tempSecret)
        let secret = MediaSourceSecret(
          accessToken: token,
          userID: users?.first?.id,
          username: users?.first?.name
        )
        return (secret, users?.first?.name)
      }
    }
  }

  private func activeProvider() -> any MediaSourceProvider {
    container.sourceRegistry.provider(for: selectedKind) ?? container.embyProvider
  }

  private func loadLibraries() async {
    guard let url = parsedURL else { return }
    isLoadingLibraries = true
    defer { isLoadingLibraries = false }
    do {
      let (secret, _) = try await resolveSecret(for: url)
      let provider = activeProvider()
      let tempConfig = makeConfig(
        id: mode.editingConfig?.id ?? UUID(),
        url: url,
        name: displayName.isEmpty ? selectedKind.displayName : displayName,
        lastConnectedAt: nil
      )
      let libraries = try await provider.fetchLibraries(config: tempConfig, secret: secret)
      availableLibraries = libraries
      if selectedKind == .drivemby,
         let domains = try? await container.drivembyProvider.fetchServerDomains(baseURL: url, secret: secret)
      {
        serverDomains = domains
      }
    } catch {
      if availableLibraries.isEmpty {
        errorMessage = error.localizedDescription
      }
    }
  }

  private func testConnection() async {
    guard let url = parsedURL else { return }
    isTesting = true
    errorMessage = nil
    statusMessage = nil
    defer { isTesting = false }

    do {
      let (secret, userName) = try await resolveSecret(for: url)
      let provider = activeProvider()
      let tempConfig = makeConfig(
        id: mode.editingConfig?.id ?? UUID(),
        url: url,
        name: displayName.isEmpty ? (url.host ?? selectedKind.displayName) : displayName,
        lastConnectedAt: nil
      )
      let info = try await provider.testConnection(config: tempConfig, secret: secret)
      if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        displayName = info.serverName
      }
      if let libs = try? await provider.fetchLibraries(config: tempConfig, secret: secret) {
        availableLibraries = libs
      }
      if selectedKind == .drivemby,
         let domains = try? await container.drivembyProvider.fetchServerDomains(baseURL: url, secret: secret)
      {
        serverDomains = domains
      }
      let userText = (userName ?? info.userDisplayName).map { " (\($0))" } ?? ""
      statusMessage = L10n.format("Connected to %@ · %lld ms", "\(info.serverName)\(userText)", info.latencyMs)
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func saveSource() async {
    guard let url = parsedURL else { return }
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }

    do {
      let (secret, _) = try await resolveSecret(for: url)
      let provider = activeProvider()
      let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
      var finalName = trimmedName.isEmpty ? (url.host ?? selectedKind.displayName) : trimmedName
      let sourceID = mode.editingConfig?.id ?? UUID()

      let tempConfig = makeConfig(id: sourceID, url: url, name: finalName, lastConnectedAt: .now)
      if trimmedName.isEmpty,
         let info = try? await provider.testConnection(config: tempConfig, secret: secret)
      {
        finalName = info.serverName
      }

      let config = makeConfig(id: sourceID, url: url, name: finalName, lastConnectedAt: .now)
      let previousIndexEnabled = mode.editingConfig?.enablePlayableIndex ?? false
      let previousLibraries = Set(mode.editingConfig?.includedLibraryIDs ?? [])

      try await container.store.saveSource(config: config, secret: secret)
      if !enablePlayableIndex && previousIndexEnabled {
        try? container.store.clearPlayableIndex(for: sourceID)
      }
      await container.invalidateSourceCaches(for: sourceID)

      // 首次启用可播索引或启用状态下修改了白名单库时，后台触发一次同步
      if enablePlayableIndex && (!previousIndexEnabled || previousLibraries != selectedLibraryIDs) {
        Task {
          _ = try? await container.syncPlayableIndex(for: sourceID)
        }
      }

      onSaved()
      dismiss()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func makeConfig(id: UUID, url: URL, name: String, lastConnectedAt: Date?) -> MediaSourceConfig {
    let priority: Int
    let isEnabled: Bool
    switch mode {
    case let .add(_, nextPriority):
      priority = nextPriority
      isEnabled = true
    case let .edit(existing, _):
      priority = existing.priority
      isEnabled = existing.isEnabled
    }
    return MediaSourceConfig(
      id: id,
      kind: selectedKind,
      displayName: name,
      baseURL: url,
      isEnabled: isEnabled,
      priority: priority,
      syncWatchProgress: selectedKind.supportsWatchProgressSync ? syncWatchProgress : false,
      enablePlayableIndex: enablePlayableIndex,
      includedLibraryIDs: Array(selectedLibraryIDs).sorted(),
      lastConnectedAt: lastConnectedAt ?? mode.editingConfig?.lastConnectedAt
    )
  }
}
