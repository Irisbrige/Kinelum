import Foundation
import Observation

enum DanmakuLoadState: Equatable {
  case idle
  case loading
  case loaded(count: Int, label: String)
  case unmatched
  case unavailable(String)
  case failed(String)
}

/// 播放器内弹幕会话控制器（@Observable @MainActor）：
/// - 收口默认关闭/记忆状态与按需加载逻辑（关闭状态起播零网络请求）
/// - 驱动异步匹配、过滤重算、持久化绑定与渲染引擎时钟同步
@Observable
@MainActor
final class DanmakuSessionController {
  var isEnabled: Bool
  var loadState: DanmakuLoadState = .idle
  var currentBinding: DanmakuBinding?
  var candidates: [DanmakuMatchCandidate] = []
  var searchSuggestions: [DanmakuSeries] = []
  var timeOffsetSeconds: Double = 0
  var danmakuVideoDurationSeconds: Int?
  var totalLoadedCount: Int = 0
  var filteredCommentCount: Int = 0
  /// 每次加载、过滤、Seek、调整配置或偏移递增，确保暂停状态下宿主图层也能立即同步刷新
  var timelineVersion: Int = 0

  var searchResults: [DanmakuSeries] = []
  var isSearching: Bool = false
  var searchErrorMessage: String?
  var selectedSearchSeriesDetail: DanmakuSeriesDetail?
  var isLoadingSeriesDetail: Bool = false

  @ObservationIgnored let renderEngine = DanmakuRenderEngine()

  @ObservationIgnored private let coordinator: DanmakuCoordinator
  @ObservationIgnored private let store: TheaterStore
  @ObservationIgnored private let appearanceStore: DanmakuAppearanceStore

  @ObservationIgnored private var currentContext: DanmakuLookupContext?
  @ObservationIgnored private var rawPackage: DanmakuCommentPackage?
  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var filterTask: Task<Void, Never>?
  @ObservationIgnored private var generation: Int = 0
  @ObservationIgnored private var lastConfiguration: DanmakuConfiguration
  @ObservationIgnored private var didAttemptAutoLoadForCurrentContext = false
  @ObservationIgnored private var lastPlaybackTime: TimeInterval = 0
  @ObservationIgnored private var lastIsPlaying: Bool = false
  @ObservationIgnored private var lastRate: Float = 1.0

  var shouldAnimateOverlay: Bool {
    isEnabled && lastIsPlaying && filteredCommentCount > 0
  }

  var hasComments: Bool {
    filteredCommentCount > 0
  }

  /// 当前视频与上游弹幕时长差异（超过 15 秒时在面板给出温和提示）
  func durationMismatchSeconds(videoDuration: TimeInterval) -> Int? {
    guard videoDuration > 60, let dmDur = danmakuVideoDurationSeconds, dmDur > 60 else {
      return nil
    }
    let diff = Int((Double(dmDur) - videoDuration).rounded())
    return abs(diff) >= 15 ? diff : nil
  }

  init(
    coordinator: DanmakuCoordinator,
    store: TheaterStore,
    appearanceStore: DanmakuAppearanceStore = .shared
  ) {
    self.coordinator = coordinator
    self.store = store
    self.appearanceStore = appearanceStore
    self.isEnabled = appearanceStore.isEnabled
    self.lastConfiguration = appearanceStore.configuration
    renderEngine.setEnabled(appearanceStore.isEnabled)
    renderEngine.setConfiguration(appearanceStore.configuration)
  }

  func attachContext(
    _ context: DanmakuLookupContext,
    currentTime: TimeInterval,
    isPlaying: Bool,
    rate: Float
  ) {
    currentContext = context
    lastPlaybackTime = currentTime
    lastIsPlaying = isPlaying
    lastRate = rate
    renderEngine.syncClock(mediaTime: currentTime, isPlaying: isPlaying, rate: rate, force: true)

    guard isEnabled else {
      // 默认或记忆为关闭时，绝不发起任何弹幕网络请求
      return
    }
    guard rawPackage == nil, !didAttemptAutoLoadForCurrentContext else {
      return
    }
    startAutoLoad(for: context)
  }

  func updatePlaybackDuration(_ duration: TimeInterval) {
    guard let ctx = currentContext, ctx.durationSeconds == nil, duration > 0 else { return }
    currentContext = DanmakuLookupContext(
      canonicalID: ctx.canonicalID,
      sourceItemKey: ctx.sourceItemKey,
      title: ctx.title,
      originalTitle: ctx.originalTitle,
      releaseYear: ctx.releaseYear,
      seasonNumber: ctx.seasonNumber,
      episodeNumber: ctx.episodeNumber,
      episodeTitle: ctx.episodeTitle,
      fileName: ctx.fileName,
      fileSizeBytes: ctx.fileSizeBytes,
      durationSeconds: duration
    )
  }

  func setEnabled(_ enabled: Bool) {
    appearanceStore.isEnabled = enabled
    guard isEnabled != enabled else {
      if enabled, rawPackage == nil, !didAttemptAutoLoadForCurrentContext, let ctx = currentContext {
        startAutoLoad(for: ctx)
      }
      return
    }
    isEnabled = enabled
    renderEngine.setEnabled(enabled)
    if enabled {
      renderEngine.syncClock(mediaTime: lastPlaybackTime, isPlaying: lastIsPlaying, rate: lastRate, force: true)
      if rawPackage == nil, !didAttemptAutoLoadForCurrentContext, let ctx = currentContext {
        startAutoLoad(for: ctx)
      }
    }
    timelineVersion &+= 1
  }

  @discardableResult
  func toggleEnabled() -> Bool {
    let next = !isEnabled
    setEnabled(next)
    return next
  }

  func syncPlaybackState(time: TimeInterval, isPlaying: Bool, rate: Float, force: Bool = false) {
    lastPlaybackTime = time
    lastIsPlaying = isPlaying
    lastRate = rate
    let unlockedSeekGate = renderEngine.syncClock(
      mediaTime: time,
      isPlaying: isPlaying,
      rate: rate,
      force: force
    )
    if unlockedSeekGate {
      timelineVersion &+= 1
    }
  }

  func beginSeek(to time: TimeInterval) {
    lastPlaybackTime = time
    renderEngine.beginSeek(to: time)
    timelineVersion &+= 1
  }

  func notifySeek(to time: TimeInterval) {
    lastPlaybackTime = time
    renderEngine.handleSeek(to: time)
    timelineVersion &+= 1
  }

  func applyAppearanceConfiguration(_ config: DanmakuConfiguration) {
    let needsRefilter = config.hasDifferentFilterRules(from: lastConfiguration)
    lastConfiguration = config
    renderEngine.setConfiguration(config)
    if needsRefilter {
      reapplyFilter()
    } else {
      timelineVersion &+= 1
    }
  }

  func adjustTimeOffset(by delta: TimeInterval) {
    setTimeOffset(((timeOffsetSeconds + delta) * 10).rounded() / 10)
  }

  func resetTimeOffset() {
    setTimeOffset(0)
  }

  func setTimeOffset(_ seconds: TimeInterval) {
    let clamped = min(max(seconds, -600), 600)
    timeOffsetSeconds = clamped
    renderEngine.setTimeOffset(clamped)
    timelineVersion &+= 1
    if var binding = currentBinding {
      binding.timeOffsetSeconds = clamped
      currentBinding = binding
      try? store.updateDanmakuTimeOffset(forKey: binding.bindingKey, offsetSeconds: clamped)
    }
  }

  func selectCandidate(_ candidate: DanmakuMatchCandidate) async {
    guard let context = currentContext else { return }
    generation &+= 1
    let currentGen = generation
    loadTask?.cancel()
    loadState = .loading

    do {
      let package = try await coordinator.loadComments(
        commentID: candidate.episodeID,
        animeID: candidate.animeID,
        animeTitle: candidate.animeTitle,
        episodeTitle: candidate.episodeTitle,
        sourceTag: candidate.sourceTag
      )
      guard currentGen == generation else { return }
      let epBinding = persistEpisodeBinding(
        context: context,
        animeID: candidate.animeID,
        animeTitle: candidate.animeTitle,
        episodeID: candidate.episodeID,
        episodeTitle: candidate.episodeTitle,
        sourceTag: candidate.sourceTag ?? package.sourceTag,
        timeOffsetSeconds: candidate.shiftSeconds,
        isManualOverride: true
      )
      applyLoadedPackage(
        package,
        binding: epBinding,
        timeOffset: candidate.shiftSeconds
      )
    } catch is CancellationError {
      return
    } catch let error as RelayClientError {
      guard currentGen == generation else { return }
      handleLoadError(error)
    } catch {
      guard currentGen == generation else { return }
      loadState = .failed(error.localizedDescription)
    }
  }

  func selectManualEpisode(series: DanmakuSeriesDetail, episode: DanmakuEpisode) async {
    guard let context = currentContext else { return }
    generation &+= 1
    let currentGen = generation
    loadTask?.cancel()
    loadState = .loading

    do {
      let package = try await coordinator.loadComments(
        commentID: episode.episodeID,
        animeID: series.animeID,
        animeTitle: series.title,
        episodeTitle: episode.title,
        sourceTag: series.sourceTag
      )
      guard currentGen == generation else { return }
      let epBinding = persistEpisodeBinding(
        context: context,
        animeID: series.animeID,
        animeTitle: series.title,
        episodeID: episode.episodeID,
        episodeTitle: episode.title,
        sourceTag: series.sourceTag ?? package.sourceTag,
        timeOffsetSeconds: 0,
        isManualOverride: true
      )
      // 同步写入 Level 1 季级绑定并自动反推集号偏移
      if let seriesKey = context.seriesBindingKey,
         let currentEp = context.episodeNumber,
         let parsedEp = episode.parsedEpisodeNumber
      {
        let seriesBinding = DanmakuBinding(
          bindingKey: seriesKey,
          scope: .series,
          canonicalKey: context.canonicalID?.storageKey,
          animeID: series.animeID,
          animeTitle: series.title,
          episodeID: nil,
          episodeTitle: nil,
          sourceTag: series.sourceTag ?? package.sourceTag,
          timeOffsetSeconds: 0,
          episodeNumberOffset: parsedEp - currentEp,
          isManualOverride: true
        )
        try? store.upsertDanmakuBinding(seriesBinding)
      }
      applyLoadedPackage(package, binding: epBinding, timeOffset: 0)
    } catch is CancellationError {
      return
    } catch let error as RelayClientError {
      guard currentGen == generation else { return }
      handleLoadError(error)
    } catch {
      guard currentGen == generation else { return }
      loadState = .failed(error.localizedDescription)
    }
  }

  func searchSeries(keyword: String) async {
    let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      searchResults = []
      searchErrorMessage = nil
      return
    }
    isSearching = true
    searchErrorMessage = nil
    selectedSearchSeriesDetail = nil
    defer { isSearching = false }
    do {
      searchResults = try await coordinator.searchSeries(keyword: trimmed)
    } catch {
      searchErrorMessage = error.localizedDescription
    }
  }

  func loadSeriesDetail(animeID: Int) async {
    isLoadingSeriesDetail = true
    searchErrorMessage = nil
    defer { isLoadingSeriesDetail = false }
    do {
      selectedSearchSeriesDetail = try await coordinator.fetchSeriesDetail(animeID: animeID)
    } catch {
      searchErrorMessage = error.localizedDescription
    }
  }

  func rematchClearingBinding() {
    guard let context = currentContext else { return }
    try? store.deleteDanmakuBinding(forKey: context.episodeBindingKey)
    if let seriesKey = context.seriesBindingKey {
      try? store.deleteDanmakuBinding(forKey: seriesKey)
    }
    currentBinding = nil
    rawPackage = nil
    totalLoadedCount = 0
    filteredCommentCount = 0
    danmakuVideoDurationSeconds = nil
    timeOffsetSeconds = 0
    renderEngine.clear()
    renderEngine.setTimeOffset(0)
    timelineVersion &+= 1
    didAttemptAutoLoadForCurrentContext = false
    if isEnabled {
      startAutoLoad(for: context)
    } else {
      loadState = .idle
    }
  }

  func resetForEpisodeSwitch() {
    generation &+= 1
    loadTask?.cancel()
    loadTask = nil
    filterTask?.cancel()
    filterTask = nil
    currentContext = nil
    rawPackage = nil
    currentBinding = nil
    candidates = []
    searchSuggestions = []
    selectedSearchSeriesDetail = nil
    totalLoadedCount = 0
    filteredCommentCount = 0
    danmakuVideoDurationSeconds = nil
    timeOffsetSeconds = 0
    didAttemptAutoLoadForCurrentContext = false
    loadState = .idle
    renderEngine.clear()
    renderEngine.setTimeOffset(0)
    timelineVersion &+= 1
  }

  func shutdown() {
    generation &+= 1
    loadTask?.cancel()
    loadTask = nil
    filterTask?.cancel()
    filterTask = nil
    rawPackage = nil
    filteredCommentCount = 0
    totalLoadedCount = 0
    renderEngine.clear()
    timelineVersion &+= 1
  }

  // MARK: - Private

  private func startAutoLoad(for context: DanmakuLookupContext) {
    didAttemptAutoLoadForCurrentContext = true
    generation &+= 1
    let currentGen = generation
    loadTask?.cancel()
    loadState = .loading

    let episodeBinding = try? store.danmakuBinding(forKey: context.episodeBindingKey)
    let seriesBinding = context.seriesBindingKey.flatMap { try? store.danmakuBinding(forKey: $0) }

    loadTask = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let outcome = try await self.coordinator.resolve(
          context: context,
          episodeBinding: episodeBinding,
          seriesBinding: seriesBinding
        )
        guard !Task.isCancelled, currentGen == self.generation else { return }

        self.candidates = outcome.candidates
        self.searchSuggestions = outcome.searchSuggestions
        if let result = outcome.result {
          let bindingToUse: DanmakuBinding
          if let existing = episodeBinding, result.matchLevel == .episodeBinding {
            bindingToUse = existing
          } else {
            bindingToUse = DanmakuBinding(
              bindingKey: context.episodeBindingKey,
              scope: .episode,
              canonicalKey: context.canonicalID?.storageKey,
              animeID: result.resolvedAnimeID ?? 0,
              animeTitle: result.resolvedAnimeTitle ?? context.title,
              episodeID: result.resolvedEpisodeID,
              episodeTitle: result.resolvedEpisodeTitle,
              sourceTag: result.resolvedSourceTag,
              timeOffsetSeconds: result.timeOffsetSeconds,
              episodeNumberOffset: 0,
              isManualOverride: false
            )
          }
          self.applyLoadedPackage(
            result.package,
            binding: bindingToUse,
            timeOffset: result.timeOffsetSeconds
          )
        } else {
          self.loadState = .unmatched
        }
      } catch is CancellationError {
        return
      } catch let error as RelayClientError {
        guard !Task.isCancelled, currentGen == self.generation else { return }
        self.handleLoadError(error)
      } catch {
        guard !Task.isCancelled, currentGen == self.generation else { return }
        self.loadState = .failed(error.localizedDescription)
      }
    }
  }

  private func applyLoadedPackage(
    _ package: DanmakuCommentPackage,
    binding: DanmakuBinding,
    timeOffset: Double
  ) {
    rawPackage = package
    currentBinding = binding
    timeOffsetSeconds = timeOffset
    danmakuVideoDurationSeconds = package.videoDurationSeconds
    totalLoadedCount = package.comments.count
    renderEngine.setTimeOffset(timeOffset)
    reapplyFilter()
  }

  private func reapplyFilter() {
    guard let package = rawPackage else {
      filteredCommentCount = 0
      renderEngine.clear()
      return
    }
    let config = appearanceStore.configuration
    let label = package.displayLabel
    let currentGen = generation
    filterTask?.cancel()
    filterTask = Task { @MainActor [weak self] in
      let filtered = await Task.detached(priority: .userInitiated) {
        DanmakuFilterEngine.filter(package.comments, config: config)
      }.value
      guard !Task.isCancelled, let self, currentGen == self.generation else { return }
      let timeline = DanmakuTimeline(
        comments: filtered,
        videoDurationSeconds: package.videoDurationSeconds,
        sourceLabel: label
      )
      self.filteredCommentCount = filtered.count
      self.loadState = .loaded(count: filtered.count, label: label)
      self.renderEngine.setTimeline(timeline)
      self.renderEngine.syncClock(
        mediaTime: self.lastPlaybackTime,
        isPlaying: self.lastIsPlaying,
        rate: self.lastRate,
        force: true
      )
      self.timelineVersion &+= 1
    }
  }

  private func persistEpisodeBinding(
    context: DanmakuLookupContext,
    animeID: Int,
    animeTitle: String,
    episodeID: Int,
    episodeTitle: String,
    sourceTag: String?,
    timeOffsetSeconds: Double,
    isManualOverride: Bool
  ) -> DanmakuBinding {
    let binding = DanmakuBinding(
      bindingKey: context.episodeBindingKey,
      scope: .episode,
      canonicalKey: context.canonicalID?.storageKey,
      animeID: animeID,
      animeTitle: animeTitle,
      episodeID: episodeID,
      episodeTitle: episodeTitle,
      sourceTag: sourceTag,
      timeOffsetSeconds: timeOffsetSeconds,
      episodeNumberOffset: 0,
      isManualOverride: isManualOverride
    )
    try? store.upsertDanmakuBinding(binding)
    return binding
  }

  private func handleLoadError(_ error: RelayClientError) {
    switch error {
    case .danmuUnavailable:
      loadState = .unavailable(L10n.t("Danmaku relay is not enabled"))
    case let .rateLimited(retry):
      if let retry {
        loadState = .failed(L10n.format("Rate limited, retry in %llds", retry))
      } else {
        loadState = .failed(L10n.t("Rate limited, please try again later"))
      }
    default:
      loadState = .failed(error.localizedDescription)
    }
  }
}
