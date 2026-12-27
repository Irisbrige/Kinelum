import CryptoKit
import Foundation

nonisolated enum CredentialVaultError: Error, Equatable, Sendable {
  case emptyBlob
  case unsupportedVersion(UInt8)
  case encryptionFailed
  case decryptionFailed
}

/// App 内凭据加密保险库（CryptoKit AES-256-GCM 认证加密）
/// Blob 格式：[1 byte version (0x01)] + [12 bytes nonce] + [ciphertext] + [16 bytes GCM tag]
actor CredentialVault {
  private static let currentVersion: UInt8 = 0x01

  private let keyProvider: any MasterKeyProvider
  private var cachedKey: SymmetricKey?
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()

  init(keyProvider: any MasterKeyProvider = LocalSandboxMasterKeyStore()) {
    self.keyProvider = keyProvider
  }

  func seal(_ secret: MediaSourceSecret) throws -> Data {
    let key = try resolveMasterKey()
    let plaintext: Data
    do {
      plaintext = try encoder.encode(secret)
    } catch {
      throw CredentialVaultError.encryptionFailed
    }

    do {
      let sealed = try AES.GCM.seal(plaintext, using: key)
      guard let combined = sealed.combined else {
        throw CredentialVaultError.encryptionFailed
      }
      var blob = Data(capacity: 1 + combined.count)
      blob.append(Self.currentVersion)
      blob.append(combined)
      return blob
    } catch let error as CredentialVaultError {
      throw error
    } catch {
      throw CredentialVaultError.encryptionFailed
    }
  }

  func open(_ blob: Data) throws -> MediaSourceSecret {
    guard let version = blob.first else {
      throw CredentialVaultError.emptyBlob
    }
    guard version == Self.currentVersion else {
      throw CredentialVaultError.unsupportedVersion(version)
    }

    let key = try resolveMasterKey()
    let combined = Data(blob.dropFirst())
    do {
      let box = try AES.GCM.SealedBox(combined: combined)
      let plaintext = try AES.GCM.open(box, using: key)
      return try decoder.decode(MediaSourceSecret.self, from: plaintext)
    } catch {
      throw CredentialVaultError.decryptionFailed
    }
  }

  private func resolveMasterKey() throws -> SymmetricKey {
    if let cachedKey {
      return cachedKey
    }
    let loaded = try keyProvider.loadOrCreateMasterKey()
    cachedKey = loaded
    return loaded
  }
}
