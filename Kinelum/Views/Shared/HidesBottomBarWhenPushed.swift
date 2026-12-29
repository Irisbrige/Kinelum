#if os(iOS)
import SwiftUI
import UIKit

extension View {
  /// Hides the enclosing `UITabBarController`'s tab bar via UIKit's native
  /// `setTabBarHidden(_:animated:)` synchronized with push/pop transitions
  /// and interactive swipe-back cancellation.
  func hidesBottomBarWhenPushed(_ hidden: Bool = true) -> some View {
    background {
      NativeTabBarVisibilityAccessor(shouldHide: hidden)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
  }
}

private struct NativeTabBarVisibilityAccessor: UIViewControllerRepresentable {
  let shouldHide: Bool

  func makeUIViewController(context: Context) -> AccessorViewController {
    let controller = AccessorViewController()
    controller.shouldHide = shouldHide
    return controller
  }

  func updateUIViewController(_ uiViewController: AccessorViewController, context: Context) {
    uiViewController.shouldHide = shouldHide
  }

  final class AccessorViewController: UIViewController {
    var shouldHide = true

    override func viewDidLoad() {
      super.viewDidLoad()
      view.isUserInteractionEnabled = false
      view.backgroundColor = .clear
    }

    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      guard shouldHide, let (nav, child, tbc) = resolveNavigationContext() else { return }
      // Never hide the tab bar on a root tab view controller.
      guard nav.viewControllers.first !== child else { return }
      tbc.setTabBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      guard shouldHide, let (nav, _, tbc) = resolveNavigationContext() else { return }
      // Only restore the tab bar when popping all the way back to the tab's root view.
      guard nav.viewControllers.count <= 1 else { return }

      if let coordinator = transitionCoordinator, coordinator.isInteractive {
        tbc.setTabBarHidden(false, animated: true)
        coordinator.notifyWhenInteractionChanges { context in
          if context.isCancelled {
            tbc.setTabBarHidden(true, animated: true)
          }
        }
      } else {
        tbc.setTabBarHidden(false, animated: animated)
      }
    }

    private func resolveNavigationContext() -> (UINavigationController, UIViewController, UITabBarController)? {
      var current: UIViewController? = self
      while let candidate = current {
        if let nav = candidate.parent as? UINavigationController,
           let tbc = nav.tabBarController
        {
          return (nav, candidate, tbc)
        }
        current = candidate.parent
      }
      return nil
    }
  }
}
#endif
