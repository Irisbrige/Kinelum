import SwiftUI

struct AddEmbySourceSheet: View {
  enum AuthMode: String, CaseIterable, Identifiable {
    case credentials = "Account"
    case apiKey = "API Key / Token"
    var id: String { rawValue }
    var displayName: String { L10n.t(rawValue) }
  }

  @Environment(\.dismiss) private var dismiss
  @Environment(AppContainer.self) private var container
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  let nextPriority: Int
  let onSaved: () -> Void

  @State private var displayName = ""
  @State private var serverURLString = "https://"
  @State private var authMode: AuthMode = .credentials
  @State private var username = ""
  @State private var password = ""
  @State private var apiToken = ""
  @State private var syncWatchProgress = true

  @State private var isTesting = false
  @State private var isSaving = false
  @State private var statusMessage: String?
  @State private var errorMessage: String?

  var body: some View {
    let _ = appLanguageRaw

    NavigationStack {
      Form {
        Section(L10n.t("Server")) {
          TextField(L10n.t("Display Name (optional)"), text: $displayName)
          TextField(L10n.t("Server URL (e.g. https://emby.example.com:8920)"), text: $serverURLString)
            .autocorrectionDisabled()
        }

        Section(L10n.t("Authentication")) {
          Picker(L10n.t("Method"), selection: $authMode) {
            ForEach(AuthMode.allCases) { mode in
              Text(mode.displayName).tag(mode)
            }
          }
          .pickerStyle(.segmented)

          if authMode == .credentials {
            TextField(L10n.t("Username"), text: $username)
              .autocorrectionDisabled()
            SecureField(L10n.t("Password"), text: $password)
          } else {
            SecureField(L10n.t("Access Token / API Key"), text: $apiToken)
          }
        }

        Section(L10n.t("Options")) {
          Toggle(L10n.t("Sync Watch Progress with Server"), isOn: $syncWatchProgress)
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
      .navigationTitle(L10n.t("Add Emby Source"))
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
    }
    #if os(macOS)
    .frame(minWidth: 460, minHeight: 420)
    #endif
  }

  private var canSubmit: Bool {
    guard parsedURL != nil else { return false }
    switch authMode {
    case .credentials:
      return !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .apiKey:
      return !apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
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

  private func resolveSecret(for url: URL) async throws -> (MediaSourceSecret, String?) {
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

  private func testConnection() async {
    guard let url = parsedURL else { return }
    isTesting = true
    errorMessage = nil
    statusMessage = nil
    defer { isTesting = false }

    do {
      let (secret, userName) = try await resolveSecret(for: url)
      let tempConfig = MediaSourceConfig(
        id: UUID(),
        kind: .emby,
        displayName: displayName.isEmpty ? (url.host ?? "Emby") : displayName,
        baseURL: url,
        isEnabled: true,
        priority: nextPriority,
        syncWatchProgress: syncWatchProgress,
        enablePlayableIndex: false,
        includedLibraryIDs: []
      )
      let info = try await container.embyProvider.testConnection(config: tempConfig, secret: secret)
      if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        displayName = info.serverName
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
      let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
      var finalName = trimmedName.isEmpty ? (url.host ?? "Emby") : trimmedName

      let tempConfig = MediaSourceConfig(
        id: UUID(),
        kind: .emby,
        displayName: finalName,
        baseURL: url,
        isEnabled: true,
        priority: nextPriority,
        syncWatchProgress: syncWatchProgress,
        enablePlayableIndex: false,
        includedLibraryIDs: []
      )
      if trimmedName.isEmpty,
         let info = try? await container.embyProvider.testConnection(config: tempConfig, secret: secret)
      {
        finalName = info.serverName
      }

      let config = MediaSourceConfig(
        id: tempConfig.id,
        kind: .emby,
        displayName: finalName,
        baseURL: url,
        isEnabled: true,
        priority: nextPriority,
        syncWatchProgress: syncWatchProgress,
        enablePlayableIndex: false,
        includedLibraryIDs: []
      )
      try await container.store.saveSource(config: config, secret: secret)
      onSaved()
      dismiss()
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
