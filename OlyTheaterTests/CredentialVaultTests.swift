import CryptoKit
import Foundation
@testable import OlyTheater
import Testing

struct CredentialVaultTests {
  @Test func sealAndOpenRoundTripPreservesAllFields() async throws {
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let secret = MediaSourceSecret(
      accessToken: "emby-secret-token-12345",
      userID: "user-42",
      username: "angelo",
      password: "super-secret-password",
      customHeaders: ["X-Custom-Auth": "bearer-xyz"]
    )

    let blob = try await vault.seal(secret)
    #expect(blob.first == 0x01)
    #expect(!String(decoding: blob, as: UTF8.self).contains("emby-secret-token-12345"))
    #expect(!String(decoding: blob, as: UTF8.self).contains("super-secret-password"))

    let opened = try await vault.open(blob)
    #expect(opened == secret)
  }

  @Test func sealingSameSecretTwiceProducesDistinctCiphertexts() async throws {
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    let secret = MediaSourceSecret(accessToken: "same-token")

    let blob1 = try await vault.seal(secret)
    let blob2 = try await vault.seal(secret)
    #expect(blob1 != blob2)
  }

  @Test func tamperedCiphertextFailsAuthentication() async throws {
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())
    var blob = try await vault.seal(MediaSourceSecret(accessToken: "token-abc"))
    blob[blob.count - 1] ^= 0xFF

    await #expect(throws: CredentialVaultError.decryptionFailed) {
      _ = try await vault.open(blob)
    }
  }

  @Test func differentMasterKeyCannotDecrypt() async throws {
    let vaultA = CredentialVault(keyProvider: InMemoryMasterKeyStore(key: SymmetricKey(size: .bits256)))
    let vaultB = CredentialVault(keyProvider: InMemoryMasterKeyStore(key: SymmetricKey(size: .bits256)))

    let blob = try await vaultA.seal(MediaSourceSecret(accessToken: "token-a"))
    await #expect(throws: CredentialVaultError.decryptionFailed) {
      _ = try await vaultB.open(blob)
    }
  }

  @Test func emptyAndUnsupportedVersionBlobsAreRejected() async {
    let vault = CredentialVault(keyProvider: InMemoryMasterKeyStore())

    await #expect(throws: CredentialVaultError.emptyBlob) {
      _ = try await vault.open(Data())
    }
    await #expect(throws: CredentialVaultError.unsupportedVersion(0x02)) {
      _ = try await vault.open(Data([0x02, 0x00, 0x01]))
    }
  }

  @Test func secretDescriptionIsRedacted() {
    let secret = MediaSourceSecret(accessToken: "top-secret", password: "raw-password")
    #expect(!String(describing: secret).contains("top-secret"))
    #expect(!String(reflecting: secret).contains("raw-password"))
  }

  @Test func localSandboxMasterKeyStorePersistsKeyAcrossVaultInstances() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("OlyTheaterVaultTest-\(UUID().uuidString)", isDirectory: true)
    let keyFile = tempDir.appendingPathComponent(".vault-master-v1.key")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let vault1 = CredentialVault(keyProvider: LocalSandboxMasterKeyStore(fileURL: keyFile))
    let secret = MediaSourceSecret(accessToken: "emby-persisted-token", userID: "u99")
    let blob = try await vault1.seal(secret)

    let vault2 = CredentialVault(keyProvider: LocalSandboxMasterKeyStore(fileURL: keyFile))
    let opened = try await vault2.open(blob)
    #expect(opened == secret)
  }
}
