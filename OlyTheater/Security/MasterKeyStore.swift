import CryptoKit
import Foundation

nonisolated enum MasterKeyStoreError: Error, LocalizedError, Equatable, Sendable {
  case invalidKeyLength(Int)
  case storageFailure(String)

  var errorDescription: String? {
    switch self {
    case let .invalidKeyLength(length):
      "Stored local vault key has invalid length (\(length) bytes, expected 32)."
    case let .storageFailure(detail):
      "Failed to access local app vault key: \(detail)"
    }
  }
}

/// 主密钥供给抽象（生产环境走 App 沙盒本地密钥文件 + HKDF 派生，单元测试可注入内存实现）
nonisolated protocol MasterKeyProvider: Sendable {
  func loadOrCreateMasterKey() throws -> SymmetricKey
}

/// 纯 App 沙盒本地 256-bit 主密钥存储（零 Keychain 依赖，无权限弹窗或 -34018 报错）
nonisolated final class LocalSandboxMasterKeyStore: MasterKeyProvider {
  private let keyFileURL: URL
  private let derivationInfo: Data

  init(
    fileURL: URL? = nil,
    derivationContext: String = "com.irisbrige.OlyTheater.vault.v1"
  ) {
    if let fileURL {
      self.keyFileURL = fileURL
    } else {
      let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
      self.keyFileURL = appSupport
        .appendingPathComponent("OlyTheater", isDirectory: true)
        .appendingPathComponent(".vault-master-v1.key")
    }
    self.derivationInfo = Data(derivationContext.utf8)
  }

  func loadOrCreateMasterKey() throws -> SymmetricKey {
    let rawSeed = try loadOrCreateSeedData()
    let inputKey = SymmetricKey(data: rawSeed)
    return HKDF<SHA256>.deriveKey(
      inputKeyMaterial: inputKey,
      info: derivationInfo,
      outputByteCount: 32
    )
  }

  private func loadOrCreateSeedData() throws -> Data {
    let fm = FileManager.default
    if fm.fileExists(atPath: keyFileURL.path) {
      let existing: Data
      do {
        existing = try Data(contentsOf: keyFileURL)
      } catch {
        throw MasterKeyStoreError.storageFailure(error.localizedDescription)
      }
      guard existing.count == 32 else {
        throw MasterKeyStoreError.invalidKeyLength(existing.count)
      }
      return existing
    }

    let generated = SymmetricKey(size: .bits256)
    let rawData = generated.withUnsafeBytes { Data($0) }
    do {
      let dir = keyFileURL.deletingLastPathComponent()
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try rawData.write(to: keyFileURL, options: .atomic)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFileURL.path)
      return rawData
    } catch {
      throw MasterKeyStoreError.storageFailure(error.localizedDescription)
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
