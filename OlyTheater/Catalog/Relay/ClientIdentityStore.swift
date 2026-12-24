import Foundation
import Security

/// 管理持久化的安装实例 UUID（X-Oly-Client-Id），用于 Relay 防重放分片与限流
nonisolated protocol ClientIDProvider: Sendable {
  func loadOrCreateClientID() -> String
}

nonisolated final class KeychainClientIDStore: ClientIDProvider {
  private let service: String
  private let account: String

  init(
    service: String = "com.irisbrige.OlyTheater.relay.clientid",
    account: String = "default"
  ) {
    self.service = service
    self.account = account
  }

  func loadOrCreateClientID() -> String {
    if let existing = readClientID() {
      return existing
    }
    let created = UUID().uuidString.lowercased()
    storeClientID(created)
    return created
  }

  private func baseQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecUseDataProtectionKeychain as String: true,
    ]
  }

  private func readClientID() -> String? {
    var query = baseQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess,
          let data = item as? Data,
          let id = String(data: data, encoding: .utf8),
          !id.isEmpty
    else { return nil }
    return id
  }

  private func storeClientID(_ id: String) {
    var query = baseQuery()
    query[kSecValueData as String] = Data(id.utf8)
    query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    _ = SecItemAdd(query as CFDictionary, nil)
  }
}

nonisolated final class StaticClientIDProvider: ClientIDProvider {
  private let id: String

  init(id: String = UUID().uuidString.lowercased()) {
    self.id = id
  }

  func loadOrCreateClientID() -> String {
    id
  }
}
