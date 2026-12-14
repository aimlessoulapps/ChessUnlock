import Foundation
import ManagedSettings
import UserNotifications

// Fix 12: Apple gives a shield no way to open its app, so the button posts a
// local notification; tapping it opens ChessUnlock on the puzzle screen.
private let appGroupIdentifier = "group.com.aimlessoul.chessunlock"
private let openPuzzleRequestedAtStoreKey = "ios.shield.openPuzzleRequestedAtMs.v1"

final class ChessUnlockShieldAction: ShieldActionDelegate {
  override func handle(
    action: ShieldAction,
    for application: ApplicationToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    respond(to: action, completionHandler: completionHandler)
  }

  override func handle(
    action: ShieldAction,
    for webDomain: WebDomainToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    respond(to: action, completionHandler: completionHandler)
  }

  override func handle(
    action: ShieldAction,
    for category: ActivityCategoryToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    respond(to: action, completionHandler: completionHandler)
  }

  private func respond(
    to action: ShieldAction,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    guard action == .primaryButtonPressed else {
      completionHandler(.close)
      return
    }
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      let allowed: Bool
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral:
        allowed = true
      default:
        allowed = false
      }
      // Without permission the button reads "Close" (see the configuration
      // extension), so closing is what the user asked for.
      guard allowed else {
        completionHandler(.close)
        return
      }
      UserDefaults(suiteName: appGroupIdentifier)?.set(
        Date().timeIntervalSince1970 * 1000,
        forKey: openPuzzleRequestedAtStoreKey
      )
      let content = UNMutableNotificationContent()
      content.title = "Solve a puzzle to unlock"
      content.body = "Tap to open ChessUnlock."
      content.sound = .default
      let request = UNNotificationRequest(
        identifier: "chessunlock.shield.openApp",
        content: content,
        trigger: nil
      )
      center.add(request) { _ in
        completionHandler(.close)
      }
    }
  }
}
