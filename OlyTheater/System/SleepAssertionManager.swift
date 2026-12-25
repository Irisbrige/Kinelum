import Foundation

#if os(macOS)
import IOKit.pwr_mgt
#elseif os(iOS)
import UIKit
#endif

/// 跨平台防休眠管理器（macOS 使用 IOKit 断言，iOS 控制 UIApplication.isIdleTimerDisabled，按播放会话 UUID 引用计数防止泄漏）
@MainActor
final class SleepAssertionManager {
  private var activeSessions: Set<UUID> = []
  private let idleTimerSetter: ((Bool) -> Void)?

  #if os(macOS)
  private var assertionID: IOPMAssertionID = 0
  private var hasAssertion = false
  #endif

  init(idleTimerSetter: ((Bool) -> Void)? = nil) {
    self.idleTimerSetter = idleTimerSetter
  }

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
    let shouldPreventSleep = !activeSessions.isEmpty
    if let idleTimerSetter {
      idleTimerSetter(shouldPreventSleep)
      return
    }
    #if os(macOS)
    if shouldPreventSleep, !hasAssertion {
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
    } else if !shouldPreventSleep, hasAssertion {
      IOPMAssertionRelease(assertionID)
      assertionID = 0
      hasAssertion = false
    }
    #elseif os(iOS)
    UIApplication.shared.isIdleTimerDisabled = shouldPreventSleep
    #endif
  }
}
