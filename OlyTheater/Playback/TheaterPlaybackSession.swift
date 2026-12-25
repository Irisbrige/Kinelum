import CoreGraphics
import Foundation
import Observation
import OlyPlaybackCore
import OlyPlaybackModel
import OSLog

private nonisolated let playbackLogger = Logger(subsystem: "com.irisbrige.OlyTheater", category: "playback")

/// 一次完整的影院播放上下文，供播放器界面展示与播放内无缝切源
struct PlaybackLaunchRequest: Identifiable {
  let id = UUID()
  let media: MediaDetail
  let seasonNumber: Int?
  let episodeNumber: Int?
  let episodeTitle: String?
  let seasonEpisodes: [EpisodeDetail]
  let initialStream: ResolvedStream
  let availableStreams: [ResolvedStream]

  init(
    media: MediaDetail,
    seasonNumber: Int?,
    episodeNumber: Int?,
    episodeTitle: String?,
    seasonEpisodes: [EpisodeDetail] = [],
    initialStream: ResolvedStream,
    availableStreams: [ResolvedStream]
  ) {
    self.media = media
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.episodeTitle = episodeTitle
    self.seasonEpisodes = seasonEpisodes
    self.initialStream = initialStream
    self.availableStreams = availableStreams
  }
}

/// 影院级播放会话编排器：
/// - 封装 OlyPlaybackCore 三层硬解引擎（HybridPlaybackEngine）
/// - 支持播放内无缝切换不同 Emby 源（携带当前播放时间点断点续播）
/// - 自动读写以 CanonicalMediaID 为主键的跨源统一进度，并双向回写当前 Emby 服务器
@Observable
@MainActor
final class TheaterPlaybackSession {
  let id = UUID()
  let engine: any PlaybackEngine
  let launchRequest: PlaybackLaunchRequest

  var currentSeasonNumber: Int?
  var currentEpisodeNumber: Int?
  var currentEpisodeTitle: String?
  var seasonEpisodes: [EpisodeDetail]
  var activeStream: ResolvedStream
  var availableStreams: [ResolvedStream]
  var upNextEpisode: EpisodeDetail?
  var upNextCountdownSeconds: Int?
  var isUpNextDismissed: Bool = false
  var activeIntroRange: ClosedRange<TimeInterval>?
  var state: PlaybackState = .idle
  var currentTime: TimeInterval = 0
  var duration: TimeInterval = 0
  var bufferedTime: TimeInterval = 0
  var networkDownloadBytesPerSecond: Double?
  var playbackRate: Float = 1.0
  var volume: Float = 1.0
  var isMuted: Bool = false
  var rotation: VideoRotation = .degrees0
  var isHorizontallyMirrored: Bool = false
  var fillsContainer: Bool = false
  var metadata: MediaMetadata?
  var decodingInfo: PlaybackDecodingInfo?
  var audioTracks: [MediaTrack] = []
  var selectedAudioTrackID: String?
  var embeddedSubtitleTracks: [MediaTrack] = []
  var selectedEmbeddedSubtitleTrackID: String?
  var externalSubtitles: [ExternalSubtitleOption] = []
  var selectedExternalSubtitleID: String?
  var activeSubtitleCues: [SubtitleCue] = []
  var isChromeVisible: Bool = true
  var isSwitchingSource: Bool = false
  var errorMessage: String?

  private var isPointerInsideWindow: Bool = true
  private var isHoveringControls: Bool = false
  private var isInteractingWithControls: Bool = false
  private var isEpisodeSidebarOpen: Bool = false

  var displayTitle: String {
    if let s = currentSeasonNumber, let e = currentEpisodeNumber {
      let epSuffix = currentEpisodeTitle.map { " · \($0)" } ?? ""
      return "\(launchRequest.media.title) — S\(s)·E\(e)\(epSuffix)"
    }
    return launchRequest.media.title
  }

  var nextEpisode: EpisodeDetail? {
    guard let s = currentSeasonNumber, let e = currentEpisodeNumber else { return nil }
    return seasonEpisodes.first(where: { $0.seasonNumber == s && $0.episodeNumber == e + 1 })
  }

  var backupStreams: [ResolvedStream] {
    availableStreams.filter { $0.id != activeStream.id }
  }

  /// 当前播放时间位于片头区间时，返回可一键跳转的片头结束时间点
  var activeSkipIntroTarget: TimeInterval? {
    guard let range = activeIntroRange,
          currentTime >= range.lowerBound,
          currentTime < range.upperBound - 1.5
    else { return nil }
    return range.upperBound
  }

  private let container: AppContainer
  private var activeTicket: PlaybackTicket?
  private var activeSourceConfig: MediaSourceConfig?
  private var activeSourceSecret: MediaSourceSecret?
  private var subtitleTimelines: [String: SubtitleTimeline] = [:]
  private var directEmbeddedSubtitleCues: [SubtitleCue] = []
  private var lastPersistedTime: TimeInterval = -100
  private var lastReportedAt: Date = .distantPast
  private var chromeHideTask: Task<Void, Never>?
  private var upNextTask: Task<Void, Never>?
  private var isClosed = false

  init(
    launchRequest: PlaybackLaunchRequest,
    container: AppContainer,
    engine: (any PlaybackEngine)? = nil
  ) {
    self.launchRequest = launchRequest
    self.currentSeasonNumber = launchRequest.seasonNumber
    self.currentEpisodeNumber = launchRequest.episodeNumber
    self.currentEpisodeTitle = launchRequest.episodeTitle
    self.seasonEpisodes = launchRequest.seasonEpisodes
    self.activeStream = launchRequest.initialStream
    self.availableStreams = launchRequest.availableStreams
    self.container = container
    self.engine = engine ?? HybridPlaybackEngine()
    bindEngineCallbacks()
  }

  func start() async {
    let saved = try? container.store.progress(
      for: launchRequest.media.canonicalID,
      season: currentSeasonNumber,
      episode: currentEpisodeNumber
    )
    let resumeAt: TimeInterval? = {
      guard let saved, !saved.isWatched, saved.positionSeconds > 5 else { return nil }
      return saved.positionSeconds
    }()
    await loadStream(activeStream, startTime: resumeAt)
  }

  /// 播放内切换剧集单集（优先沿用当前正在播放的 Emby 服务器）
  func switchEpisode(to episode: EpisodeDetail) async {
    cancelUpNext()
    isUpNextDismissed = false
    isSwitchingSource = true
    defer { isSwitchingSource = false }

    await reportRemoteProgress(event: .stopped, isPaused: true)
    persistProgress(force: true)

    let preferredID = activeStream.sourceID
    let pairs = await container.loadEnabledSourceCredentials()
    let streamSeq = await container.sourceAggregator.resolveStreams(
      context: launchRequest.media.lookupContext,
      season: episode.seasonNumber,
      episode: episode.episodeNumber,
      sources: pairs,
      preferredSourceID: preferredID
    )
    var latestStreams: [ResolvedStream] = []
    for await snap in streamSeq {
      latestStreams = snap.streams
      if snap.isFinished { break }
    }

    guard let targetStream = latestStreams.first else {
      errorMessage = L10n.format("No matching stream found for S%lld·E%lld.", episode.seasonNumber, episode.episodeNumber)
      return
    }

    currentSeasonNumber = episode.seasonNumber
    currentEpisodeNumber = episode.episodeNumber
    currentEpisodeTitle = episode.name
    availableStreams = latestStreams
    activeStream = targetStream
    lastPersistedTime = -100

    let saved = try? container.store.progress(
      for: launchRequest.media.canonicalID,
      season: episode.seasonNumber,
      episode: episode.episodeNumber
    )
    let resumeAt: TimeInterval? = (saved != nil && !saved!.isWatched && saved!.positionSeconds > 5)
      ? saved!.positionSeconds
      : nil
    await loadStream(targetStream, startTime: resumeAt, autoPlay: true)
  }

  func skipIntro() async {
    guard let target = activeSkipIntroTarget else { return }
    await seek(to: target, precise: true)
  }

  func cancelUpNext() {
    upNextTask?.cancel()
    upNextTask = nil
    upNextEpisode = nil
    upNextCountdownSeconds = nil
    isUpNextDismissed = true
  }

  /// 播放内无缝切换至另一个可用 Emby 播放源（保持当前播放时间点续播）
  func switchStream(to newStream: ResolvedStream) async {
    guard newStream.id != activeStream.id else { return }
    let resumePosition = currentTime > 2 ? currentTime : nil
    let wasPlaying = state == .playing || state == .loading
    isSwitchingSource = true
    defer { isSwitchingSource = false }

    await reportRemoteProgress(event: .stopped, isPaused: true)
    activeStream = newStream
    await loadStream(newStream, startTime: resumePosition, autoPlay: wasPlaying)
  }

  func togglePlayPause() {
    if state == .playing {
      engine.pause()
      persistProgress(force: true)
      Task { await reportRemoteProgress(event: .paused, isPaused: true) }
    } else {
      engine.play()
      Task { await reportRemoteProgress(event: .progress, isPaused: false) }
    }
    notifyUserActivity()
  }

  func seek(to time: TimeInterval, precise: Bool = false) async {
    let clamped = duration > 0 ? min(max(time, 0), duration) : max(time, 0)
    await engine.seek(to: clamped, precise: precise)
    updateSubtitleCues(at: clamped)
    persistProgress(force: true)
    await reportRemoteProgress(event: .progress, isPaused: state != .playing)
    notifyUserActivity()
  }

  func skip(by delta: TimeInterval) async {
    await seek(to: currentTime + delta, precise: false)
  }

  func setRate(_ rate: Float) {
    playbackRate = rate
    engine.setRate(rate)
    notifyUserActivity()
  }

  func setVolume(_ newVolume: Float) {
    let clamped = min(max(newVolume, 0), 1)
    volume = clamped
    engine.setVolume(clamped)
    if clamped > 0.001, isMuted {
      isMuted = false
      engine.setMuted(false)
    } else if clamped <= 0.001, !isMuted {
      isMuted = true
      engine.setMuted(true)
    }
    notifyUserActivity()
  }

  func toggleMute() {
    isMuted.toggle()
    if !isMuted, volume <= 0.001 {
      volume = 0.5
      engine.setVolume(0.5)
    }
    engine.setMuted(isMuted)
    notifyUserActivity()
  }

  func toggleHorizontalMirror() {
    isHorizontallyMirrored.toggle()
    engine.setHorizontalMirror(isHorizontallyMirrored)
    notifyUserActivity()
  }

  func toggleFillMode() {
    fillsContainer.toggle()
    engine.setVideoFillMode(fillsContainer)
    notifyUserActivity()
  }

  func refreshDecodingInfo() {
    decodingInfo = engine.decodingInfo
  }

  var activeDecodingInfo: PlaybackDecodingInfo {
    decodingInfo ?? engine.decodingInfo
  }

  func selectAudioTrack(id: String?) {
    engine.selectAudioTrack(id: id)
    selectedAudioTrackID = engine.selectedAudioTrackID
  }

  func selectEmbeddedSubtitle(id: String?) {
    selectedExternalSubtitleID = nil
    directEmbeddedSubtitleCues = []
    activeSubtitleCues = []
    engine.selectEmbeddedSubtitleTrack(id: id)
    selectedEmbeddedSubtitleTrackID = engine.selectedEmbeddedSubtitleTrackID
  }

  func selectExternalSubtitle(_ option: ExternalSubtitleOption?) async {
    guard let option else {
      selectedExternalSubtitleID = nil
      directEmbeddedSubtitleCues = []
      activeSubtitleCues = []
      return
    }
    engine.selectEmbeddedSubtitleTrack(id: nil)
    selectedEmbeddedSubtitleTrackID = nil
    directEmbeddedSubtitleCues = []
    selectedExternalSubtitleID = option.id

    if subtitleTimelines[option.id] == nil {
      await downloadAndParseSubtitle(option)
    }
    updateSubtitleCues(at: currentTime)
  }

  func notifyUserActivity() {
    isChromeVisible = true
    scheduleChromeAutoHide(after: 2.0)
  }

  /// iOS 单击画面时切换控制层显隐：播放中已显示则立即收起，否则唤出并开启自动隐藏
  func toggleChromeVisibility() {
    if state == .playing, isChromeVisible, !isInteractingWithControls, !isEpisodeSidebarOpen {
      chromeHideTask?.cancel()
      chromeHideTask = nil
      isChromeVisible = false
    } else {
      notifyUserActivity()
    }
  }

  func handlePointerHoverChanged(_ inside: Bool) {
    isPointerInsideWindow = inside
    if inside {
      notifyUserActivity()
    } else {
      isHoveringControls = false
      scheduleChromeAutoHide(after: 0.22)
    }
  }

  func setControlsHovering(_ hovering: Bool) {
    isHoveringControls = hovering
    if hovering {
      isChromeVisible = true
      chromeHideTask?.cancel()
      chromeHideTask = nil
    } else {
      scheduleChromeAutoHide(after: isPointerInsideWindow ? 1.4 : 0.22)
    }
  }

  func setInteractingWithControls(_ interacting: Bool) {
    isInteractingWithControls = interacting
    if interacting {
      isChromeVisible = true
      chromeHideTask?.cancel()
      chromeHideTask = nil
    } else {
      scheduleChromeAutoHide(after: isPointerInsideWindow ? 1.6 : 0.22)
    }
  }

  func setEpisodeSidebarOpen(_ open: Bool) {
    isEpisodeSidebarOpen = open
    if open {
      chromeHideTask?.cancel()
      chromeHideTask = nil
    } else {
      scheduleChromeAutoHide(after: isPointerInsideWindow ? 1.6 : 0.22)
    }
  }

  private func scheduleChromeAutoHide(after delay: TimeInterval) {
    chromeHideTask?.cancel()
    chromeHideTask = nil
    guard state == .playing,
          !isHoveringControls,
          !isInteractingWithControls,
          !isEpisodeSidebarOpen
    else { return }
    chromeHideTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(Int((delay * 1000).rounded())))
      guard !Task.isCancelled,
            let self,
            self.state == .playing,
            !self.isHoveringControls,
            !self.isInteractingWithControls,
            !self.isEpisodeSidebarOpen
      else { return }
      self.isChromeVisible = false
    }
  }

  func close() {
    guard !isClosed else { return }
    isClosed = true
    chromeHideTask?.cancel()
    upNextTask?.cancel()
    container.sleepAssertionManager.removeSession(id)
    persistProgress(force: true)
    let config = activeSourceConfig
    let secret = activeSourceSecret
    let ticket = activeTicket
    let finalTime = currentTime
    let finalDuration = duration
    let registry = container.sourceRegistry
    engine.stopAndUnload()

    if let config, let secret, let ticket,
       let provider = registry.provider(for: config.kind)
    {
      let report = PlaybackProgressReport(
        remoteItemID: ticket.stream.remoteItemID,
        mediaSourceID: ticket.stream.mediaSourceID,
        playSessionID: ticket.playSessionID,
        positionSeconds: finalTime,
        durationSeconds: finalDuration,
        isPaused: true,
        event: .stopped
      )
      Task.detached {
        await provider.reportPlaybackProgress(report, config: config, secret: secret)
      }
    }
  }

  // MARK: - Private

  private func loadStream(
    _ stream: ResolvedStream,
    startTime: TimeInterval?,
    autoPlay: Bool = true
  ) async {
    errorMessage = nil
    state = .loading
    networkDownloadBytesPerSecond = 0

    do {
      guard let provider = container.sourceRegistry.provider(for: stream.sourceKind) else {
        throw SourceAggregatorError.unsupportedProtocol(stream.sourceKind.rawValue)
      }
      let allConfigs = try container.store.fetchSources()
      guard let config = allConfigs.first(where: { $0.id == stream.sourceID }),
            let secret = try await container.store.loadSecret(for: stream.sourceID)
      else {
        throw EmbyAPIError.unauthorized
      }

      let ticket = try await provider.buildPlaybackTicket(for: stream, config: config, secret: secret)
      activeTicket = ticket
      activeSourceConfig = config
      activeSourceSecret = secret
      externalSubtitles = ticket.externalSubtitles
      activeIntroRange = ticket.introRange

      playbackLogger.info(
        "Loading stream \(stream.sourceName, privacy: .public) / \(stream.displayLabel, privacy: .public) at \(startTime ?? 0, privacy: .public)s"
      )

      let loadedMeta = try await engine.load(
        source: ticket.playbackSource,
        initialRotation: rotation,
        startTime: startTime
      )
      metadata = loadedMeta
      decodingInfo = engine.decodingInfo
      duration = max(loadedMeta.duration, engine.duration)
      audioTracks = engine.audioTracks
      selectedAudioTrackID = engine.selectedAudioTrackID
      embeddedSubtitleTracks = engine.embeddedSubtitleTracks
      selectedEmbeddedSubtitleTrackID = engine.selectedEmbeddedSubtitleTrackID
      if activeIntroRange == nil {
        activeIntroRange = Self.detectIntroRange(from: engine.chapters)
      }

      if autoPlay {
        engine.play()
        await reportRemoteProgress(event: .started, isPaused: false)
      }
      notifyUserActivity()
    } catch let playbackError as PlaybackError {
      errorMessage = playbackError.localizedMessage
      state = .failed(playbackError)
      playbackLogger.error("Playback failed: \(playbackError.localizedMessage, privacy: .public)")
    } catch {
      errorMessage = error.localizedDescription
      state = .failed(.networkFailure(error.localizedDescription))
      playbackLogger.error("Stream ticket failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  private func bindEngineCallbacks() {
    engine.onStateChange = { [weak self] newState in
      guard let self else { return }
      self.state = newState
      self.container.sleepAssertionManager.setSession(self.id, isPlaying: newState.isActivePlayback)
      switch newState {
      case let .failed(err):
        self.errorMessage = err.localizedMessage
      case .loading:
        self.errorMessage = nil
      case .ready:
        self.errorMessage = nil
        self.decodingInfo = self.engine.decodingInfo
      case .playing:
        self.errorMessage = nil
        self.decodingInfo = self.engine.decodingInfo
        self.scheduleChromeAutoHide(after: self.isPointerInsideWindow ? 2.0 : 0.22)
      case .idle, .paused, .ended:
        self.chromeHideTask?.cancel()
        self.chromeHideTask = nil
        self.isChromeVisible = true
      }
    }
    engine.onVideoDisplaySizeUpdate = { [weak self] _ in
      guard let self else { return }
      self.decodingInfo = self.engine.decodingInfo
    }
    engine.onTimeUpdate = { [weak self] time in
      guard let self else { return }
      self.currentTime = time
      self.updateSubtitleCues(at: time)
      self.persistProgress(force: false)
      self.evaluateUpNextTrigger(at: time)
      if Date.now.timeIntervalSince(self.lastReportedAt) >= 15 {
        self.lastReportedAt = .now
        Task { await self.reportRemoteProgress(event: .progress, isPaused: self.state != .playing) }
      }
    }
    engine.onDurationUpdate = { [weak self] dur in
      self?.duration = dur
    }
    engine.onBufferedTimeUpdate = { [weak self] buffered in
      self?.bufferedTime = buffered
    }
    engine.onNetworkSpeedUpdate = { [weak self] bytesPerSecond in
      self?.networkDownloadBytesPerSecond = bytesPerSecond
    }
    engine.onEmbeddedSubtitleCuesUpdate = { [weak self] cues in
      guard let self else { return }
      self.directEmbeddedSubtitleCues = cues
      if self.selectedExternalSubtitleID == nil {
        self.activeSubtitleCues = cues
      }
    }
    engine.onEnded = { [weak self] in
      guard let self else { return }
      self.persistProgress(force: true)
      Task { await self.reportRemoteProgress(event: .stopped, isPaused: true) }
      self.triggerUpNextIfEligible(countdownSeconds: 5)
    }
  }

  private func evaluateUpNextTrigger(at time: TimeInterval) {
    guard duration > 60, !isUpNextDismissed, upNextEpisode == nil else { return }
    if let creditsStart = activeTicket?.creditsStart, creditsStart > 30, time >= creditsStart {
      triggerUpNextIfEligible(countdownSeconds: 10)
      return
    }
    let remaining = duration - time
    if remaining <= 20 && remaining > 0 {
      triggerUpNextIfEligible(countdownSeconds: 10)
    }
  }

  private func triggerUpNextIfEligible(countdownSeconds: Int) {
    let autoPlayEnabled = UserDefaults.standard.object(forKey: TheaterSettingsKey.autoPlayNextEpisode) as? Bool
      ?? TheaterSettingsDefaults.autoPlayNextEpisode
    guard autoPlayEnabled, !isUpNextDismissed, upNextEpisode == nil, let next = nextEpisode else { return }

    upNextEpisode = next
    upNextCountdownSeconds = countdownSeconds
    upNextTask?.cancel()
    upNextTask = Task { @MainActor [weak self] in
      var left = countdownSeconds
      while left > 0 {
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, let self else { return }
        left -= 1
        self.upNextCountdownSeconds = left
      }
      guard !Task.isCancelled, let self else { return }
      await self.switchEpisode(to: next)
    }
  }

  private func persistProgress(force: Bool) {
    guard duration > 0 else { return }
    if !force && abs(currentTime - lastPersistedTime) < 10 {
      return
    }
    lastPersistedTime = currentTime
    _ = try? container.store.upsertProgress(
      canonicalID: launchRequest.media.canonicalID,
      season: currentSeasonNumber,
      episode: currentEpisodeNumber,
      positionSeconds: currentTime,
      durationSeconds: duration,
      sourceID: activeStream.sourceID,
      titleSnapshot: launchRequest.media.title,
      episodeTitleSnapshot: currentEpisodeTitle,
      backdropPathSnapshot: launchRequest.media.backdropPath,
      posterPathSnapshot: launchRequest.media.posterPath
    )
  }

  nonisolated static func detectIntroRange(from chapters: [ChapterMark]) -> ClosedRange<TimeInterval>? {
    for chapter in chapters {
      let lower = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if lower == "intro" || lower == "opening" || lower == "op" || lower.contains("opening credits") || lower.contains("片头") {
        if chapter.endTime > chapter.startTime + 5 && (chapter.endTime - chapter.startTime) <= 210 {
          return chapter.startTime...chapter.endTime
        }
      }
    }
    return nil
  }

  private func reportRemoteProgress(event: PlaybackReportEvent, isPaused: Bool) async {
    guard let config = activeSourceConfig,
          let secret = activeSourceSecret,
          let ticket = activeTicket,
          let provider = container.sourceRegistry.provider(for: config.kind)
    else { return }
    let report = PlaybackProgressReport(
      remoteItemID: ticket.stream.remoteItemID,
      mediaSourceID: ticket.stream.mediaSourceID,
      playSessionID: ticket.playSessionID,
      positionSeconds: currentTime,
      durationSeconds: duration,
      isPaused: isPaused,
      event: event
    )
    await provider.reportPlaybackProgress(report, config: config, secret: secret)
  }

  private func downloadAndParseSubtitle(_ option: ExternalSubtitleOption) async {
    var request = URLRequest(url: option.url)
    request.timeoutInterval = 10
    for (k, v) in option.httpHeaders {
      request.setValue(v, forHTTPHeaderField: k)
    }
    guard let (data, _) = try? await URLSession.shared.data(for: request),
          let text = try? SubtitleLoader.decodeString(from: data)
    else { return }
    let cues: [SubtitleCue]? = (option.format == "vtt" || text.hasPrefix("WEBVTT"))
      ? (try? WebVTTParser.parse(text))
      : (try? SRTParser.parse(text))
    if let cues {
      subtitleTimelines[option.id] = SubtitleTimeline(cues: cues)
    }
  }

  private func updateSubtitleCues(at time: TimeInterval) {
    if let id = selectedExternalSubtitleID,
       let timeline = subtitleTimelines[id]
    {
      activeSubtitleCues = timeline.activeCues(at: time)
      return
    }
    if selectedEmbeddedSubtitleTrackID != nil || !directEmbeddedSubtitleCues.isEmpty {
      if activeSubtitleCues != directEmbeddedSubtitleCues {
        activeSubtitleCues = directEmbeddedSubtitleCues
      }
      return
    }
    if !activeSubtitleCues.isEmpty {
      activeSubtitleCues = []
    }
  }
}
