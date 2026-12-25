import Foundation
import Observation
import SwiftData

@Observable
@MainActor
final class AppContainer {
  let modelContainer: ModelContainer
  let vault: CredentialVault
  let store: TheaterStore
  let sourceRegistry: MediaSourceRegistry
  let sourceAggregator: SourceAggregator
  let embyProvider: EmbySourceProvider
  let sleepAssertionManager: SleepAssertionManager
  let relayConfiguration: RelayConfiguration
  let relayClient: RelayCatalogClient
  let catalogProvider: any CatalogProvider
  let imageLoader: PosterImageLoader

  /// macOS 独立播放窗口启动请求注册表（不参与 SwiftUI 响应式追踪，避免关闭或新开窗口时触发已有窗口重算）
  @ObservationIgnored private var playbackLaunchRequests: [UUID: PlaybackLaunchRequest] = [:]

  init(
    modelContainer: ModelContainer,
    vault: CredentialVault = CredentialVault(),
    embyProvider: EmbySourceProvider = EmbySourceProvider(),
    sourceRegistry: MediaSourceRegistry? = nil,
    relayConfiguration: RelayConfiguration = .fromBundle(),
    catalogProvider: (any CatalogProvider)? = nil
  ) {
    self.modelContainer = modelContainer
    self.vault = vault
    self.store = TheaterStore(modelContext: modelContainer.mainContext, vault: vault)
    self.embyProvider = embyProvider
    let resolvedRegistry = sourceRegistry ?? MediaSourceRegistry(providers: [embyProvider])
    self.sourceRegistry = resolvedRegistry
    self.sourceAggregator = SourceAggregator(registry: resolvedRegistry)
    self.sleepAssertionManager = SleepAssertionManager()
    self.relayConfiguration = relayConfiguration
    let client = RelayCatalogClient(configuration: relayConfiguration)
    self.relayClient = client
    self.catalogProvider = catalogProvider ?? RelayCatalogProvider(client: client)
    self.imageLoader = PosterImageLoader(client: client)
  }

  func registerPlaybackRequest(_ request: PlaybackLaunchRequest) -> UUID {
    playbackLaunchRequests[request.id] = request
    return request.id
  }

  func playbackRequest(for id: UUID) -> PlaybackLaunchRequest? {
    playbackLaunchRequests[id]
  }

  func releasePlaybackRequest(id: UUID) {
    playbackLaunchRequests.removeValue(forKey: id)
  }

  /// 加载所有已启用的播放源及其解密凭据，供 SourceAggregator 并发解析使用
  func loadEnabledSourceCredentials() async -> [(config: MediaSourceConfig, secret: MediaSourceSecret)] {
    guard let configs = try? store.fetchEnabledSources() else { return [] }
    var pairs: [(MediaSourceConfig, MediaSourceSecret)] = []
    for config in configs {
      if let secret = try? await store.loadSecret(for: config.id) {
        pairs.append((config, secret))
      }
    }
    return pairs
  }

  /// 并发拉取所有启用 Emby 源的 Continue Watching 并与本地跨源进度合并
  func loadMergedContinueWatching(limit: Int = 20) async -> [WatchProgress] {
    let local = (try? store.continueWatchingItems(limit: limit)) ?? []
    let pairs = await loadEnabledSourceCredentials()
    guard !pairs.isEmpty else { return local }

    let registry = self.sourceRegistry
    let remoteItems: [RemoteProgressItem] = await withTaskGroup(of: [RemoteProgressItem].self) { group in
      for (config, secret) in pairs where config.syncWatchProgress {
        group.addTask {
          guard let provider = registry.provider(for: config.kind) else { return [] }
          return (try? await provider.fetchContinueWatching(config: config, secret: secret)) ?? []
        }
      }
      var all: [RemoteProgressItem] = []
      for await batch in group {
        all.append(contentsOf: batch)
      }
      return all
    }

    return ContinueWatchingMerger.merge(local: local, remote: remoteItems, limit: limit)
  }
}
