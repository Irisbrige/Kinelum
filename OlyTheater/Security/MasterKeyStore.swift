import CryptoKit
import Foundation
import Security

nonisolated enum MasterKeyStoreError: Error, Equatable, Sendable {
  case keychainFailure(OSStatus)
  case invalidKeyLength(Int)
}

/// 主密钥供给抽象（生产环境走 Data Protection Keychain，单元测试可注入内存实现）
nonisolated protocol MasterKeyProvider: Sendable {
  func loadOrCreateMasterKey() throws -> SymmetricKey
}

/// 基于系统 Data Protection Keychain 的 256-bit 对称主密钥存储
nonisolated final class KeychainMasterKeyStore: MasterKeyProvider {
  private let service: String
  private let account: String
  private let useDataProtectionKeychain: Bool

  init(
    service: String = "com.irisbrige.OlyTheater.vault.masterkey",
    account: String = "v1",
    useDataProtectionKeychain: Bool = true
  ) {
    self.service = service
    self.account = account
    self.useDataProtectionKeychain = useDataProtectionKeychain
  }

  func loadOrCreateMasterKey() throws -> SymmetricKey {
    if let existing = try readKeyData() {
      guard existing.count == 32 else {
        throw MasterKeyStoreError.invalidKeyLength(existing.count)
      }
      return SymmetricKey(data: existing)
    }

    let generated = SymmetricKey(size: .bits256)
    let rawData = generated.withUnsafeBytes { Data($0) }
    try storeKeyData(rawData)
    return generated
  }

  private func baseQuery() -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    if useDataProtectionKeychain {
      query[kSecUseDataProtectionKeychain as String] = true
    }
    return query
  }

  private func readKeyData() throws -> Data? {
    var query = baseQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess else {
      throw MasterKeyStoreError.keychainFailure(status)
    }
    return item as? Data
  }

  private func storeKeyData(_ data: Data) throws {
    var query = baseQuery()
    query[kSecValueData as String] = data
    query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    let status = SecItemAdd(query as CFDictionary, nil)
    guard status == errSecSuccess else {
      throw MasterKeyStoreError.keychainFailure(status)
    }
  }
}

/// 内存主密钥实现（供单元测试与预览使用）
nonisolated final class InMemoryMasterKeyStore: MasterKeyProvider {
  private let key: SymmetricKey

  init(key: SymmetricKey = SymmetricKey(size: .bits256)) {
    self.key = key
  }

  func loadOrCreateMasterKey() throws -> SymmetricKey {
    key
  }
}
