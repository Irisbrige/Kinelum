import Foundation

/// 管理持久化的安装实例 UUID（X-Kinelum-Client-Id），用于 Relay 防重放分片与限流
nonisolated protocol ClientIDProvider: Sendable {
  func loadOrCreateClientID() -> String
}

/// 纯本地 UserDefaults 持久化客户端安装 UUID（零 Keychain 依赖）
nonisolated final class LocalClientIDStore: ClientIDProvider {
  private let defaultsKey: String

  init(
    service: String = "com.irisbrige.Kinelum.relay.clientid",
    account: String = "default"
  ) {
    self.defaultsKey = "\(service).\(account)"
  }

  func loadOrCreateClientID() -> String {
    if let cached = UserDefaults.standard.string(forKey: defaultsKey), !cached.isEmpty {
      return cached
    }
    let created = UUID().uuidString.lowercased()
    UserDefaults.standard.set(created, forKey: defaultsKey)
    return created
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
