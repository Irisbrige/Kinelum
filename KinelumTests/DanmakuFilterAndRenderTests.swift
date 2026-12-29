import CoreGraphics
import Foundation
@testable import Kinelum
import QuartzCore
import Testing

@Suite(.serialized)
struct DanmakuFilterAndRenderTests {
  @Test @MainActor func appearanceStoreDefaultsToDisabledAndPersistsToggle() throws {
    let suiteName = "DanmakuAppearanceTest-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store1 = DanmakuAppearanceStore(defaults: defaults)
    #expect(store1.isEnabled == false)
    #expect(store1.configuration == .default)

    store1.isEnabled = true
    store1.configuration.opacity = 0.65
    store1.configuration.displayAreaPercent = 75
    _ = store1.addBlockedKeyword("剧透")

    let store2 = DanmakuAppearanceStore(defaults: defaults)
    #expect(store2.isEnabled == true)
    #expect(store2.configuration.opacity == 0.65)
    #expect(store2.configuration.displayAreaPercent == 75)
    #expect(store2.configuration.blockedKeywords == ["剧透"])
  }

  @Test func filterEngineHandlesModeColorKeywordAndRegexSafety() {
    let comments = [
      DanmakuComment(id: 1, timeSeconds: 1, mode: .scroll, colorRGB: 0xFF0000, text: "前方高能"),
      DanmakuComment(id: 2, timeSeconds: 2, mode: .top, colorRGB: 0x00FF00, text: "剧透预警"),
      DanmakuComment(id: 3, timeSeconds: 3, mode: .bottom, colorRGB: 0xFFFFFF, text: "ABC-123"),
    ]

    var cfg = DanmakuConfiguration.default
    cfg.showTop = false
    cfg.showColored = false
    cfg.blockedKeywords = ["/[invalid/", #"/^abc-\d+$/"#]

    let filtered = DanmakuFilterEngine.filter(comments, config: cfg)
    #expect(filtered.count == 1)
    #expect(filtered[0].id == 1)
    #expect(filtered[0].colorRGB == 0xFFFFFF)

    var kwCfg = DanmakuConfiguration.default
    kwCfg.blockedKeywords = ["高能"]
    #expect(DanmakuFilterEngine.filter(comments, config: kwCfg).map(\.id) == [2, 3])
  }

  @Test func timelineLowerBoundAndScrollCollisionChecks() {
    let timeline = DanmakuTimeline(comments: [
      DanmakuComment(id: 1, timeSeconds: 1.0, text: "a"),
      DanmakuComment(id: 2, timeSeconds: 5.0, text: "b"),
      DanmakuComment(id: 3, timeSeconds: 5.0, text: "c"),
      DanmakuComment(id: 4, timeSeconds: 10.0, text: "d"),
    ])
    #expect(timeline.lowerBound(for: 0.0) == 0)
    #expect(timeline.lowerBound(for: 5.0) == 1)
    #expect(timeline.lowerBound(for: 6.0) == 3)
    #expect(timeline.lowerBound(for: 99.0) == 4)

    // 前一条还没离开右边界足够间距 -> 不可放置
    #expect(
      DanmakuRenderEngine.canPlaceScrollComment(
        existingRightEdgeAtNow: 1270,
        existingSpeed: 150,
        newWidth: 200,
        newSpeed: 160,
        canvasWidth: 1280,
        minGap: 24
      ) == false
    )
    // 新弹幕太快会追尾前一条 -> 不可放置
    #expect(
      DanmakuRenderEngine.canPlaceScrollComment(
        existingRightEdgeAtNow: 1000,
        existingSpeed: 100,
        newWidth: 500,
        newSpeed: 300,
        canvasWidth: 1280,
        minGap: 24
      ) == false
    )
    // 安全间距且不会追尾 -> 可放置
    #expect(
      DanmakuRenderEngine.canPlaceScrollComment(
        existingRightEdgeAtNow: 900,
        existingSpeed: 150,
        newWidth: 200,
        newSpeed: 160,
        canvasWidth: 1280,
        minGap: 24
      ) == true
    )
  }

  @Test @MainActor func renderEngineInterpolatesClockAndEntersFromRightEdge() {
    let engine = DanmakuRenderEngine()
    engine.setEnabled(true)
    engine.setTimeline(
      DanmakuTimeline(comments: [
        DanmakuComment(id: 1, timeSeconds: 10.0, mode: .scroll, text: "历史弹幕不应铺屏"),
        DanmakuComment(id: 2, timeSeconds: 12.0, mode: .scroll, text: "从右侧滑入弹幕"),
        DanmakuComment(id: 3, timeSeconds: 12.0, mode: .top, text: "顶部固定"),
        DanmakuComment(id: 4, timeSeconds: 12.0, mode: .bottom, text: "底部避让字幕"),
      ])
    )

    engine.syncClock(mediaTime: 10.0, isPlaying: true, rate: 2.0, hostTime: 100.0, force: true)
    #expect(abs(engine.currentMediaTime(at: 101.5) - 13.0) < 0.001)

    // Seek 到 12.0s：跳过 < 12.0s 的历史弹幕 #1，仅显示当前时刻的 #2/#3/#4，且 #2 从屏幕最右边缘开始
    let size = CGSize(width: 1280, height: 720)
    engine.handleSeek(to: 12.0, hostTime: 200.0)
    let items = engine.frameSnapshot(
      at: 200.0,
      canvasSize: size,
      displayScale: 2.0,
      bottomSubtitleClearance: 100,
      topSafeMargin: 12
    )
    #expect(items.contains(where: { $0.id == 1 }) == false)
    #expect(items.count == 3)
    if let scroll = items.first(where: { $0.id == 2 }) {
      #expect(scroll.origin.x == size.width)
    } else {
      Issue.record("Expected scroll comment #2 to enter from right edge")
    }
    if let bottom = items.first(where: { $0.id == 4 }) {
      // 底部弹幕必须位于字幕避让区上方
      #expect(bottom.origin.y + bottom.sprite.pointSize.height <= 720 - 100 + 25)
    }

    // 连续推进 hostTime 时，滚动弹幕 X 坐标必须严格单调向左移动
    let x0 = engine.frameSnapshot(at: 200.0, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      .first(where: { $0.id == 2 })?.origin.x
    let x1 = engine.frameSnapshot(at: 200.016, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      .first(where: { $0.id == 2 })?.origin.x
    let x2 = engine.frameSnapshot(at: 200.5, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      .first(where: { $0.id == 2 })?.origin.x
    let x3 = engine.frameSnapshot(at: 201.0, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      .first(where: { $0.id == 2 })?.origin.x
    if let x0, let x1, let x2, let x3 {
      #expect(x1 < x0)
      #expect(x2 < x1)
      #expect(x3 < x2)
    } else {
      Issue.record("Expected scroll comment #2 to remain visible across frames")
    }

    // 暂停后推进 hostTime，位置保持静止
    engine.syncClock(mediaTime: 14.0, isPlaying: false, rate: 2.0, hostTime: 201.0, force: true)
    let px0 = engine.frameSnapshot(at: 201.0, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      .first(where: { $0.id == 2 })?.origin.x
    let px1 = engine.frameSnapshot(at: 202.0, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      .first(where: { $0.id == 2 })?.origin.x
    #expect(px0 != nil && px0 == px1)

    engine.setEnabled(false)
    #expect(engine.activeOnScreenCount == 0)
  }

  @Test @MainActor func spriteCacheMeasureDoesNotRasterizeAndEvictsInO1() throws {
    let cache = DanmakuSpriteCache()
    let stroke20 = DanmakuSpriteCache.strokeWidth(for: 20)
    #expect(stroke20 >= 0.85 && stroke20 <= 1.5)
    #expect(abs(stroke20 - 1.1) < 0.01)

    let measured = cache.measureSize(for: "轻量测宽文本", fontSize: 20, fontWeight: .semibold)
    #expect(measured.width > 10)
    #expect(measured.height > 10)
    #expect(cache.cachedSpriteCount == 0)

    let c0 = DanmakuComment(id: 100, timeSeconds: 0, text: "轻量测宽文本")
    let s0 = try #require(cache.sprite(for: c0, fontSize: 20, fontWeight: .semibold, displayScale: 2.0))
    #expect(s0.pointSize == measured)

    let c1 = DanmakuComment(id: 101, timeSeconds: 1, text: "弹幕一")
    let c2 = DanmakuComment(id: 102, timeSeconds: 2, text: "弹幕二")
    #expect(cache.sprite(for: c1, fontSize: 20, fontWeight: .semibold, displayScale: 2.0) != nil)
    #expect(cache.sprite(for: c2, fontSize: 20, fontWeight: .semibold, displayScale: 2.0) != nil)
    #expect(cache.cachedSpriteCount == 3)

    // 切换字重应按 StyleSignature 整表重建缓存
    #expect(cache.sprite(for: c1, fontSize: 20, fontWeight: .regular, displayScale: 2.0) != nil)
    #expect(cache.cachedSpriteCount == 1)
    #expect(cache.sprite(for: c2, fontSize: 20, fontWeight: .regular, displayScale: 2.0) != nil)
    #expect(cache.cachedSpriteCount == 2)

    cache.evict(commentID: 101)
    #expect(cache.cachedSpriteCount == 1)
    cache.clear()
    #expect(cache.cachedSpriteCount == 0)
  }

  @Test @MainActor func renderEngineStepEmitsIncrementalEventsAndIgnoresSmallDrift() {
    let engine = DanmakuRenderEngine()
    engine.setEnabled(true)
    engine.setTimeline(
      DanmakuTimeline(comments: [
        DanmakuComment(id: 1, timeSeconds: 10.0, mode: .scroll, text: "历史弹幕"),
        DanmakuComment(id: 2, timeSeconds: 12.0, mode: .scroll, text: "滚动一"),
        DanmakuComment(id: 3, timeSeconds: 13.0, mode: .scroll, text: "滚动二"),
      ])
    )
    engine.syncClock(mediaTime: 10.0, isPlaying: true, rate: 1.0, hostTime: 100.0, force: true)

    // 150ms 小抖动（< 300ms 阈值）不应触发硬重锚
    engine.syncClock(mediaTime: 10.15, isPlaying: true, rate: 1.0, hostTime: 100.0, force: false)
    #expect(abs(engine.currentMediaTime(at: 100.0) - 10.0) < 0.001)

    // Seek 到 12.0s 时，跳过 10.0s 历史弹幕，仅发射 #2 且从屏幕最右边缘完整时长滑入
    let size = CGSize(width: 1280, height: 720)
    engine.handleSeek(to: 12.0, hostTime: 200.0)
    let firstStep = engine.step(at: 200.0, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
    #expect(firstStep.didReset == true)
    #expect(firstStep.spawned.map(\.id) == [2])
    if case let .scroll(startX, endX, _, remaining) = firstStep.spawned[0].kind {
      #expect(startX == size.width)
      #expect(endX < 0)
      #expect(remaining >= 6.0 && remaining <= 10.0)
    } else {
      Issue.record("Expected scroll spawn event")
    }

    // 推进到 13.1s：只应增量发射 #3，不触发 reset
    let secondStep = engine.step(at: 201.1, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
    #expect(secondStep.didReset == false)
    #expect(secondStep.spawned.map(\.id) == [3])

    // 推进到 22.0s：#2 过期回收
    let thirdStep = engine.step(at: 210.0, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
    #expect(thirdStep.removedIDs.contains(2))
  }

  @Test @MainActor func filterSpreadsIntegerClusteredCommentsAndEngineEmitsSmoothly() {
    var raw: [DanmakuComment] = []
    for i in 0..<18 {
      raw.append(DanmakuComment(id: Int64(i + 1), timeSeconds: 1.0, mode: .scroll, text: "整秒一波\(i)"))
    }
    raw.append(DanmakuComment(id: 999, timeSeconds: 1.0, mode: .top, text: "顶部保持整秒"))
    for i in 0..<18 {
      raw.append(DanmakuComment(id: Int64(100 + i), timeSeconds: 2.0, mode: .scroll, text: "整秒二波\(i)"))
    }

    let filtered = DanmakuFilterEngine.filter(raw, config: .default)
    #expect(filtered.count == raw.count)

    // 顶部弹幕保留原始 1.0s 时间戳
    let topItem = filtered.first(where: { $0.id == 999 })
    #expect(topItem?.timeSeconds == 1.0)

    // 全量数组严格非递减
    for i in 1..<filtered.count {
      #expect(filtered[i].timeSeconds >= filtered[i - 1].timeSeconds)
    }

    // 第一簇与第二簇的滚动弹幕应均匀分散在 [1.0, 2.0) 与 [2.0, 3.0)
    let wave1Times = filtered.filter { (1...18).contains($0.id) }.map(\.timeSeconds)
    let wave2Times = filtered.filter { (100...117).contains($0.id) }.map(\.timeSeconds)
    #expect(Set(wave1Times).count == 18)
    #expect(Set(wave2Times).count == 18)
    #expect((wave1Times.max() ?? 0) < 2.0)
    #expect((wave2Times.max() ?? 0) < 3.0)

    // 按 50ms tick 连续推进 2.0s，发射应均匀分散到多个 tick
    let engine = DanmakuRenderEngine()
    engine.setEnabled(true)
    engine.setTimeline(DanmakuTimeline(comments: filtered))
    engine.syncClock(mediaTime: 1.0, isPlaying: true, rate: 1.0, hostTime: 100.0, force: true)

    var ticksWithSpawns = 0
    var maxScrollInSingleTick = 0
    let size = CGSize(width: 1280, height: 720)
    for stepIndex in 0..<40 {
      let hostTime = 100.0 + Double(stepIndex) * 0.05
      let res = engine.step(at: hostTime, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      let scrollCount = res.spawned.filter {
        if case .scroll = $0.kind { return true }
        return false
      }.count
      if scrollCount > 0 {
        ticksWithSpawns += 1
        maxScrollInSingleTick = max(maxScrollInSingleTick, scrollCount)
      }
    }
    #expect(ticksWithSpawns >= 10)
    #expect(maxScrollInSingleTick <= 6)
  }

  @Test @MainActor func highDensityStreamMaintainsSteadyFlowWithoutBlankWaves() {
    // 复现《西虹市首富》密度：25 秒 × 每秒 18 条 100% 整秒聚集滚动弹幕
    var raw: [DanmakuComment] = []
    var id: Int64 = 1
    for sec in 0..<25 {
      for j in 0..<18 {
        raw.append(
          DanmakuComment(
            id: id,
            timeSeconds: Double(sec),
            mode: .scroll,
            text: "高能弹幕\(sec)-\(j)"
          )
        )
        id += 1
      }
    }

    let filtered = DanmakuFilterEngine.filter(raw, config: .default)
    let engine = DanmakuRenderEngine()
    engine.setEnabled(true)
    engine.setConfiguration(.default) // maxOnScreenCount = 60
    engine.setTimeline(DanmakuTimeline(comments: filtered))
    engine.syncClock(mediaTime: 0.0, isPlaying: true, rate: 1.0, hostTime: 100.0, force: true)

    let size = CGSize(width: 1280, height: 720)
    var emitTimes: [Double] = []
    var spawnsPerSecond: [Int: Int] = [:]
    var maxActiveObserved = 0

    for stepIndex in 0..<500 {
      let elapsed = Double(stepIndex) * 0.05
      let res = engine.step(at: 100.0 + elapsed, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
      maxActiveObserved = max(maxActiveObserved, engine.activeOnScreenCount)
      if !res.spawned.isEmpty {
        emitTimes.append(elapsed)
        spawnsPerSecond[Int(elapsed), default: 0] += res.spawned.count
      }
    }

    #expect(maxActiveObserved <= DanmakuSettingsDefaults.maxOnScreenCount)
    #expect(emitTimes.count >= 100)

    // 任意两次发射之间的最大空白不得超过 0.50s（此前硬上限锁死会出现 ~4.7s 空白）
    var maxGap: Double = 0
    for i in 1..<emitTimes.count {
      maxGap = max(maxGap, emitTimes[i] - emitTimes[i - 1])
    }
    #expect(maxGap <= 0.50)

    // 稳态期 8..24s 每一秒都必须持续有弹幕发射
    for sec in 8...24 {
      #expect((spawnsPerSecond[sec] ?? 0) >= 4)
    }
  }

  @Test @MainActor func layerHostControllerBakesPositionAndRemovesAnimationsOnPause() throws {
    let engine = DanmakuRenderEngine()
    engine.setEnabled(true)
    engine.setTimeline(
      DanmakuTimeline(comments: [
        DanmakuComment(id: 42, timeSeconds: 0.0, mode: .scroll, text: "暂停定格测试"),
      ])
    )
    engine.syncClock(mediaTime: 0.0, isPlaying: true, rate: 1.0, force: true)

    let host = DanmakuLayerHostController()
    host.updateBounds(CGRect(x: 0, y: 0, width: 1280, height: 720))
    host.configure(
      engine: engine,
      isEnabled: true,
      isPlaying: true,
      hasComments: true,
      playbackRate: 1.0,
      opacity: 0.85,
      timelineVersion: 1,
      bottomClearance: 74,
      topMargin: 18,
      displayScale: 2.0,
      isIOS: false,
      isPhone: false
    )

    #expect(host.containerLayer.bounds.size == CGSize(width: 1280, height: 720))
    #expect(engine.activeOnScreenCount == 1)
    #expect(host.activeLayerCount == 1)
    let layer = try #require(host.layer(for: 42))
    #expect(host.containerLayer.speed == 1.0)
    #expect(host.containerLayer.timeOffset == 0)
    let initialAnim = try #require(layer.animation(forKey: DanmakuLayerHostController.scrollAnimationKey) as? CABasicAnimation)
    let initialDuration = initialAnim.duration

    // 暂停：应烘焙坐标并彻底移除动画，父层时间线保持标准 speed = 1 / timeOffset = 0
    host.configure(
      engine: engine,
      isEnabled: true,
      isPlaying: false,
      hasComments: true,
      playbackRate: 1.0,
      opacity: 0.85,
      timelineVersion: 1,
      bottomClearance: 74,
      topMargin: 18,
      displayScale: 2.0,
      isIOS: false,
      isPhone: false
    )
    #expect(layer.animation(forKey: DanmakuLayerHostController.scrollAnimationKey) == nil)
    #expect(host.containerLayer.speed == 1.0)
    #expect(host.containerLayer.timeOffset == 0)

    // 以 2.0x 倍速恢复播放：应重挂动画且时长缩短为约一半
    host.configure(
      engine: engine,
      isEnabled: true,
      isPlaying: true,
      hasComments: true,
      playbackRate: 2.0,
      opacity: 0.85,
      timelineVersion: 1,
      bottomClearance: 74,
      topMargin: 18,
      displayScale: 2.0,
      isIOS: false,
      isPhone: false
    )
    let resumedAnim = try #require(layer.animation(forKey: DanmakuLayerHostController.scrollAnimationKey) as? CABasicAnimation)
    #expect(resumedAnim.duration < initialDuration * 0.6)

    // 关闭弹幕：清空全部活跃子层
    host.configure(
      engine: engine,
      isEnabled: false,
      isPlaying: false,
      hasComments: true,
      playbackRate: 2.0,
      opacity: 0.85,
      timelineVersion: 2,
      bottomClearance: 74,
      topMargin: 18,
      displayScale: 2.0,
      isIOS: false,
      isPhone: false
    )
    #expect(host.activeLayerCount == 0)
  }

  @Test @MainActor func postSeekWaitsForRealPlaybackProgressWithoutDoubleReset() {
    let engine = DanmakuRenderEngine()
    engine.setEnabled(true)
    engine.setTimeline(
      DanmakuTimeline(comments: [
        DanmakuComment(id: 1, timeSeconds: 100.0, mode: .scroll, text: "旧位置弹幕"),
        DanmakuComment(id: 2, timeSeconds: 599.86, mode: .scroll, text: "新位置首条"),
        DanmakuComment(id: 3, timeSeconds: 600.5, mode: .scroll, text: "新位置第二条"),
        DanmakuComment(id: 4, timeSeconds: 601.2, mode: .scroll, text: "新位置第三条"),
      ])
    )
    let size = CGSize(width: 1280, height: 720)
    engine.syncClock(mediaTime: 100.0, isPlaying: true, rate: 1.0, hostTime: 9.0, force: true)
    let preSeek = engine.step(at: 9.0, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
    #expect(preSeek.spawned.map(\.id) == [1])

    // 10.0s 触发 Seek 到 600.0s：立即清屏并进入待起播闸门
    engine.beginSeek(to: 600.0, hostTime: 10.0)
    #expect(engine.isAwaitingPostSeekPlayback == true)
    #expect(engine.activeOnScreenCount == 0)

    // 10.2s 收到旧位置残留脏回调 100.4s：忽略且保持闸门关闭
    #expect(engine.syncClock(mediaTime: 100.4, isPlaying: true, rate: 1.0, hostTime: 10.2) == false)
    #expect(engine.isAwaitingPostSeekPlayback == true)
    #expect(engine.step(at: 10.2, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100).spawned.isEmpty)

    // 10.6s 仍未出帧：不偷跑
    #expect(engine.step(at: 10.6, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100).spawned.isEmpty)

    // 10.8s 抵达新位置关键帧 599.8s（记录首帧，等待前进一帧）
    #expect(engine.syncClock(mediaTime: 599.8, isPlaying: true, rate: 1.0, hostTime: 10.8) == false)
    #expect(engine.isAwaitingPostSeekPlayback == true)

    // 10.85s 视频真正起播前进到 599.86s：解锁并通知宿主刷新
    #expect(engine.syncClock(mediaTime: 599.86, isPlaying: true, rate: 1.0, hostTime: 10.85) == true)
    #expect(engine.isAwaitingPostSeekPlayback == false)

    let firstAfterUnlock = engine.step(at: 10.85, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
    #expect(firstAfterUnlock.spawned.map(\.id) == [2])

    // 后续正常推进绝不再触发 didReset（无二次清空重来）
    let s1 = engine.step(at: 11.55, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
    #expect(s1.didReset == false)
    #expect(s1.spawned.map(\.id) == [3])

    let s2 = engine.step(at: 12.25, canvasSize: size, displayScale: 2.0, bottomSubtitleClearance: 100)
    #expect(s2.didReset == false)
    #expect(s2.spawned.map(\.id) == [4])

    // 验证超过 2.5s 超时兜底可自动解锁不卡死
    engine.beginSeek(to: 900.0, hostTime: 20.0)
    #expect(engine.isAwaitingPostSeekPlayback == true)
    #expect(engine.syncClock(mediaTime: 100.0, isPlaying: true, rate: 1.0, hostTime: 22.6) == true)
    #expect(engine.isAwaitingPostSeekPlayback == false)
  }
}
