import CoreGraphics
import Foundation
import QuartzCore

nonisolated struct DanmakuRenderItem: @unchecked Sendable {
  let id: Int64
  let sprite: DanmakuSprite
  let origin: CGPoint
}

nonisolated enum DanmakuSpawnKind: Sendable {
  case scroll(startX: CGFloat, endX: CGFloat, y: CGFloat, remainingDuration: TimeInterval)
  case fixed(centerX: CGFloat, y: CGFloat, remainingDuration: TimeInterval)
}

nonisolated struct DanmakuSpawnEvent: @unchecked Sendable {
  let id: Int64
  let sprite: DanmakuSprite
  let kind: DanmakuSpawnKind
}

nonisolated struct DanmakuStepResult: @unchecked Sendable {
  let didReset: Bool
  let removedIDs: [Int64]
  let spawned: [DanmakuSpawnEvent]

  static let empty = DanmakuStepResult(didReset: false, removedIDs: [], spawned: [])
}

/// 高性能弹幕渲染引擎：
/// - 亚毫秒时钟锚点插值 + 300ms 抗抖重锚
/// - 先轻量测宽选轨道、再光栅化 `CGImage`，彻底避免高能段无效光栅化
/// - 输出增量 `DanmakuStepResult` 供 Core Animation `CALayer` GPU 硬件合成驱动
/// - 保留 `frameSnapshot` 供单测与兼容校验
@MainActor
final class DanmakuRenderEngine {
  static let fixedDurationSeconds: TimeInterval = 4.0
  /// 提高漂移阈值至 300ms，避免视频引擎回调轻微抖动引发硬重锚跳帧
  static let driftReanchorThreshold: TimeInterval = 0.30
  /// 放宽意外跳变重置阈值至 2.5s（显式 Seek 均走 beginSeek 闸门），防止短时卡顿误清空弹幕
  static let seekJumpThreshold: TimeInterval = 2.5
  static let postSeekTimeoutSeconds: TimeInterval = 2.5
  static let postSeekNearTargetTolerance: TimeInterval = 5.0
  static let postSeekFallbackAdvanceSeconds: TimeInterval = 0.18

  private struct ActiveScrollItem {
    let comment: DanmakuComment
    let sprite: DanmakuSprite
    let trackIndex: Int
    let startTime: TimeInterval
    let speed: CGFloat
    let duration: TimeInterval
    let y: CGFloat
    let canvasWidth: CGFloat
  }

  private struct ActiveFixedItem {
    let comment: DanmakuComment
    let sprite: DanmakuSprite
    let trackIndex: Int
    let startTime: TimeInterval
    let endTime: TimeInterval
    let y: CGFloat
  }

  private(set) var timeline: DanmakuTimeline = .empty
  private(set) var configuration: DanmakuConfiguration = .default
  private(set) var isEnabled: Bool = DanmakuSettingsDefaults.isEnabled
  private(set) var isPlaying: Bool = false
  private(set) var timeOffsetSeconds: TimeInterval = 0
  private(set) var isAwaitingPostSeekPlayback: Bool = false

  private var anchorMediaTime: TimeInterval = 0
  private var anchorHostTime: CFTimeInterval = CACurrentMediaTime()
  private var playbackRate: Double = 1.0
  private var pendingSeekTarget: TimeInterval?
  private var seekInitiatedHostTime: CFTimeInterval = 0
  private var firstPostSeekMediaTime: TimeInterval?
  private var firstPostSeekHostTime: CFTimeInterval = 0

  private var nextCursorIndex: Int = 0
  private var activeScrollItems: [ActiveScrollItem] = []
  private var activeTopItems: [ActiveFixedItem] = []
  private var activeBottomItems: [ActiveFixedItem] = []
  private var lastCanvasSize: CGSize = .zero
  private var lastDisplayScale: CGFloat = 1.0
  private var needsCursorReset: Bool = true
  private var lastEvaluatedDanmakuTime: TimeInterval = 0
  private var scrollTrackCursor: Int = 0
  /// Little's Law 令牌桶：将高密度源稳态发射速率平滑控制在 `maxOnScreenCount / scrollDuration`
  private var scrollEmitTokens: Double = 1.0
  private var lastTokenTime: TimeInterval?

  private let spriteCache = DanmakuSpriteCache()

  var shouldAnimate: Bool {
    isEnabled && isPlaying && !timeline.comments.isEmpty
  }

  var currentPlaybackRate: Float {
    Float(playbackRate)
  }

  var activeOnScreenCount: Int {
    activeScrollItems.count + activeTopItems.count + activeBottomItems.count
  }

  static func platformFontScale(isIOS: Bool, isPhone: Bool) -> CGFloat {
    guard isIOS else { return 1.0 }
    return isPhone ? 0.72 : 0.88
  }

  func setEnabled(_ enabled: Bool) {
    guard isEnabled != enabled else { return }
    isEnabled = enabled
    if !enabled {
      clearActiveItemsAndSprites()
    } else {
      needsCursorReset = true
    }
  }

  func setTimeline(_ newTimeline: DanmakuTimeline) {
    timeline = newTimeline
    clearActiveItemsAndSprites()
    needsCursorReset = true
  }

  func setConfiguration(_ newConfig: DanmakuConfiguration) {
    let fontChanged = newConfig.fontSizePoints != configuration.fontSizePoints
      || newConfig.fontWeightRaw != configuration.fontWeightRaw
      || newConfig.showColored != configuration.showColored
    let layoutChanged = newConfig.displayAreaPercent != configuration.displayAreaPercent
      || newConfig.speedMultiplier != configuration.speedMultiplier
    configuration = newConfig
    if fontChanged || layoutChanged {
      clearActiveItemsAndSprites()
      needsCursorReset = true
    }
  }

  func setTimeOffset(_ offset: TimeInterval) {
    guard abs(timeOffsetSeconds - offset) > 0.001 else { return }
    timeOffsetSeconds = offset
    clearActiveItemsAndSprites()
    needsCursorReset = true
  }

  /// 同步播放时钟；返回 `true` 表示刚刚解除 `isAwaitingPostSeekPlayback` 闸门，宿主应立即刷新图层
  @discardableResult
  func syncClock(
    mediaTime: TimeInterval,
    isPlaying: Bool,
    rate: Float,
    hostTime: CFTimeInterval = CACurrentMediaTime(),
    force: Bool = false
  ) -> Bool {
    let clampedRate = Double(min(max(rate, 0.25), 4.0))

    if isAwaitingPostSeekPlayback {
      self.isPlaying = isPlaying
      playbackRate = clampedRate
      let target = pendingSeekTarget
      let nearTarget = target.map { abs(mediaTime - $0) <= Self.postSeekNearTargetTolerance } ?? true
      let timedOut = (hostTime - seekInitiatedHostTime) >= Self.postSeekTimeoutSeconds

      if !isPlaying {
        // 暂停态 Seek：仅在接近目标点时更新锚点，保持闸门不偷跑发射
        if nearTarget {
          anchorMediaTime = max(mediaTime, 0)
          anchorHostTime = hostTime
        }
        return false
      }

      if !nearTarget && !timedOut {
        // 忽略 Seek 途中底层吐出的旧位置残留回调
        return false
      }

      if timedOut {
        clearPostSeekGate()
        anchorMediaTime = max(mediaTime, 0)
        anchorHostTime = hostTime
        clearActiveItemsAndSprites()
        needsCursorReset = true
        return true
      }

      if let firstTime = firstPostSeekMediaTime {
        let didAdvance = mediaTime > firstTime + 0.01
        let fallbackElapsed = (hostTime - firstPostSeekHostTime) >= Self.postSeekFallbackAdvanceSeconds
        if didAdvance || fallbackElapsed {
          clearPostSeekGate()
          anchorMediaTime = max(mediaTime, 0)
          anchorHostTime = hostTime
          clearActiveItemsAndSprites()
          needsCursorReset = true
          return true
        }
        return false
      } else {
        // 记录抵达目标附近的首个关键帧时间，等待真正前进一帧再放行弹幕
        firstPostSeekMediaTime = mediaTime
        firstPostSeekHostTime = hostTime
        anchorMediaTime = max(mediaTime, 0)
        anchorHostTime = hostTime
        return false
      }
    }

    let interpolated = currentMediaTime(at: hostTime)
    let stateChanged = (self.isPlaying != isPlaying) || abs(self.playbackRate - clampedRate) > 0.001
    let drift = abs(mediaTime - interpolated)

    if force || stateChanged || drift > Self.driftReanchorThreshold {
      anchorMediaTime = max(mediaTime, 0)
      anchorHostTime = hostTime
      self.isPlaying = isPlaying
      playbackRate = clampedRate
    }
    if drift > Self.seekJumpThreshold {
      clearActiveItemsAndSprites()
      needsCursorReset = true
    }
    return false
  }

  /// 显式拖动进度条时立即清屏并开启待起播闸门，直到视频真正抵达新位置并前进一帧再发射弹幕
  func beginSeek(
    to mediaTime: TimeInterval,
    hostTime: CFTimeInterval = CACurrentMediaTime()
  ) {
    let clamped = max(mediaTime, 0)
    anchorMediaTime = clamped
    anchorHostTime = hostTime
    clearActiveItemsAndSprites()
    needsCursorReset = true
    isAwaitingPostSeekPlayback = true
    pendingSeekTarget = clamped
    seekInitiatedHostTime = hostTime
    firstPostSeekMediaTime = nil
    firstPostSeekHostTime = 0
  }

  func handleSeek(
    to mediaTime: TimeInterval,
    hostTime: CFTimeInterval = CACurrentMediaTime()
  ) {
    clearPostSeekGate()
    anchorMediaTime = max(mediaTime, 0)
    anchorHostTime = hostTime
    clearActiveItemsAndSprites()
    needsCursorReset = true
  }

  func currentMediaTime(at hostTime: CFTimeInterval = CACurrentMediaTime()) -> TimeInterval {
    guard isPlaying else { return anchorMediaTime }
    let elapsed = max(hostTime - anchorHostTime, 0)
    return max(anchorMediaTime + elapsed * playbackRate, 0)
  }

  func clear() {
    clearPostSeekGate()
    timeline = .empty
    clearActiveItemsAndSprites()
    nextCursorIndex = 0
    needsCursorReset = false
  }

  private func clearPostSeekGate() {
    isAwaitingPostSeekPlayback = false
    pendingSeekTarget = nil
    seekInitiatedHostTime = 0
    firstPostSeekMediaTime = nil
    firstPostSeekHostTime = 0
  }

  /// 增量步进方法：供 Core Animation `CALayer` 宿主在低频定时器（~20Hz）或状态变更时调用
  func step(
    at hostTime: CFTimeInterval,
    canvasSize: CGSize,
    displayScale: CGFloat,
    bottomSubtitleClearance: CGFloat,
    topSafeMargin: CGFloat = 12,
    isIOS: Bool = false,
    isPhone: Bool = false
  ) -> DanmakuStepResult {
    if isAwaitingPostSeekPlayback {
      if activeOnScreenCount > 0 {
        clearActiveItemsAndSprites()
        return DanmakuStepResult(didReset: true, removedIDs: [], spawned: [])
      }
      return .empty
    }

    guard isEnabled,
          !timeline.comments.isEmpty,
          canvasSize.width > 10,
          canvasSize.height > 10
    else {
      let hadActive = activeOnScreenCount > 0
      if hadActive {
        clearActiveItemsAndSprites()
        return DanmakuStepResult(didReset: true, removedIDs: [], spawned: [])
      }
      return .empty
    }

    var didReset = false
    let scaleChanged = abs(displayScale - lastDisplayScale) > 0.05
    let sizeChanged = abs(canvasSize.width - lastCanvasSize.width) > 4
      || abs(canvasSize.height - lastCanvasSize.height) > 4
    if scaleChanged || sizeChanged {
      clearActiveItemsAndSprites()
      lastCanvasSize = canvasSize
      lastDisplayScale = displayScale
      needsCursorReset = true
      didReset = true
    }

    let nowTime = currentMediaTime(at: hostTime) + timeOffsetSeconds
    let fontSize = CGFloat(configuration.fontSizePoints) * Self.platformFontScale(isIOS: isIOS, isPhone: isPhone)
    let scrollDuration = baseScrollDuration(forWidth: canvasSize.width)

    var removedIDs: [Int64] = []
    var spawned: [DanmakuSpawnEvent] = []

    if needsCursorReset || nowTime < lastEvaluatedDanmakuTime - Self.seekJumpThreshold {
      didReset = true
      resetCursor(
        at: nowTime,
        scrollDuration: scrollDuration,
        canvasSize: canvasSize,
        displayScale: displayScale,
        fontSize: fontSize,
        bottomSubtitleClearance: bottomSubtitleClearance,
        topSafeMargin: topSafeMargin,
        spawnedOut: &spawned
      )
      needsCursorReset = false
    } else {
      removedIDs = evictExpired(at: nowTime)
      emitDueComments(
        upTo: nowTime,
        scrollDuration: scrollDuration,
        canvasSize: canvasSize,
        displayScale: displayScale,
        fontSize: fontSize,
        bottomSubtitleClearance: bottomSubtitleClearance,
        topSafeMargin: topSafeMargin,
        spawnedOut: &spawned
      )
    }

    lastEvaluatedDanmakuTime = nowTime
    return DanmakuStepResult(didReset: didReset, removedIDs: removedIDs, spawned: spawned)
  }

  /// 返回指定时刻全部活跃渲染项快照（供单测及调试使用）
  func frameSnapshot(
    at hostTime: CFTimeInterval,
    canvasSize: CGSize,
    displayScale: CGFloat,
    bottomSubtitleClearance: CGFloat,
    topSafeMargin: CGFloat = 12,
    isIOS: Bool = false,
    isPhone: Bool = false
  ) -> [DanmakuRenderItem] {
    _ = step(
      at: hostTime,
      canvasSize: canvasSize,
      displayScale: displayScale,
      bottomSubtitleClearance: bottomSubtitleClearance,
      topSafeMargin: topSafeMargin,
      isIOS: isIOS,
      isPhone: isPhone
    )
    let nowTime = currentMediaTime(at: hostTime) + timeOffsetSeconds
    return buildRenderItems(at: nowTime, canvasWidth: canvasSize.width)
  }

  /// 双校验滚动轨道冲突检测（供单测直接验证）：
  /// 1. 前一条尾部已入屏并留出 `minGap`；
  /// 2. 新弹幕左边缘到达画布左边界时刻 >= 前一条尾部离开左边界时刻。
  nonisolated static func canPlaceScrollComment(
    existingRightEdgeAtNow: CGFloat,
    existingSpeed: CGFloat,
    newWidth: CGFloat,
    newSpeed: CGFloat,
    canvasWidth: CGFloat,
    minGap: CGFloat
  ) -> Bool {
    guard existingRightEdgeAtNow + minGap <= canvasWidth else {
      return false
    }
    guard existingSpeed > 0, newSpeed > 0 else {
      return false
    }
    let existingExitTime = existingRightEdgeAtNow / existingSpeed
    let newArriveLeftTime = canvasWidth / newSpeed
    return newArriveLeftTime >= existingExitTime
  }

  // MARK: - Private

  private func baseScrollDuration(forWidth width: CGFloat) -> TimeInterval {
    let widthFactor = min(max(Double(width) / 1280.0, 0.85), 1.35)
    let raw = (8.0 * widthFactor) / max(configuration.speedMultiplier, 0.5)
    return min(max(raw, 4.0), 16.0)
  }

  /// 基准匀速 + 温和长度加成，收窄长短弹幕速度差以消除短弹幕锁轨引发的周期性空白
  private func scrollKinematics(
    spriteWidth: CGFloat,
    canvasWidth: CGFloat,
    baseDuration: TimeInterval
  ) -> (speed: CGFloat, duration: TimeInterval) {
    let referenceWidth: CGFloat = 180
    let baseSpeed = (canvasWidth + referenceWidth) / CGFloat(baseDuration)
    let widthAdjustment = min(max(spriteWidth - referenceWidth, -80), 360) / 1800.0
    let speed = max(baseSpeed * (1.0 + widthAdjustment), 40)
    let duration = TimeInterval((canvasWidth + spriteWidth) / speed)
    return (speed, duration)
  }

  private func clearActiveItemsAndSprites() {
    activeScrollItems.removeAll(keepingCapacity: false)
    activeTopItems.removeAll(keepingCapacity: false)
    activeBottomItems.removeAll(keepingCapacity: false)
    scrollTrackCursor = 0
    scrollEmitTokens = 1.0
    lastTokenTime = nil
    spriteCache.clear()
  }

  @discardableResult
  private func evictExpired(at nowTime: TimeInterval) -> [Int64] {
    var removed: [Int64] = []
    activeScrollItems.removeAll { item in
      let expired = (nowTime - item.startTime) >= item.duration
      if expired {
        spriteCache.evict(commentID: item.comment.id)
        removed.append(item.comment.id)
      }
      return expired
    }
    activeTopItems.removeAll { item in
      let expired = nowTime >= item.endTime
      if expired {
        spriteCache.evict(commentID: item.comment.id)
        removed.append(item.comment.id)
      }
      return expired
    }
    activeBottomItems.removeAll { item in
      let expired = nowTime >= item.endTime
      if expired {
        spriteCache.evict(commentID: item.comment.id)
        removed.append(item.comment.id)
      }
      return expired
    }
    return removed
  }

  /// 重置游标至当前播放时刻（不回溯历史窗口），保留 50ms 容差避免毫秒级调度抖动跳过当前瞬间弹幕
  private func resetCursor(
    at targetTime: TimeInterval,
    scrollDuration: TimeInterval,
    canvasSize: CGSize,
    displayScale: CGFloat,
    fontSize: CGFloat,
    bottomSubtitleClearance: CGFloat,
    topSafeMargin: CGFloat,
    spawnedOut: inout [DanmakuSpawnEvent]
  ) {
    clearActiveItemsAndSprites()
    nextCursorIndex = timeline.lowerBound(for: max(targetTime - 0.05, 0))
    emitDueComments(
      upTo: targetTime,
      scrollDuration: scrollDuration,
      canvasSize: canvasSize,
      displayScale: displayScale,
      fontSize: fontSize,
      bottomSubtitleClearance: bottomSubtitleClearance,
      topSafeMargin: topSafeMargin,
      spawnedOut: &spawnedOut
    )
  }

  private func emitDueComments(
    upTo nowTime: TimeInterval,
    scrollDuration: TimeInterval,
    canvasSize: CGSize,
    displayScale: CGFloat,
    fontSize: CGFloat,
    bottomSubtitleClearance: CGFloat,
    topSafeMargin: CGFloat,
    spawnedOut: inout [DanmakuSpawnEvent]
  ) {
    let comments = timeline.comments
    let maxCount = configuration.maxOnScreenCount
    let rowHeight = fontSize * 1.32
    let areaFraction = CGFloat(configuration.displayAreaPercent) / 100.0
    let bottomReserve = configuration.displayAreaPercent >= 100 ? max(bottomSubtitleClearance, 0) : 0
    let scrollAreaHeight = max(canvasSize.height - topSafeMargin - bottomReserve, rowHeight) * areaFraction
    let scrollTrackCount = max(Int(floor(scrollAreaHeight / rowHeight)), 1)
    let fixedAreaHeight = max(canvasSize.height - topSafeMargin - max(bottomSubtitleClearance, 0), rowHeight)
    let fixedTrackCount = max(Int(floor((fixedAreaHeight * 0.45) / rowHeight)), 1)
    let minGap = max(fontSize * 1.2, 24)
    let maxScrollSpawnsPerTick = max(2, scrollTrackCount / 3)
    var scrollSpawnsThisTick = 0

    // 当设置了同屏上限时，按 Little's Law（M / D）推进令牌桶均流，彻底消除「瞬间塞满 → 长段空白」方波
    if maxCount > 0 {
      let steadyRate = Double(maxCount) / max(scrollDuration, 1.0)
      let maxBurst = min(max(Double(maxCount) * 0.06, 1.5), 3.0)
      if let prev = lastTokenTime {
        let dt = max(nowTime - prev, 0)
        scrollEmitTokens = min(scrollEmitTokens + dt * steadyRate, maxBurst)
      } else {
        scrollEmitTokens = min(1.0, maxBurst)
      }
      lastTokenTime = nowTime
    }

    while nextCursorIndex < comments.count {
      let comment = comments[nextCursorIndex]
      if comment.timeSeconds > nowTime {
        break
      }

      // 极端高能段积压超过 1.2s 的过时弹幕直接跳过，不延迟冒出
      if nowTime - comment.timeSeconds > 1.2 {
        nextCursorIndex += 1
        continue
      }

      // 滚动弹幕在有上限时优先按令牌桶均匀抽样跳过，避免积压拖慢或触发硬上限长空窗
      if comment.mode.isScrollLike {
        if maxCount > 0 {
          if scrollEmitTokens < 1.0 {
            nextCursorIndex += 1
            continue
          }
        } else if scrollSpawnsThisTick >= maxScrollSpawnsPerTick {
          // 无上限模式沿用单 tick 软节拍，超出部分留在队列待下一拍错峰滑入
          break
        }
      }

      nextCursorIndex += 1

      if maxCount > 0 && activeOnScreenCount >= maxCount {
        continue
      }

      switch comment.mode {
      case .scroll, .reverseScroll:
        // 先用轻量纯测宽选轨道，确认能入屏后再光栅化 CGImage
        let measured = spriteCache.measureSize(
          for: comment.text,
          fontSize: fontSize,
          fontWeight: configuration.fontWeight
        )
        let estimated = scrollKinematics(
          spriteWidth: measured.width,
          canvasWidth: canvasSize.width,
          baseDuration: scrollDuration
        )
        guard let track = pickScrollTrack(
          trackCount: scrollTrackCount,
          evalTime: nowTime,
          newWidth: measured.width,
          newSpeed: estimated.speed,
          canvasWidth: canvasSize.width,
          minGap: minGap
        ) else {
          continue
        }
        guard let sprite = spriteCache.sprite(
          for: comment,
          fontSize: fontSize,
          fontWeight: configuration.fontWeight,
          displayScale: displayScale
        ) else {
          continue
        }
        let kinematics = scrollKinematics(
          spriteWidth: sprite.pointSize.width,
          canvasWidth: canvasSize.width,
          baseDuration: scrollDuration
        )
        let y = topSafeMargin + CGFloat(track) * rowHeight
        activeScrollItems.append(
          ActiveScrollItem(
            comment: comment,
            sprite: sprite,
            trackIndex: track,
            startTime: nowTime,
            speed: kinematics.speed,
            duration: kinematics.duration,
            y: y,
            canvasWidth: canvasSize.width
          )
        )
        let startX: CGFloat = comment.mode == .reverseScroll ? -sprite.pointSize.width : canvasSize.width
        let endX: CGFloat = comment.mode == .reverseScroll ? canvasSize.width : -sprite.pointSize.width
        spawnedOut.append(
          DanmakuSpawnEvent(
            id: comment.id,
            sprite: sprite,
            kind: .scroll(startX: startX, endX: endX, y: y, remainingDuration: kinematics.duration)
          )
        )
        if maxCount > 0 {
          scrollEmitTokens = max(scrollEmitTokens - 1.0, 0)
        }
        scrollSpawnsThisTick += 1

      case .top:
        guard let track = pickFixedTrack(
          items: activeTopItems,
          trackCount: fixedTrackCount,
          evalTime: nowTime
        ) else {
          continue
        }
        guard let sprite = spriteCache.sprite(
          for: comment,
          fontSize: fontSize,
          fontWeight: configuration.fontWeight,
          displayScale: displayScale
        ) else {
          continue
        }
        let y = topSafeMargin + CGFloat(track) * rowHeight
        activeTopItems.append(
          ActiveFixedItem(
            comment: comment,
            sprite: sprite,
            trackIndex: track,
            startTime: nowTime,
            endTime: nowTime + Self.fixedDurationSeconds,
            y: y
          )
        )
        spawnedOut.append(
          DanmakuSpawnEvent(
            id: comment.id,
            sprite: sprite,
            kind: .fixed(centerX: canvasSize.width * 0.5, y: y, remainingDuration: Self.fixedDurationSeconds)
          )
        )

      case .bottom:
        guard let track = pickFixedTrack(
          items: activeBottomItems,
          trackCount: fixedTrackCount,
          evalTime: nowTime
        ) else {
          continue
        }
        guard let sprite = spriteCache.sprite(
          for: comment,
          fontSize: fontSize,
          fontWeight: configuration.fontWeight,
          displayScale: displayScale
        ) else {
          continue
        }
        let baseline = canvasSize.height - max(bottomSubtitleClearance, 20)
        let y = baseline - CGFloat(track + 1) * rowHeight
        activeBottomItems.append(
          ActiveFixedItem(
            comment: comment,
            sprite: sprite,
            trackIndex: track,
            startTime: nowTime,
            endTime: nowTime + Self.fixedDurationSeconds,
            y: y
          )
        )
        spawnedOut.append(
          DanmakuSpawnEvent(
            id: comment.id,
            sprite: sprite,
            kind: .fixed(centerX: canvasSize.width * 0.5, y: y, remainingDuration: Self.fixedDurationSeconds)
          )
        )
      }
    }
  }

  /// 最大空隙优先选轨（空轨道之间按轮转游标错开相邻行，避免垂直扎堆成弹幕墙）
  private func pickScrollTrack(
    trackCount: Int,
    evalTime: TimeInterval,
    newWidth: CGFloat,
    newSpeed: CGFloat,
    canvasWidth: CGFloat,
    minGap: CGFloat
  ) -> Int? {
    var bestValidTrack: Int?
    var bestValidRightEdge = CGFloat.greatestFiniteMagnitude
    var bestFallbackTrack = 0
    var bestFallbackRightEdge = CGFloat.greatestFiniteMagnitude

    // 先从轮转游标查找完全空闲的轨道，错开相邻行分布
    for offset in 0..<trackCount {
      let track = (scrollTrackCursor + offset) % trackCount
      if !activeScrollItems.contains(where: { $0.trackIndex == track }) {
        scrollTrackCursor = (track + 1) % trackCount
        return track
      }
    }

    // 所有轨道均已有弹幕时，选择右侧空隙最大（existingRight 最小）的合法轨道
    for track in 0..<trackCount {
      guard let last = activeScrollItems.last(where: { $0.trackIndex == track }) else {
        scrollTrackCursor = (track + 1) % trackCount
        return track
      }
      let elapsed = max(evalTime - last.startTime, 0)
      let existingLeft = last.canvasWidth - CGFloat(elapsed) * last.speed
      let existingRight = existingLeft + last.sprite.pointSize.width
      if existingRight < bestFallbackRightEdge {
        bestFallbackRightEdge = existingRight
        bestFallbackTrack = track
      }
      if Self.canPlaceScrollComment(
        existingRightEdgeAtNow: existingRight,
        existingSpeed: last.speed,
        newWidth: newWidth,
        newSpeed: newSpeed,
        canvasWidth: canvasWidth,
        minGap: minGap
      ), existingRight < bestValidRightEdge {
        bestValidRightEdge = existingRight
        bestValidTrack = track
      }
    }

    if let bestValidTrack {
      scrollTrackCursor = (bestValidTrack + 1) % trackCount
      return bestValidTrack
    }
    if configuration.allowOverlap {
      scrollTrackCursor = (bestFallbackTrack + 1) % trackCount
      return bestFallbackTrack
    }
    return nil
  }

  private func pickFixedTrack(
    items: [ActiveFixedItem],
    trackCount: Int,
    evalTime: TimeInterval
  ) -> Int? {
    for track in 0..<trackCount {
      let occupied = items.contains { $0.trackIndex == track && evalTime < $0.endTime }
      if !occupied { return track }
    }
    return configuration.allowOverlap ? 0 : nil
  }

  private func buildRenderItems(at nowTime: TimeInterval, canvasWidth: CGFloat) -> [DanmakuRenderItem] {
    var out: [DanmakuRenderItem] = []
    out.reserveCapacity(activeOnScreenCount)

    for item in activeScrollItems {
      let elapsed = max(nowTime - item.startTime, 0)
      let x = item.comment.mode == .reverseScroll
        ? -item.sprite.pointSize.width + CGFloat(elapsed) * item.speed
        : canvasWidth - CGFloat(elapsed) * item.speed
      out.append(DanmakuRenderItem(id: item.comment.id, sprite: item.sprite, origin: CGPoint(x: x, y: item.y)))
    }

    for item in activeTopItems {
      let x = (canvasWidth - item.sprite.pointSize.width) * 0.5
      out.append(DanmakuRenderItem(id: item.comment.id, sprite: item.sprite, origin: CGPoint(x: x, y: item.y)))
    }

    for item in activeBottomItems {
      let x = (canvasWidth - item.sprite.pointSize.width) * 0.5
      out.append(DanmakuRenderItem(id: item.comment.id, sprite: item.sprite, origin: CGPoint(x: x, y: item.y)))
    }

    return out
  }
}
