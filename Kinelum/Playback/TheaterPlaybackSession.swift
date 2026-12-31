import CoreGraphics
import Foundation
import Observation
import KineCore
import KineModel
import OSLog

private nonisolated let playbackLogger = Logger(subsystem: "com.irisbrige.Kinelum", category: "playback")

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
  /// true 表示关联 TMDB 标准目录；false 表示未刮削直览视频（不写本地假 TMDB 进度，仅向源端上报）
  let isCatalogBacked: Bool

  init(
    media: MediaDetail,
    seasonNumber: Int?,
    episodeNumber: Int?,
    episodeTitle: String?,
    seasonEpisodes: [EpisodeDetail] = [],
    initialStream: ResolvedStream,
    availableStreams: [ResolvedStream],
    isCatalogBacked: Bool = true
  ) {
    self.media = media
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.episodeTitle = episodeTitle
    self.seasonEpisodes = seasonEpisodes
    self.initialStream = initialStream
    self.availableStreams = availableStreams
    self.isCatalogBacked = isCatalogBacked
  }
}

/// 影院级播放会话编排器：
/// - 封装 KineCore 三层硬解引擎（HybridPlaybackEngine）
/// - 支持播放内无缝切换不同 Emby 源（携带当前播放时间点断点续播）
/// - 支持 PiP、画面旋转、镜像截图、逐帧步进、缩略图预览、外挂/本地字幕、跨集轨道记忆与跨季选集连播
/// - 自动读写以 CanonicalMediaID 为主键的跨源统一进度，并双向回写当前 Emby 服务器
@Observable
@MainActor
final class TheaterPlaybackSession {
  let id = UUID()
  let engine: any PlaybackEngine
  let launchRequest: PlaybackLaunchRequest
  let danmaku: DanmakuSessionController

  var currentSeasonNumber: Int?
  var currentEpisodeNumber: Int?
  var currentEpisodeTitle: String?
  var seasonEpisodes: [EpisodeDetail]
  var displayedSeasonNumber: Int?
  var displayedSeasonEpisodes: [EpisodeDetail]
  var isLoadingSeason: Bool = false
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
  var isPictureInPictureSupported: Bool = false
  var isPictureInPictureActive: Bool = false
  var thumbnailGenerator: ThumbnailGenerator?
  var metadata: MediaMetadata?
  var decodingInfo: PlaybackDecodingInfo?
  var audioTracks: [MediaTrack] = []
  var selectedAudioTrackID: String?
  var embeddedSubtitleTracks: [MediaTrack] = []
  var selectedEmbeddedSubtitleTrackID: String?
  var selectedSecondaryEmbeddedSubtitleTrackID: String?
  var externalSubtitles: [ExternalSubtitleOption] = []
  var selectedExternalSubtitleID: String?
  var selectedSecondaryExternalSubtitleID: String?
  var isSubtitleVisible: Bool = true
  var subtitleOffsetSeconds: TimeInterval = 0
  var activeSubtitleCues: [SubtitleCue] = []
  var activeSecondarySubtitleCues: [SubtitleCue] = []
  var isChromeVisible: Bool = true
  var isSwitchingSource: Bool = false
  var osdMessage: TheaterOSDMessage?
  var errorMessage: String?
  var shouldDismissAfterPlaybackEnd: Bool = false
  var isWindowFullScreen: Bool = false
  var toggleVideoInfoTrigger: Int = 0
  var toggleEpisodeSidebarTrigger: Int = 0
  var toggleSubtitleSettingsTrigger: Int = 0
  var presentSubtitleImporterTrigger: Int = 0
  @ObservationIgnored var onRequestToggleFullScreen: (() -> Void)?
  @ObservationIgnored var onBecomeKeyWindow: (() -> Void)?
  #if os(iOS)
  var pendingScreenshotShareItem: ScreenshotShareItem?
  #endif

  func requestToggleFullScreen() {
    onRequestToggleFullScreen?()
  }

  func requestToggleVideoInfo() {
    toggleVideoInfoTrigger &+= 1
  }

  func requestToggleEpisodeSidebar() {
    toggleEpisodeSidebarTrigger &+= 1
  }

  func requestToggleSubtitleSettings() {
    toggleSubtitleSettingsTrigger &+= 1
  }

  func requestPresentSubtitleImporter() {
    presentSubtitleImporterTrigger &+= 1
  }

  private var isPointerInsideWindow: Bool = true
  private var isHoveringControls: Bool = false
  private var isInteractingWithControls: Bool = false
  private var isEpisodeSidebarOpen: Bool = false
  private var isSubtitleSettingsOpen: Bool = false
  private var isSubtitleMenuOpen: Bool = false
  private var isDanmakuMenuOpen: Bool = false

  var availableSeasons: [SeasonSummary] {
    launchRequest.media.seasons
  }

  var displayTitle: String {
    if let s = currentSeasonNumber, let e = currentEpisodeNumber {
      let epSuffix = currentEpisodeTitle.map { " · \($0)" } ?? ""
      return "\(launchRequest.media.title) — S\(s)·E\(e)\(epSuffix)"
    }
    return launchRequest.media.title
  }

  var imageLoader: PosterImageLoader {
    container.imageLoader
  }

  var previousEpisode: EpisodeDetail? {
    guard let s = currentSeasonNumber, let e = currentEpisodeNumber else { return nil }
    return seasonEpisodes.first(where: { $0.seasonNumber == s && $0.episodeNumber == e - 1 })
  }

  var nextEpisode: EpisodeDetail? {
    guard let s = currentSeasonNumber, let e = currentEpisodeNumber else { return nil }
    if let sameSeason = seasonEpisodes.first(where: { $0.seasonNumber == s && $0.episodeNumber == e + 1 }) {
      return sameSeason
    }
    return resolvedCrossSeasonNextEpisode
  }

  var backupStreams: [ResolvedStream] {
    availableStreams.filter { $0.id != activeStream.id }
  }

  var serverSubtitles: [ExternalSubtitleOption] {
    externalSubtitles.filter { !$0.isLocalFile }
  }

  var localSubtitles: [ExternalSubtitleOption] {
    externalSubtitles.filter(\.isLocalFile)
  }

  var isExternalSubtitleSelected: Bool {
    isSubtitleVisible && (selectedExternalSubtitleID != nil || selectedSecondaryExternalSubtitleID != nil)
  }

  var hasAnyActiveSecondarySubtitle: Bool {
    isSubtitleVisible && (selectedSecondaryEmbeddedSubtitleTrackID != nil || selectedSecondaryExternalSubtitleID != nil)
  }

  var hasAnyActiveSubtitle: Bool {
    isSubtitleVisible && (
      selectedEmbeddedSubtitleTrackID != nil
        || selectedExternalSubtitleID != nil
        || selectedSecondaryEmbeddedSubtitleTrackID != nil
        || selectedSecondaryExternalSubtitleID != nil
    )
  }

  var canSelectSecondaryEmbeddedSubtitle: Bool {
    engine.supportsSecondaryEmbeddedSubtitleTrack
  }

  var availableSecondaryEmbeddedTracks: [MediaTrack] {
    embeddedSubtitleTracks.filter { $0.id != selectedEmbeddedSubtitleTrackID }
  }

  var availableSecondaryServerSubtitles: [ExternalSubtitleOption] {
    serverSubtitles.filter { $0.id != selectedExternalSubtitleID }
  }

  var availableSecondaryLocalSubtitles: [ExternalSubtitleOption] {
    localSubtitles.filter { $0.id != selectedExternalSubtitleID }
  }

  var hasSelectableSecondarySubtitles: Bool {
    hasAnyActiveSecondarySubtitle
      || (canSelectSecondaryEmbeddedSubtitle && !availableSecondaryEmbeddedTracks.isEmpty)
      || !availableSecondaryServerSubtitles.isEmpty
      || !availableSecondaryLocalSubtitles.isEmpty
  }

  var secondarySubtitleDisplayName: String? {
    if let id = selectedSecondaryEmbeddedSubtitleTrackID,
       let track = embeddedSubtitleTracks.first(where: { $0.id == id })
    {
      return track.title
    }
    if let id = selectedSecondaryExternalSubtitleID,
       let option = externalSubtitles.first(where: { $0.id == id })
    {
      return option.title
    }
    return nil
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
  private var importedLocalSubtitles: [ExternalSubtitleOption] = []
  private var directEmbeddedSubtitleCues: [SubtitleCue] = []
  private var directSecondaryEmbeddedSubtitleCues: [SubtitleCue] = []
  private var lastSelectedEmbeddedSubtitleID: String?
  private var lastSelectedExternalSubtitleID: String?
  private var lastSelectedSecondaryEmbeddedSubtitleID: String?
  private var lastSelectedSecondaryExternalSubtitleID: String?
  private var loadedSeasonsByNumber: [Int: [EpisodeDetail]] = [:]
  private var resolvedCrossSeasonNextEpisode: EpisodeDetail?
  private var didProbeCrossSeasonNext: Bool = false
  private var crossSeasonProbeTask: Task<Void, Never>?
  private var lastPersistedTime: TimeInterval = -100
  private var lastReportedAt: Date = .distantPast
  private var chromeHideTask: Task<Void, Never>?
  private var upNextTask: Task<Void, Never>?
  private var osdHideTask: Task<Void, Never>?
  private var isClosed = false
  private var didReportStoppedForCurrentPlayback = false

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
    self.displayedSeasonNumber = launchRequest.seasonNumber
    self.displayedSeasonEpisodes = launchRequest.seasonEpisodes
    self.activeStream = launchRequest.initialStream
    self.availableStreams = launchRequest.availableStreams
    self.container = container
    self.engine = engine ?? HybridPlaybackEngine()
    self.danmaku = DanmakuSessionController(
      coordinator: container.danmakuCoordinator,
      store: container.store
    )
    if let s = launchRequest.seasonNumber, !launchRequest.seasonEpisodes.isEmpty {
      self.loadedSeasonsByNumber[s] = launchRequest.seasonEpisodes
    }
    bindEngineCallbacks()
    self.engine.applySubtitleStyle(SubtitleAppearanceStore.shared.configuration.engineStyle)
  }

  func start() async {
    let resumeAt: TimeInterval?
    if launchRequest.isCatalogBacked,
       let saved = try? container.store.progress(
         for: launchRequest.media.canonicalID,
         season: currentSeasonNumber,
         episode: currentEpisodeNumber
       ),
       !saved.isWatched,
       saved.positionSeconds > 5
    {
      resumeAt = saved.positionSeconds
    } else {
      resumeAt = nil
    }
    await loadStream(activeStream, startTime: resumeAt)
  }

  /// 选集侧边栏切换查看的季（按需从目录层拉取并缓存）
  func switchDisplayedSeason(to seasonNumber: Int) async {
    displayedSeasonNumber = seasonNumber
    if let cached = loadedSeasonsByNumber[seasonNumber] {
      displayedSeasonEpisodes = cached
      return
    }
    guard launchRequest.media.canonicalID.kind == .tv else { return }
    isLoadingSeason = true
    defer { isLoadingSeason = false }
    if let detail = try? await container.catalogProvider.fetchSeasonDetail(
      tvID: launchRequest.media.canonicalID.tmdbID,
      seasonNumber: seasonNumber
    ) {
      loadedSeasonsByNumber[seasonNumber] = detail.episodes
      if displayedSeasonNumber == seasonNumber {
        displayedSeasonEpisodes = detail.episodes
      }
    }
  }

  /// 播放内切换剧集单集（优先沿用当前正在播放的 Emby 服务器，支持跨季）
  func switchEpisode(to episode: EpisodeDetail) async {
    clearUpNextOverlay(markDismissed: false)
    isSwitchingSource = true
    defer { isSwitchingSource = false }

    if !didReportStoppedForCurrentPlayback {
      didReportStoppedForCurrentPlayback = true
      await reportRemoteProgress(event: .stopped, isPaused: true)
    }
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
    guard !isClosed, !Task.isCancelled else { return }

    guard let targetStream = latestStreams.first else {
      errorMessage = L10n.format("No matching stream found for S%lld·E%lld.", episode.seasonNumber, episode.episodeNumber)
      return
    }

    if episode.seasonNumber != currentSeasonNumber {
      if let cached = loadedSeasonsByNumber[episode.seasonNumber] {
        seasonEpisodes = cached
      } else if let detail = try? await container.catalogProvider.fetchSeasonDetail(
        tvID: launchRequest.media.canonicalID.tmdbID,
        seasonNumber: episode.seasonNumber
      ) {
        guard !isClosed, !Task.isCancelled else { return }
        loadedSeasonsByNumber[episode.seasonNumber] = detail.episodes
        seasonEpisodes = detail.episodes
      } else {
        guard !isClosed, !Task.isCancelled else { return }
        seasonEpisodes = [episode]
      }
      displayedSeasonNumber = episode.seasonNumber
      displayedSeasonEpisodes = seasonEpisodes
    }

    currentSeasonNumber = episode.seasonNumber
    currentEpisodeNumber = episode.episodeNumber
    currentEpisodeTitle = episode.name
    availableStreams = latestStreams
    activeStream = targetStream
    importedLocalSubtitles.removeAll()
    subtitleTimelines.removeAll()
    selectedSecondaryEmbeddedSubtitleTrackID = nil
    selectedSecondaryExternalSubtitleID = nil
    directSecondaryEmbeddedSubtitleCues = []
    activeSecondarySubtitleCues = []
    lastSelectedSecondaryEmbeddedSubtitleID = nil
    lastSelectedSecondaryExternalSubtitleID = nil
    lastPersistedTime = -100
    danmaku.resetForEpisodeSwitch()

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
    showOSD(systemImage: "forward.end.fill", text: L10n.t("Skipped Intro"))
  }

  private func clearUpNextOverlay(markDismissed: Bool) {
    upNextTask?.cancel()
    upNextTask = nil
    upNextEpisode = nil
    upNextCountdownSeconds = nil
    isUpNextDismissed = markDismissed
  }

  func cancelUpNext() {
    clearUpNextOverlay(markDismissed: true)
    if state == .ended, !isSwitchingSource, !isClosed {
      shouldDismissAfterPlaybackEnd = true
    }
  }

  /// 播放内无缝切换至另一个可用 Emby 播放源（保持当前播放时间点续播）
  func switchStream(to newStream: ResolvedStream) async {
    guard newStream.id != activeStream.id else { return }
    let resumePosition = currentTime > 2 ? currentTime : nil
    let wasPlaying = state == .playing || state == .loading
    isSwitchingSource = true
    defer { isSwitchingSource = false }

    if !didReportStoppedForCurrentPlayback {
      didReportStoppedForCurrentPlayback = true
      await reportRemoteProgress(event: .stopped, isPaused: true)
    }
    guard !isClosed, !Task.isCancelled else { return }
    activeStream = newStream
    await loadStream(newStream, startTime: resumePosition, autoPlay: wasPlaying)
    guard !isClosed, !Task.isCancelled else { return }
    showOSD(systemImage: "server.rack", text: newStream.sourceName)
  }

  func play() {
    didReportStoppedForCurrentPlayback = false
    engine.play()
    Task { await reportRemoteProgress(event: .progress, isPaused: false) }
    container.nowPlayingBridge.update(for: self, force: true)
    notifyUserActivity()
  }

  func pause() {
    engine.pause()
    persistProgress(force: true)
    Task { await reportRemoteProgress(event: .paused, isPaused: true) }
    container.nowPlayingBridge.update(for: self, force: true)
    notifyUserActivity()
  }

  func togglePlayPause() {
    if state == .playing {
      pause()
    } else {
      play()
    }
  }

  func playNextEpisode() async {
    if nextEpisode == nil {
      await probeCrossSeasonNextEpisodeIfNeeded()
    }
    guard let next = nextEpisode else { return }
    await switchEpisode(to: next)
  }

  func playPreviousEpisode() async {
    guard let prev = previousEpisode else { return }
    await switchEpisode(to: prev)
  }

  func seek(to time: TimeInterval, precise: Bool = false) async {
    let clamped = duration > 0 ? min(max(time, 0), duration) : max(time, 0)
    danmaku.beginSeek(to: clamped)
    await engine.seek(to: clamped, precise: precise)
    updateSubtitleCues(at: clamped)
    persistProgress(force: true)
    container.nowPlayingBridge.update(for: self, force: true)
    await reportRemoteProgress(event: .progress, isPaused: state != .playing)
    notifyUserActivity()
  }

  func skip(by delta: TimeInterval) async {
    await seek(to: currentTime + delta, precise: false)
  }

  func stepFrame(forward: Bool) {
    if state == .playing {
      pause()
    }
    engine.stepFrame(forward: forward)
    showOSD(
      systemImage: forward ? "forward.frame.fill" : "backward.frame.fill",
      text: forward ? L10n.t("Next Frame") : L10n.t("Previous Frame")
    )
    notifyUserActivity()
  }

  func setRate(_ rate: Float) {
    let clamped = min(max(rate, 0.25), 4.0)
    playbackRate = clamped
    engine.setRate(clamped)
    danmaku.syncPlaybackState(time: currentTime, isPlaying: state == .playing, rate: clamped, force: true)
    container.nowPlayingBridge.update(for: self, force: true)
    showOSD(systemImage: "gauge.with.dots.needle.67percent", text: String(format: "%.2gx", clamped))
    notifyUserActivity()
  }

  func adjustRate(by delta: Float) {
    setRate(((playbackRate + delta) * 4).rounded() / 4)
  }

  func resetRate() {
    setRate(1.0)
  }

  func setVolume(_ newVolume: Float, showHUD: Bool = false) {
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
    if showHUD {
      let pct = Int(((isMuted ? 0 : volume) * 100).rounded())
      showOSD(systemImage: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", text: "\(pct)%")
    }
    notifyUserActivity()
  }

  func adjustVolume(by delta: Float) {
    setVolume((isMuted ? 0 : volume) + delta, showHUD: true)
  }

  func toggleMute() {
    isMuted.toggle()
    if !isMuted, volume <= 0.001 {
      volume = 0.5
      engine.setVolume(0.5)
    }
    engine.setMuted(isMuted)
    showOSD(
      systemImage: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
      text: isMuted ? L10n.t("Muted") : "\(Int((volume * 100).rounded()))%"
    )
    notifyUserActivity()
  }

  func rotateClockwise() {
    rotation = rotation.rotatedClockwise()
    engine.setRotation(rotation)
    showOSD(systemImage: "rotate.right", text: rotation.localizedLabel)
    notifyUserActivity()
  }

  func rotateCounterClockwise() {
    rotation = rotation.rotatedCounterClockwise()
    engine.setRotation(rotation)
    showOSD(systemImage: "rotate.left", text: rotation.localizedLabel)
    notifyUserActivity()
  }

  func resetRotation() {
    rotation = .degrees0
    engine.setRotation(.degrees0)
    showOSD(systemImage: "arrow.counterclockwise", text: VideoRotation.degrees0.localizedLabel)
    notifyUserActivity()
  }

  func toggleHorizontalMirror() {
    isHorizontallyMirrored.toggle()
    engine.setHorizontalMirror(isHorizontallyMirrored)
    showOSD(
      systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
      text: isHorizontallyMirrored ? L10n.t("Horizontal Mirror On") : L10n.t("Horizontal Mirror Off")
    )
    notifyUserActivity()
  }

  func toggleFillMode() {
    fillsContainer.toggle()
    engine.setVideoFillMode(fillsContainer)
    showOSD(
      systemImage: fillsContainer ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
      text: fillsContainer ? L10n.t("Fill Screen") : L10n.t("Fit to Window")
    )
    notifyUserActivity()
  }

  func togglePictureInPicture() {
    isPictureInPictureSupported = engine.isPictureInPictureSupported
    guard isPictureInPictureSupported else {
      showOSD(systemImage: "pip.remove", text: L10n.t("Picture in Picture Unavailable"))
      return
    }
    engine.togglePictureInPicture()
    isPictureInPictureActive = engine.isPictureInPictureActive
    notifyUserActivity()
  }

  /// 捕获应用了旋转与水平镜像校正的当前画面 CGImage（供导出与单元测试共用）
  func captureProcessedScreenshotImage() async -> CGImage? {
    guard let raw = await engine.captureCurrentFrameCGImage(rotation: rotation) else {
      return nil
    }
    return await ScreenshotExporter.renderMirroredIfNeeded(
      raw,
      isHorizontallyMirrored: isHorizontallyMirrored
    )
  }

  func captureScreenshot(copyToClipboard: Bool) async {
    guard let image = await captureProcessedScreenshotImage(),
          let pngData = await ScreenshotExporter.encodePNG(image)
    else {
      showOSD(systemImage: "exclamationmark.triangle", text: L10n.t("Screenshot Failed"))
      return
    }
    let filename = ScreenshotService.suggestedFilename(title: displayTitle, time: currentTime)

    #if os(macOS)
    if copyToClipboard {
      let ok = ScreenshotExporter.copyToPasteboard(image: image, pngData: pngData)
      showOSD(
        systemImage: ok ? "doc.on.clipboard" : "exclamationmark.triangle",
        text: ok ? L10n.t("Screenshot Copied") : L10n.t("Screenshot Failed")
      )
    } else {
      let saved = await ScreenshotExporter.saveWithPanel(pngData: pngData, suggestedFilename: filename)
      if saved {
        showOSD(systemImage: "camera.fill", text: L10n.t("Screenshot Saved"))
      }
    }
    #elseif os(iOS)
    if copyToClipboard {
      _ = ScreenshotExporter.copyToPasteboard(image: image)
      showOSD(systemImage: "doc.on.clipboard", text: L10n.t("Screenshot Copied"))
    } else {
      pendingScreenshotShareItem = ScreenshotExporter.makeShareItem(
        image: image,
        pngData: pngData,
        suggestedFilename: filename
      )
      showOSD(systemImage: "camera.fill", text: L10n.t("Screenshot Ready"))
    }
    #endif
  }

  func refreshDecodingInfo() {
    decodingInfo = engine.decodingInfo
    isPictureInPictureSupported = engine.isPictureInPictureSupported
    isPictureInPictureActive = engine.isPictureInPictureActive
  }

  var activeDecodingInfo: PlaybackDecodingInfo {
    decodingInfo ?? engine.decodingInfo
  }

  // MARK: - Tracks & Subtitles

  func selectAudioTrack(id: String?, persistPreference: Bool = true) {
    engine.selectAudioTrack(id: id)
    selectedAudioTrackID = engine.selectedAudioTrackID
    if persistPreference, let track = audioTracks.first(where: { $0.id == selectedAudioTrackID }),
       let langKey = ExternalSubtitleParser.canonicalLanguageKey(code: track.languageCode, title: track.title)
    {
      saveTrackPreference(audioLanguage: langKey)
    }
  }

  func selectEmbeddedSubtitle(id: String?, persistPreference: Bool = true) {
    selectedExternalSubtitleID = nil
    directEmbeddedSubtitleCues = []
    activeSubtitleCues = []
    if let id, selectedSecondaryEmbeddedSubtitleTrackID == id {
      disableSecondarySubtitles()
    }
    engine.selectEmbeddedSubtitleTrack(id: id)
    selectedEmbeddedSubtitleTrackID = engine.selectedEmbeddedSubtitleTrackID
    if let selected = selectedEmbeddedSubtitleTrackID {
      isSubtitleVisible = true
      lastSelectedEmbeddedSubtitleID = selected
      lastSelectedExternalSubtitleID = nil
      if persistPreference, let track = embeddedSubtitleTracks.first(where: { $0.id == selected }),
         let langKey = ExternalSubtitleParser.canonicalLanguageKey(code: track.languageCode, title: track.title)
      {
        saveTrackPreference(subtitleLanguage: langKey, subtitlesDisabled: false)
      }
    } else if persistPreference && !hasAnyActiveSecondarySubtitle {
      saveTrackPreference(subtitlesDisabled: true)
    }
    syncOverlayBridgePreference()
    updateSubtitleCues(at: currentTime)
  }

  func selectExternalSubtitle(_ option: ExternalSubtitleOption?, persistPreference: Bool = true) async {
    guard let option else {
      selectedExternalSubtitleID = nil
      directEmbeddedSubtitleCues = []
      activeSubtitleCues = []
      if persistPreference && selectedEmbeddedSubtitleTrackID == nil && !hasAnyActiveSecondarySubtitle {
        saveTrackPreference(subtitlesDisabled: true)
      }
      return
    }
    if selectedSecondaryExternalSubtitleID == option.id {
      disableSecondarySubtitles()
    }
    engine.selectEmbeddedSubtitleTrack(id: nil)
    selectedEmbeddedSubtitleTrackID = nil
    directEmbeddedSubtitleCues = []
    selectedExternalSubtitleID = option.id
    isSubtitleVisible = true
    lastSelectedExternalSubtitleID = option.id
    lastSelectedEmbeddedSubtitleID = nil

    if subtitleTimelines[option.id] == nil {
      await downloadAndParseSubtitle(option)
    }
    syncOverlayBridgePreference()
    updateSubtitleCues(at: currentTime)

    if persistPreference,
       let langKey = ExternalSubtitleParser.canonicalLanguageKey(code: option.languageCode, title: option.title)
    {
      saveTrackPreference(subtitleLanguage: langKey, subtitlesDisabled: false)
    }
  }

  func selectSecondaryEmbeddedSubtitle(id: String?, persistPreference: Bool = true) {
    guard let id else {
      disableSecondarySubtitles(persistPreference: persistPreference)
      return
    }
    guard id != selectedEmbeddedSubtitleTrackID else { return }
    guard engine.supportsSecondaryEmbeddedSubtitleTrack else {
      showOSD(systemImage: "captions.bubble", text: L10n.t("Secondary embedded subtitle requires MPV"))
      return
    }
    selectedSecondaryExternalSubtitleID = nil
    directSecondaryEmbeddedSubtitleCues = []
    activeSecondarySubtitleCues = []
    engine.selectSecondaryEmbeddedSubtitleTrack(id: id)
    // 若底层正在从 AVFoundation/DirectSampleBuffer 无缝切换至 MPV，暂存目标 ID，待 `.ready`/`.playing` 时重新同步轨道列表
    selectedSecondaryEmbeddedSubtitleTrackID = engine.secondaryEmbeddedSubtitleTrackID ?? id
    if let selected = selectedSecondaryEmbeddedSubtitleTrackID {
      isSubtitleVisible = true
      lastSelectedSecondaryEmbeddedSubtitleID = selected
      lastSelectedSecondaryExternalSubtitleID = nil
      if persistPreference,
         let track = embeddedSubtitleTracks.first(where: { $0.id == selected }),
         let langKey = ExternalSubtitleParser.canonicalLanguageKey(code: track.languageCode, title: track.title)
      {
        saveTrackPreference(secondarySubtitleLanguage: langKey, subtitlesDisabled: false)
      }
    }
    syncOverlayBridgePreference()
    updateSubtitleCues(at: currentTime)
    notifyUserActivity()
  }

  func selectSecondaryExternalSubtitle(_ option: ExternalSubtitleOption?, persistPreference: Bool = true) async {
    guard let option else {
      disableSecondarySubtitles(persistPreference: persistPreference)
      return
    }
    guard option.id != selectedExternalSubtitleID else { return }
    engine.selectSecondaryEmbeddedSubtitleTrack(id: nil)
    selectedSecondaryEmbeddedSubtitleTrackID = nil
    directSecondaryEmbeddedSubtitleCues = []
    selectedSecondaryExternalSubtitleID = option.id
    isSubtitleVisible = true
    lastSelectedSecondaryExternalSubtitleID = option.id
    lastSelectedSecondaryEmbeddedSubtitleID = nil

    if subtitleTimelines[option.id] == nil {
      await downloadAndParseSubtitle(option)
    }
    if persistPreference,
       let langKey = ExternalSubtitleParser.canonicalLanguageKey(code: option.languageCode, title: option.title)
    {
      saveTrackPreference(secondarySubtitleLanguage: langKey, subtitlesDisabled: false)
    }
    syncOverlayBridgePreference()
    updateSubtitleCues(at: currentTime)
    notifyUserActivity()
  }

  func disableSecondarySubtitles(persistPreference: Bool = true) {
    engine.selectSecondaryEmbeddedSubtitleTrack(id: nil)
    selectedSecondaryEmbeddedSubtitleTrackID = nil
    selectedSecondaryExternalSubtitleID = nil
    directSecondaryEmbeddedSubtitleCues = []
    activeSecondarySubtitleCues = []
    lastSelectedSecondaryEmbeddedSubtitleID = nil
    lastSelectedSecondaryExternalSubtitleID = nil
    if persistPreference {
      saveTrackPreference(secondarySubtitleLanguage: .some(nil))
    }
    syncOverlayBridgePreference()
    notifyUserActivity()
  }

  func disableSubtitles(persistPreference: Bool = true) {
    if let id = selectedEmbeddedSubtitleTrackID {
      lastSelectedEmbeddedSubtitleID = id
    } else if let id = selectedExternalSubtitleID {
      lastSelectedExternalSubtitleID = id
    }
    if let id = selectedSecondaryEmbeddedSubtitleTrackID {
      lastSelectedSecondaryEmbeddedSubtitleID = id
    } else if let id = selectedSecondaryExternalSubtitleID {
      lastSelectedSecondaryExternalSubtitleID = id
    }
    isSubtitleVisible = false
    engine.selectEmbeddedSubtitleTrack(id: nil)
    engine.selectSecondaryEmbeddedSubtitleTrack(id: nil)
    selectedEmbeddedSubtitleTrackID = nil
    selectedExternalSubtitleID = nil
    selectedSecondaryEmbeddedSubtitleTrackID = nil
    selectedSecondaryExternalSubtitleID = nil
    directEmbeddedSubtitleCues = []
    directSecondaryEmbeddedSubtitleCues = []
    activeSubtitleCues = []
    activeSecondarySubtitleCues = []
    syncOverlayBridgePreference()
    if persistPreference {
      saveTrackPreference(subtitlesDisabled: true)
    }
    showOSD(systemImage: "captions.bubble", text: L10n.t("Subtitles Off"))
    notifyUserActivity()
  }

  func toggleSubtitles() {
    if hasAnyActiveSubtitle {
      disableSubtitles(persistPreference: true)
      return
    }

    var restoredPrimary = false
    var primaryTitle: String?
    if let lastExt = lastSelectedExternalSubtitleID,
       let match = externalSubtitles.first(where: { $0.id == lastExt })
    {
      restoredPrimary = true
      primaryTitle = match.title
      Task { await selectExternalSubtitle(match, persistPreference: true) }
    } else if let lastEmb = lastSelectedEmbeddedSubtitleID,
              let match = embeddedSubtitleTracks.first(where: { $0.id == lastEmb })
    {
      restoredPrimary = true
      primaryTitle = match.title
      selectEmbeddedSubtitle(id: match.id, persistPreference: true)
    }

    if let lastSecExt = lastSelectedSecondaryExternalSubtitleID,
       let match = externalSubtitles.first(where: { $0.id == lastSecExt })
    {
      Task { await selectSecondaryExternalSubtitle(match) }
      if primaryTitle == nil { primaryTitle = match.title }
    } else if let lastSecEmb = lastSelectedSecondaryEmbeddedSubtitleID,
              let match = embeddedSubtitleTracks.first(where: { $0.id == lastSecEmb }),
              engine.supportsSecondaryEmbeddedSubtitleTrack
    {
      selectSecondaryEmbeddedSubtitle(id: match.id)
      if primaryTitle == nil { primaryTitle = match.title }
    }

    if let title = primaryTitle, restoredPrimary || hasAnyActiveSecondarySubtitle {
      showOSD(systemImage: "captions.bubble.fill", text: title)
      return
    }
    if let firstExt = externalSubtitles.first {
      Task { await selectExternalSubtitle(firstExt, persistPreference: true) }
      showOSD(systemImage: "captions.bubble.fill", text: firstExt.title)
      return
    }
    if let firstEmb = embeddedSubtitleTracks.first {
      selectEmbeddedSubtitle(id: firstEmb.id, persistPreference: true)
      showOSD(systemImage: "captions.bubble.fill", text: firstEmb.title)
      return
    }
    showOSD(systemImage: "captions.bubble", text: L10n.t("No Subtitles Available"))
  }

  func adjustSubtitleOffset(by delta: TimeInterval) {
    let updated = ((subtitleOffsetSeconds + delta) * 10).rounded() / 10
    subtitleOffsetSeconds = min(max(updated, -30), 30)
    updateSubtitleCues(at: currentTime)
    let sign = subtitleOffsetSeconds >= 0 ? "+" : ""
    showOSD(
      systemImage: "clock.arrow.2.circlepath",
      text: L10n.format("Subtitle %@%.1fs", sign, subtitleOffsetSeconds)
    )
    notifyUserActivity()
  }

  func resetSubtitleOffset() {
    subtitleOffsetSeconds = 0
    updateSubtitleCues(at: currentTime)
    showOSD(systemImage: "clock.arrow.2.circlepath", text: L10n.t("Subtitle Offset Reset"))
    notifyUserActivity()
  }

  /// 从本地文件导入外挂字幕（支持 SRT / WebVTT / ASS / SSA）
  func importLocalSubtitle(from url: URL) async {
    let didStartAccess = url.startAccessingSecurityScopedResource()
    defer {
      if didStartAccess {
        url.stopAccessingSecurityScopedResource()
      }
    }

    let formatHint = url.pathExtension.lowercased()
    let data: Data
    do {
      data = try await Task.detached(priority: .userInitiated) {
        try Data(contentsOf: url)
      }.value
    } catch {
      showOSD(systemImage: "exclamationmark.triangle", text: SubtitleParserError.unreadableFile.localizedMessage)
      return
    }

    do {
      let cues = try await Task.detached(priority: .userInitiated) {
        try ExternalSubtitleParser.parse(data: data, formatHint: formatHint)
      }.value
      let optionID = "local-sub-\(UUID().uuidString)"
      let title = url.deletingPathExtension().lastPathComponent
      let option = ExternalSubtitleOption(
        id: optionID,
        title: title.isEmpty ? url.lastPathComponent : title,
        languageCode: nil,
        url: url,
        httpHeaders: [:],
        format: formatHint.isEmpty ? "srt" : formatHint,
        isLocalFile: true
      )
      subtitleTimelines[optionID] = SubtitleTimeline(cues: cues)
      importedLocalSubtitles.append(option)
      externalSubtitles.append(option)
      await selectExternalSubtitle(option, persistPreference: false)
      showOSD(systemImage: "captions.bubble.fill", text: L10n.format("Loaded Subtitle: %@", option.title))
    } catch let parserError as SubtitleParserError {
      showOSD(systemImage: "exclamationmark.triangle", text: parserError.localizedMessage)
    } catch {
      showOSD(systemImage: "exclamationmark.triangle", text: error.localizedDescription)
    }
  }

  // MARK: - OSD & Chrome Activity

  func showOSD(systemImage: String, text: String, duration: TimeInterval = 1.4) {
    osdHideTask?.cancel()
    let message = TheaterOSDMessage(systemImage: systemImage, text: text)
    osdMessage = message
    osdHideTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(Int((duration * 1000).rounded())))
      guard !Task.isCancelled, let self, self.osdMessage?.id == message.id else { return }
      self.osdMessage = nil
    }
  }

  func notifyUserActivity() {
    isChromeVisible = true
    scheduleChromeAutoHide(after: 2.0)
  }

  func applySubtitleStyle(_ style: SubtitleStyle) {
    engine.applySubtitleStyle(style)
  }

  func setSubtitleSettingsOpen(_ open: Bool) {
    isSubtitleSettingsOpen = open
    if open {
      chromeHideTask?.cancel()
      chromeHideTask = nil
    } else {
      scheduleChromeAutoHide(after: isPointerInsideWindow ? 1.6 : 0.22)
    }
  }

  func setSubtitleMenuOpen(_ open: Bool) {
    isSubtitleMenuOpen = open
    if open {
      isChromeVisible = true
      chromeHideTask?.cancel()
      chromeHideTask = nil
    } else {
      scheduleChromeAutoHide(after: isPointerInsideWindow ? 1.6 : 0.22)
    }
  }

  func setDanmakuMenuOpen(_ open: Bool) {
    isDanmakuMenuOpen = open
    if open {
      isChromeVisible = true
      chromeHideTask?.cancel()
      chromeHideTask = nil
    } else {
      scheduleChromeAutoHide(after: isPointerInsideWindow ? 1.6 : 0.22)
    }
  }

  func toggleDanmaku() {
    let enabled = danmaku.toggleEnabled()
    showOSD(
      systemImage: enabled ? "text.bubble.fill" : "text.bubble",
      text: enabled ? L10n.t("Danmaku On") : L10n.t("Danmaku Off")
    )
    notifyUserActivity()
  }

  /// iOS 单击画面时切换控制层显隐：播放中已显示则立即收起，否则唤出并开启自动隐藏
  func toggleChromeVisibility() {
    if state == .playing, isChromeVisible, !isInteractingWithControls, !isEpisodeSidebarOpen, !isSubtitleSettingsOpen, !isSubtitleMenuOpen, !isDanmakuMenuOpen {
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
          !isEpisodeSidebarOpen,
          !isSubtitleSettingsOpen,
          !isSubtitleMenuOpen,
          !isDanmakuMenuOpen
    else { return }
    chromeHideTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(Int((delay * 1000).rounded())))
      guard !Task.isCancelled,
            let self,
            self.state == .playing,
            !self.isHoveringControls,
            !self.isInteractingWithControls,
            !self.isEpisodeSidebarOpen,
            !self.isSubtitleSettingsOpen,
            !self.isSubtitleMenuOpen,
            !self.isDanmakuMenuOpen
      else { return }
      self.isChromeVisible = false
    }
  }

  func close() {
    guard !isClosed else { return }
    isClosed = true
    chromeHideTask?.cancel()
    chromeHideTask = nil
    upNextTask?.cancel()
    upNextTask = nil
    osdHideTask?.cancel()
    osdHideTask = nil
    crossSeasonProbeTask?.cancel()
    crossSeasonProbeTask = nil
    osdMessage = nil

    persistProgress(force: true)
    reportStoppedForCurrentPlaybackDetached()

    clearWindowCallbacks()
    clearEngineCallbacks()
    #if canImport(AppKit)
    TheaterVideoSurface.clearCallbacks(on: engine.makeVideoHostView())
    #endif
    engine.stopAndUnload()

    danmaku.shutdown()
    shutdownThumbnailGenerator()
    subtitleTimelines.removeAll()
    loadedSeasonsByNumber.removeAll()
    importedLocalSubtitles.removeAll()
    directEmbeddedSubtitleCues.removeAll()
    directSecondaryEmbeddedSubtitleCues.removeAll()
    activeSubtitleCues.removeAll()
    activeSecondarySubtitleCues.removeAll()
    activeTicket = nil
    activeSourceConfig = nil
    activeSourceSecret = nil
    container.sleepAssertionManager.removeSession(id)
    container.nowPlayingBridge.clear(for: id)
  }

  private func clearWindowCallbacks() {
    onRequestToggleFullScreen = nil
    onBecomeKeyWindow = nil
  }

  private func clearEngineCallbacks() {
    engine.onStateChange = nil
    engine.onTimeUpdate = nil
    engine.onDurationUpdate = nil
    engine.onBufferedTimeUpdate = nil
    engine.onNetworkSpeedUpdate = nil
    engine.onTracksUpdate = nil
    engine.onEnded = nil
    engine.onPiPStateChange = nil
    engine.onVideoRectChange = nil
    engine.onVideoDisplaySizeUpdate = nil
    engine.onEmbeddedSubtitleCuesUpdate = nil
    engine.onSecondaryEmbeddedSubtitleCuesUpdate = nil
  }

  private func reportStoppedForCurrentPlaybackDetached() {
    guard !didReportStoppedForCurrentPlayback else { return }
    guard let config = activeSourceConfig,
          let secret = activeSourceSecret,
          let ticket = activeTicket,
          let provider = container.sourceRegistry.provider(for: config.kind)
    else { return }
    didReportStoppedForCurrentPlayback = true
    let report = PlaybackProgressReport(
      remoteItemID: ticket.stream.remoteItemID,
      mediaSourceID: ticket.stream.mediaSourceID,
      playSessionID: ticket.playSessionID,
      positionSeconds: currentTime,
      durationSeconds: duration,
      isPaused: true,
      event: .stopped
    )
    Task.detached {
      await provider.reportPlaybackProgress(report, config: config, secret: secret)
    }
  }

  // MARK: - Cross-Season Next Episode Probing

  /// 若当前集是本季终集，按需探测下一季（跳过 Season 0）首集是否已播出并缓存
  func probeCrossSeasonNextEpisodeIfNeeded() async {
    guard !didProbeCrossSeasonNext else { return }
    didProbeCrossSeasonNext = true
    guard launchRequest.media.canonicalID.kind == .tv,
          let currentSeason = currentSeasonNumber,
          let currentEpisode = currentEpisodeNumber
    else { return }
    // 本季还有下一集时无需跨季探测
    if seasonEpisodes.contains(where: { $0.seasonNumber == currentSeason && $0.episodeNumber == currentEpisode + 1 }) {
      return
    }
    let nextSeasonNumbers = availableSeasons
      .map(\.seasonNumber)
      .filter { $0 > max(currentSeason, 0) }
      .sorted()
    guard let nextSeason = nextSeasonNumbers.first else { return }

    let episodes: [EpisodeDetail]
    if let cached = loadedSeasonsByNumber[nextSeason] {
      episodes = cached
    } else if let fetched = try? await container.catalogProvider.fetchSeasonDetail(
      tvID: launchRequest.media.canonicalID.tmdbID,
      seasonNumber: nextSeason
    ) {
      loadedSeasonsByNumber[nextSeason] = fetched.episodes
      episodes = fetched.episodes
    } else {
      return
    }

    let ordered = episodes.sorted { $0.episodeNumber < $1.episodeNumber }
    if let first = ordered.first, Self.hasEpisodeAired(first.airDate) {
      resolvedCrossSeasonNextEpisode = first
      container.nowPlayingBridge.update(for: self, force: true)
    }
  }

  nonisolated static func hasEpisodeAired(_ airDate: String?, referenceDate: Date = .now) -> Bool {
    guard let raw = airDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return true
    }
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    guard let parsed = formatter.date(from: String(raw.prefix(10))) else {
      return true
    }
    return parsed <= referenceDate
  }

  // MARK: - Private

  private func loadStream(
    _ stream: ResolvedStream,
    startTime: TimeInterval?,
    autoPlay: Bool = true
  ) async {
    errorMessage = nil
    shouldDismissAfterPlaybackEnd = false
    didReportStoppedForCurrentPlayback = false
    state = .loading
    networkDownloadBytesPerSecond = 0
    subtitleOffsetSeconds = 0
    resolvedCrossSeasonNextEpisode = nil
    didProbeCrossSeasonNext = false
    crossSeasonProbeTask?.cancel()
    crossSeasonProbeTask = nil
    shutdownThumbnailGenerator()

    do {
      guard let provider = container.sourceRegistry.provider(for: stream.sourceKind) else {
        throw SourceAggregatorError.unsupportedProtocol(stream.sourceKind.rawValue)
      }
      let allConfigs = try container.store.fetchSources()
      guard let config = allConfigs.first(where: { $0.id == stream.sourceID }),
            let secret = try await container.store.loadSecret(for: stream.sourceID)
      else {
        throw MediaSourceLookupError.missingCredentials
      }

      let ticket = try await provider.buildPlaybackTicket(for: stream, config: config, secret: secret)
      guard !isClosed, !Task.isCancelled else { return }
      activeTicket = ticket
      activeSourceConfig = config
      activeSourceSecret = secret
      externalSubtitles = ticket.externalSubtitles + importedLocalSubtitles
      activeIntroRange = ticket.introRange

      playbackLogger.info(
        "Loading stream \(stream.sourceName, privacy: .public) / \(stream.displayLabel, privacy: .public) at \(startTime ?? 0, privacy: .public)s"
      )

      let loadedMeta = try await engine.load(
        source: ticket.playbackSource,
        initialRotation: rotation,
        startTime: startTime
      )
      guard !isClosed, !Task.isCancelled else {
        engine.stopAndUnload()
        return
      }
      engine.applySubtitleStyle(SubtitleAppearanceStore.shared.configuration.engineStyle)
      metadata = loadedMeta
      decodingInfo = engine.decodingInfo
      isPictureInPictureSupported = engine.isPictureInPictureSupported
      isPictureInPictureActive = engine.isPictureInPictureActive
      thumbnailGenerator = engine.makeThumbnailGenerator()
      duration = max(loadedMeta.duration, engine.duration)
      audioTracks = engine.audioTracks
      selectedAudioTrackID = engine.selectedAudioTrackID
      embeddedSubtitleTracks = engine.embeddedSubtitleTracks
      selectedEmbeddedSubtitleTrackID = engine.selectedEmbeddedSubtitleTrackID
      if activeIntroRange == nil {
        activeIntroRange = Self.detectIntroRange(from: engine.chapters)
      }

      await applySavedTrackPreferences()
      guard !isClosed, !Task.isCancelled else { return }
      danmaku.attachContext(
        makeDanmakuLookupContext(for: stream),
        currentTime: startTime ?? 0,
        isPlaying: autoPlay,
        rate: playbackRate
      )

      if autoPlay {
        engine.play()
        await reportRemoteProgress(event: .started, isPaused: false)
      }
      guard !isClosed, !Task.isCancelled else { return }
      container.nowPlayingBridge.update(for: self, force: true)
      notifyUserActivity()

      if launchRequest.media.canonicalID.kind == .tv, nextEpisode == nil {
        crossSeasonProbeTask = Task { @MainActor [weak self] in
          await self?.probeCrossSeasonNextEpisodeIfNeeded()
        }
      }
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

  private func applySavedTrackPreferences() async {
    guard launchRequest.isCatalogBacked,
          let entry = try? container.store.watchlistEntry(for: launchRequest.media.canonicalID)
    else {
      return
    }

    if let preferredAudio = entry.preferredAudioLanguage, !preferredAudio.isEmpty {
      var bestAudio: (id: String, score: Int)?
      for track in audioTracks {
        guard let key = ExternalSubtitleParser.canonicalLanguageKey(code: track.languageCode, title: track.title) else {
          continue
        }
        let score = ExternalSubtitleParser.languageMatches(preferred: preferredAudio, candidate: key)
        if score > (bestAudio?.score ?? 0) {
          bestAudio = (track.id, score)
        }
      }
      if let bestAudio, bestAudio.id != selectedAudioTrackID {
        selectAudioTrack(id: bestAudio.id, persistPreference: false)
      }
    }

    if entry.prefersSubtitlesDisabled {
      isSubtitleVisible = false
      engine.selectEmbeddedSubtitleTrack(id: nil)
      selectedEmbeddedSubtitleTrackID = nil
      selectedExternalSubtitleID = nil
      directEmbeddedSubtitleCues = []
      activeSubtitleCues = []
      return
    }

    if let preferredSub = entry.preferredSubtitleLanguage, !preferredSub.isEmpty {
      var bestExternal: (option: ExternalSubtitleOption, score: Int)?
      for option in externalSubtitles {
        guard let key = ExternalSubtitleParser.canonicalLanguageKey(code: option.languageCode, title: option.title) else {
          continue
        }
        let score = ExternalSubtitleParser.languageMatches(preferred: preferredSub, candidate: key)
        if score > (bestExternal?.score ?? 0) {
          bestExternal = (option, score)
        }
      }

      var bestEmbedded: (track: MediaTrack, score: Int)?
      for track in embeddedSubtitleTracks {
        guard let key = ExternalSubtitleParser.canonicalLanguageKey(code: track.languageCode, title: track.title) else {
          continue
        }
        let score = ExternalSubtitleParser.languageMatches(preferred: preferredSub, candidate: key)
        if score > (bestEmbedded?.score ?? 0) {
          bestEmbedded = (track, score)
        }
      }

      if let bestExt = bestExternal, bestExt.score >= (bestEmbedded?.score ?? 0) {
        await selectExternalSubtitle(bestExt.option, persistPreference: false)
      } else if let bestEmb = bestEmbedded {
        selectEmbeddedSubtitle(id: bestEmb.track.id, persistPreference: false)
      }
    }

    if let preferredSecondarySub = entry.preferredSecondarySubtitleLanguage, !preferredSecondarySub.isEmpty {
      var bestExtSec: (option: ExternalSubtitleOption, score: Int)?
      for option in externalSubtitles where option.id != selectedExternalSubtitleID {
        guard let key = ExternalSubtitleParser.canonicalLanguageKey(code: option.languageCode, title: option.title) else {
          continue
        }
        let score = ExternalSubtitleParser.languageMatches(preferred: preferredSecondarySub, candidate: key)
        if score > (bestExtSec?.score ?? 0) {
          bestExtSec = (option, score)
        }
      }

      var bestEmbSec: (track: MediaTrack, score: Int)?
      for track in embeddedSubtitleTracks where track.id != selectedEmbeddedSubtitleTrackID {
        guard let key = ExternalSubtitleParser.canonicalLanguageKey(code: track.languageCode, title: track.title) else {
          continue
        }
        let score = ExternalSubtitleParser.languageMatches(preferred: preferredSecondarySub, candidate: key)
        if score > (bestEmbSec?.score ?? 0) {
          bestEmbSec = (track, score)
        }
      }

      if let extSec = bestExtSec, extSec.score >= (bestEmbSec?.score ?? 0) {
        await selectSecondaryExternalSubtitle(extSec.option, persistPreference: false)
      } else if let embSec = bestEmbSec {
        selectSecondaryEmbeddedSubtitle(id: embSec.track.id, persistPreference: false)
      }
    }
  }

  private func saveTrackPreference(
    audioLanguage: String?? = nil,
    subtitleLanguage: String?? = nil,
    secondarySubtitleLanguage: String?? = nil,
    subtitlesDisabled: Bool? = nil
  ) {
    guard launchRequest.isCatalogBacked else { return }
    _ = try? container.store.setTrackPreferences(
      audioLanguage: audioLanguage,
      subtitleLanguage: subtitleLanguage,
      secondarySubtitleLanguage: secondarySubtitleLanguage,
      subtitlesDisabled: subtitlesDisabled,
      for: launchRequest.media.canonicalID,
      titleSnapshot: launchRequest.media.title,
      posterPathSnapshot: launchRequest.media.posterPath
    )
  }

  private func shutdownThumbnailGenerator() {
    guard let generator = thumbnailGenerator else { return }
    thumbnailGenerator = nil
    Task {
      await generator.shutdown()
    }
  }

  private func bindEngineCallbacks() {
    engine.onStateChange = { [weak self] newState in
      guard let self, !self.isClosed else { return }
      self.state = newState
      self.container.sleepAssertionManager.setSession(self.id, isPlaying: newState.isActivePlayback)
      self.container.nowPlayingBridge.update(for: self, force: true)
      switch newState {
      case let .failed(err):
        self.errorMessage = err.localizedMessage
      case .loading:
        self.errorMessage = nil
      case .ready:
        self.errorMessage = nil
        self.decodingInfo = self.engine.decodingInfo
        self.isPictureInPictureSupported = self.engine.isPictureInPictureSupported
        self.isPictureInPictureActive = self.engine.isPictureInPictureActive
        self.syncTracksFromEngineIfNeeded()
      case .playing:
        self.errorMessage = nil
        self.decodingInfo = self.engine.decodingInfo
        self.isPictureInPictureSupported = self.engine.isPictureInPictureSupported
        self.isPictureInPictureActive = self.engine.isPictureInPictureActive
        self.syncTracksFromEngineIfNeeded()
        self.scheduleChromeAutoHide(after: self.isPointerInsideWindow ? 2.0 : 0.22)
      case .idle, .paused, .ended:
        self.chromeHideTask?.cancel()
        self.chromeHideTask = nil
        self.isChromeVisible = true
      }
      self.danmaku.syncPlaybackState(
        time: self.currentTime,
        isPlaying: newState == .playing,
        rate: self.playbackRate,
        force: true
      )
    }
    engine.onPiPStateChange = { [weak self] active in
      guard let self, !self.isClosed else { return }
      self.isPictureInPictureActive = active
      self.isPictureInPictureSupported = self.engine.isPictureInPictureSupported
    }
    engine.onVideoDisplaySizeUpdate = { [weak self] _ in
      guard let self, !self.isClosed else { return }
      self.decodingInfo = self.engine.decodingInfo
    }
    engine.onTimeUpdate = { [weak self] time in
      guard let self, !self.isClosed else { return }
      self.currentTime = time
      self.danmaku.syncPlaybackState(
        time: time,
        isPlaying: self.state == .playing,
        rate: self.playbackRate
      )
      self.updateSubtitleCues(at: time)
      self.persistProgress(force: false)
      self.evaluateUpNextTrigger(at: time)
      self.container.nowPlayingBridge.update(for: self, force: false)
      if Date.now.timeIntervalSince(self.lastReportedAt) >= 15 {
        self.lastReportedAt = .now
        Task { await self.reportRemoteProgress(event: .progress, isPaused: self.state != .playing) }
      }
    }
    engine.onDurationUpdate = { [weak self] dur in
      guard let self, !self.isClosed else { return }
      self.duration = dur
      self.danmaku.updatePlaybackDuration(dur)
    }
    engine.onBufferedTimeUpdate = { [weak self] buffered in
      guard let self, !self.isClosed else { return }
      self.bufferedTime = buffered
    }
    engine.onNetworkSpeedUpdate = { [weak self] bytesPerSecond in
      guard let self, !self.isClosed else { return }
      self.networkDownloadBytesPerSecond = bytesPerSecond
    }
    engine.onEmbeddedSubtitleCuesUpdate = { [weak self] cues in
      guard let self, !self.isClosed else { return }
      self.directEmbeddedSubtitleCues = cues
      if self.isSubtitleVisible, self.selectedExternalSubtitleID == nil {
        self.activeSubtitleCues = cues
      }
    }
    engine.onSecondaryEmbeddedSubtitleCuesUpdate = { [weak self] cues in
      guard let self, !self.isClosed else { return }
      self.directSecondaryEmbeddedSubtitleCues = cues
      if self.isSubtitleVisible, self.selectedSecondaryExternalSubtitleID == nil {
        self.activeSecondarySubtitleCues = cues
      }
    }
    engine.onEnded = { [weak self] in
      self?.handlePlaybackEnded()
    }
  }

  private func handlePlaybackEnded() {
    guard !isClosed, !isSwitchingSource else { return }
    if state != .ended {
      state = .ended
    }
    if duration > 0 {
      currentTime = max(currentTime, duration)
    }
    persistProgress(force: true)
    reportStoppedForCurrentPlaybackDetached()
    triggerUpNextIfEligible(countdownSeconds: 5)
    if upNextEpisode == nil {
      shouldDismissAfterPlaybackEnd = true
    }
  }

  private func syncTracksFromEngineIfNeeded() {
    guard state == .ready || state == .playing else { return }
    if !engine.embeddedSubtitleTracks.isEmpty {
      if embeddedSubtitleTracks != engine.embeddedSubtitleTracks {
        embeddedSubtitleTracks = engine.embeddedSubtitleTracks
      }
      if selectedExternalSubtitleID == nil,
         selectedEmbeddedSubtitleTrackID != engine.selectedEmbeddedSubtitleTrackID
      {
        selectedEmbeddedSubtitleTrackID = engine.selectedEmbeddedSubtitleTrackID
      }
      if selectedSecondaryExternalSubtitleID == nil,
         selectedSecondaryEmbeddedSubtitleTrackID != engine.secondaryEmbeddedSubtitleTrackID
      {
        selectedSecondaryEmbeddedSubtitleTrackID = engine.secondaryEmbeddedSubtitleTrackID
      }
    }
    if !engine.audioTracks.isEmpty {
      if audioTracks != engine.audioTracks {
        audioTracks = engine.audioTracks
      }
      if selectedAudioTrackID != engine.selectedAudioTrackID {
        selectedAudioTrackID = engine.selectedAudioTrackID
      }
    }
    syncOverlayBridgePreference()
  }

  /// 当开启双字幕且包含任一内嵌字幕轨时，请求引擎将文本字幕统一桥接至上层容器整体排版，避免两套渲染层互相重叠
  private func syncOverlayBridgePreference() {
    let hasDual = hasAnyActiveSubtitle
      && (
        (selectedEmbeddedSubtitleTrackID != nil && selectedSecondaryEmbeddedSubtitleTrackID != nil)
          || (selectedEmbeddedSubtitleTrackID != nil && selectedSecondaryExternalSubtitleID != nil)
          || (selectedExternalSubtitleID != nil && selectedSecondaryEmbeddedSubtitleTrackID != nil)
      )
    engine.setForceOverlaySubtitleBridge(hasDual)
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
    guard launchRequest.isCatalogBacked, duration > 0 else { return }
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
    container.notifyWatchDataChanged()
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

  private func makeDanmakuLookupContext(for stream: ResolvedStream) -> DanmakuLookupContext {
    DanmakuLookupContext(
      canonicalID: launchRequest.isCatalogBacked ? launchRequest.media.canonicalID : nil,
      sourceItemKey: "source:\(stream.sourceID.uuidString):\(stream.remoteItemID)",
      title: launchRequest.media.title,
      originalTitle: launchRequest.media.originalTitle,
      releaseYear: launchRequest.media.releaseYear,
      seasonNumber: currentSeasonNumber,
      episodeNumber: currentEpisodeNumber,
      episodeTitle: currentEpisodeTitle,
      fileName: stream.fileName,
      fileSizeBytes: stream.fileSizeBytes,
      durationSeconds: duration > 0 ? duration : nil
    )
  }

  private func downloadAndParseSubtitle(_ option: ExternalSubtitleOption) async {
    var request = URLRequest(url: option.url)
    request.timeoutInterval = 10
    for (k, v) in option.httpHeaders {
      request.setValue(v, forHTTPHeaderField: k)
    }
    guard let (data, _) = try? await URLSession.shared.data(for: request) else { return }
    let format = option.format
    let cues = try? await Task.detached(priority: .userInitiated) {
      try ExternalSubtitleParser.parse(data: data, formatHint: format)
    }.value
    if let cues {
      subtitleTimelines[option.id] = SubtitleTimeline(cues: cues)
    }
  }

  private func updateSubtitleCues(at time: TimeInterval) {
    guard isSubtitleVisible else {
      if !activeSubtitleCues.isEmpty {
        activeSubtitleCues = []
      }
      if !activeSecondarySubtitleCues.isEmpty {
        activeSecondarySubtitleCues = []
      }
      return
    }

    if let id = selectedExternalSubtitleID,
       let timeline = subtitleTimelines[id]
    {
      activeSubtitleCues = timeline.activeCues(at: time, offset: subtitleOffsetSeconds)
    } else if selectedEmbeddedSubtitleTrackID != nil || !directEmbeddedSubtitleCues.isEmpty {
      if activeSubtitleCues != directEmbeddedSubtitleCues {
        activeSubtitleCues = directEmbeddedSubtitleCues
      }
    } else if !activeSubtitleCues.isEmpty {
      activeSubtitleCues = []
    }

    if let secID = selectedSecondaryExternalSubtitleID,
       let timeline = subtitleTimelines[secID]
    {
      activeSecondarySubtitleCues = timeline.activeCues(at: time, offset: subtitleOffsetSeconds)
    } else if selectedSecondaryEmbeddedSubtitleTrackID != nil || !directSecondaryEmbeddedSubtitleCues.isEmpty {
      if activeSecondarySubtitleCues != directSecondaryEmbeddedSubtitleCues {
        activeSecondarySubtitleCues = directSecondaryEmbeddedSubtitleCues
      }
    } else if !activeSecondarySubtitleCues.isEmpty {
      activeSecondarySubtitleCues = []
    }
  }
}
