import Foundation

/// 播放源协议注册表，按 MediaSourceKind 路由到具体 Provider 实现
nonisolated final class MediaSourceRegistry: Sendable {
  private let providers: [MediaSourceKind: any MediaSourceProvider]

  init(providers: [any MediaSourceProvider] = []) {
    var map: [MediaSourceKind: any MediaSourceProvider] = [:]
    for provider in providers {
      map[provider.kind] = provider
    }
    self.providers = map
  }

  func provider(for kind: MediaSourceKind) -> (any MediaSourceProvider)? {
    providers[kind]
  }

  var supportedKinds: [MediaSourceKind] {
    Array(providers.keys).sorted { $0.rawValue < $1.rawValue }
  }
}
