import Foundation

#if os(macOS)
import IOKit.pwr_mgt
#endif

/// 跨平台防休眠管理器（macOS 使用 IOKit 断言，按播放会话 UUID 引用计数防止泄漏）
@MainActor
final class SleepAssertionManager {
  private var activeSessions: Set<UUID> = []

  #if os(macOS)
  private var assertionID: IOPMAssertionID = 0
  private var hasAssertion = false
  #endif

  var isAssertionActive: Bool {
    !activeSessions.isEmpty
  }

  func setSession(_ id: UUID, isPlaying: Bool) {
    if isPlaying {
      activeSessions.insert(id)
    } else {
      activeSessions.remove(id)
    }
    syncAssertion()
  }

  func removeSession(_ id: UUID) {
    activeSessions.remove(id)
    syncAssertion()
  }

  private func syncAssertion() {
    #if os(macOS)
    if !activeSessions.isEmpty, !hasAssertion {
      let reason = "OlyTheater video playback" as CFString
      let result = IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        reason,
        &assertionID
      )
      if result == kIOReturnSuccess {
        hasAssertion = true
      }
    } else if activeSessions.isEmpty, hasAssertion {
      IOPMAssertionRelease(assertionID)
      assertionID = 0
      hasAssertion = false
    }
    #endif
  }
}
