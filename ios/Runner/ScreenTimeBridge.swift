import FamilyControls
import Flutter
import DeviceActivity
import ManagedSettings
import SwiftUI
import UIKit
import UserNotifications

private let familyActivitySelectionStoreKey = "ios.familyActivitySelection.v1"
private let screenTimeAppGroupIdentifier = "group.com.aimlessoul.chessunlock"
private let screenTimeLockEnabledStoreKey = "ios.screenTime.lockEnabled.v1"
private let screenTimeIndefiniteUnlockStoreKey = "ios.screenTime.indefiniteUnlock.v1"
private let screenTimeUnlockUntilStoreKey = "ios.screenTime.unlockUntilMs.v1"
private let screenTimeSelectionAppCountStoreKey = "ios.screenTime.selectionApplicationCount.v1"
private let screenTimeSelectionCategoryCountStoreKey = "ios.screenTime.selectionCategoryCount.v1"
private let screenTimeSelectionWebDomainCountStoreKey = "ios.screenTime.selectionWebDomainCount.v1"
private let minimumNativeRelockIntervalMs: Int64 = 15 * 60 * 1000
// Fix 12: shared with ShieldConfigurationExtension / ShieldActionExtension.
private let shieldNotificationsAllowedStoreKey = "ios.shield.notificationsAllowed.v1"
private let shieldOpenPuzzleRequestedAtStoreKey = "ios.shield.openPuzzleRequestedAtMs.v1"
private let shieldOpenPuzzleRequestMaxAgeMs: Double = 10 * 60 * 1000

private struct RelockMonitoringResult {
  let scheduled: Bool
  let requestedUnlockUntilMs: Int64
  let monitorUntilMs: Int64
  let usedMinimumFallback: Bool
  let eventScheduled: Bool
  let eventThresholdMs: Int64
  let eventApplicationCount: Int
  let eventCategoryCount: Int
  let eventWebDomainCount: Int
  let errorMessage: String?
}

@available(iOS 15.2, *)
private extension DeviceActivityName {
  static let chessUnlockRelock = Self("ChessUnlockRelock")
}

@available(iOS 15.2, *)
private extension DeviceActivityEvent.Name {
  static let chessUnlockRelockThreshold = Self("ChessUnlockRelockThreshold")
}

final class ScreenTimeBridge: NSObject {
  private static let channelName = "chesslock/screen_time"
  private static let selectionPreviewViewType =
    "chesslock/screen_time_selection_preview"
  private static var sharedBridge: ScreenTimeBridge?

  private let channel: FlutterMethodChannel
  private let store = ManagedSettingsStore()
  private var pendingPickerResult: FlutterResult?
  private var pendingPreviewResult: FlutterResult?

  static func register(with registrar: FlutterApplicationRegistrar) {
    sharedBridge = ScreenTimeBridge(binaryMessenger: registrar.messenger())
    registrar.register(
      ScreenTimeSelectionPreviewViewFactory(),
      withId: selectionPreviewViewType
    )
    if #available(iOS 15.2, *) {
      Task { @MainActor in
        sharedBridge?.reconcileTimedUnlockIfNeeded(action: "register")
      }
    }
  }

  static func reconcileOnAppActivation() {
    sharedBridge?.refreshShieldNotificationFlag()
    guard #available(iOS 15.2, *) else {
      return
    }
    Task { @MainActor in
      sharedBridge?.reconcileTimedUnlockIfNeeded(action: "activation")
    }
  }

  private init(binaryMessenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: binaryMessenger
    )
    super.init()
    channel.setMethodCallHandler(handle)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isAvailable":
      result([
        "available": isScreenTimeApiAvailable,
        "minimumIosVersion": "15.2",
      ])
    case "authorizationStatus":
      authorizationStatus(result)
    case "requestAuthorization":
      requestAuthorization(result)
    case "presentFamilyActivityPicker":
      presentFamilyActivityPicker(result)
    case "selectionMetadata":
      selectionMetadata(result)
    case "presentSelectionPreview":
      presentSelectionPreview(result)
    case "syncLockState":
      syncLockState(call.arguments, result)
    case "applyShields":
      applyShields(result)
    case "clearShields":
      clearShields(result)
    case "startEnforcement":
      startEnforcement(result)
    case "stopEnforcement":
      stopEnforcement(result)
    case "unlockFor":
      unlockFor(call.arguments, result)
    case "relockNow":
      relockNow(result)
    case "requestNotificationPermission":
      requestNotificationPermission(result)
    case "consumeOpenPuzzleRequest":
      result(consumeShieldOpenPuzzleRequest())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // The shield can only point people to ChessUnlock with a notification, so
  // keep the extensions told whether notifications are allowed.
  func refreshShieldNotificationFlag() {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      self?.sharedDefaults.set(
        Self.notificationsAllowed(settings.authorizationStatus),
        forKey: shieldNotificationsAllowedStoreKey
      )
    }
  }

  private static func notificationsAllowed(_ status: UNAuthorizationStatus) -> Bool {
    switch status {
    case .authorized, .provisional, .ephemeral:
      return true
    default:
      return false
    }
  }

  private func requestNotificationPermission(_ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { [weak self] settings in
      guard settings.authorizationStatus == .notDetermined else {
        self?.refreshShieldNotificationFlag()
        DispatchQueue.main.async { result(nil) }
        return
      }
      center.requestAuthorization(options: [.alert, .sound]) { _, _ in
        self?.refreshShieldNotificationFlag()
        DispatchQueue.main.async { result(nil) }
      }
    }
  }

  // iOS can't pin a notification, so while the user has turned blocking off
  // from Settings (1 day, 3 days or until they turn it back on) remind them
  // every few hours until blocking is back on.
  private static let blockingOffReminderPrefix = "chessunlock.blockingOff."
  private static let blockingOffReminderInterval: TimeInterval = 4 * 60 * 60
  private static let blockingOffReminderMax = 18

  private func scheduleBlockingOffReminders(turnedOff: Bool, indefinite: Bool, untilMs: Int64) {
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { requests in
      let old = requests.map(\.identifier)
        .filter { $0.hasPrefix(Self.blockingOffReminderPrefix) }
      center.removePendingNotificationRequests(withIdentifiers: old)
      center.removeDeliveredNotifications(withIdentifiers: old)

      guard turnedOff else { return }
      let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
      if !indefinite && untilMs <= nowMs { return }

      let content = UNMutableNotificationContent()
      content.title = "App blocking is off"
      content.sound = .default

      if indefinite {
        content.body = "Your apps aren't blocked. Open ChessUnlock to turn Lock back on."
        let trigger = UNTimeIntervalNotificationTrigger(
          timeInterval: Self.blockingOffReminderInterval, repeats: true)
        center.add(UNNotificationRequest(
          identifier: Self.blockingOffReminderPrefix + "repeat",
          content: content, trigger: trigger))
        return
      }

      content.body = "Blocking comes back on by itself. Open ChessUnlock to turn it on now."
      let remaining = TimeInterval(untilMs - nowMs) / 1000
      var index = 1
      while index <= Self.blockingOffReminderMax {
        let offset = Self.blockingOffReminderInterval * TimeInterval(index)
        if offset >= remaining { break }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: offset, repeats: false)
        center.add(UNNotificationRequest(
          identifier: Self.blockingOffReminderPrefix + String(index),
          content: content, trigger: trigger))
        index += 1
      }
    }
  }

  private func consumeShieldOpenPuzzleRequest() -> Bool {
    let requestedAt = sharedDefaults.double(forKey: shieldOpenPuzzleRequestedAtStoreKey)
    guard requestedAt > 0 else { return false }
    sharedDefaults.removeObject(forKey: shieldOpenPuzzleRequestedAtStoreKey)
    let nowMs = Date().timeIntervalSince1970 * 1000
    return nowMs - requestedAt <= shieldOpenPuzzleRequestMaxAgeMs
  }

  private var isScreenTimeApiAvailable: Bool {
    if #available(iOS 15.2, *) {
      return true
    }
    return false
  }

  private func authorizationStatus(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(statusPayload(status: "unavailable"))
      return
    }

    Task { @MainActor in
      let status = familyAuthorizationStatusName()
      debugLog("authorization status=\(status)")
      result(statusPayload(status: status))
    }
  }

  private func requestAuthorization(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(statusPayload(status: "unavailable"))
      return
    }

    Task { @MainActor in
      do {
        if #available(iOS 16.0, *) {
          try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        } else {
          try await requestChildAuthorization()
        }
        let status = familyAuthorizationStatusName()
        debugLog("authorization request completed; status=\(status)")
        result(statusPayload(status: status))
      } catch {
        debugLog("authorization request failed; error=\(error.localizedDescription)")
        result(
          FlutterError(
            code: "authorizationFailed",
            message: "Family Controls authorization failed: \(error.localizedDescription). Check the Family Controls entitlement and provisioning profile.",
            details: nil
          )
        )
      }
    }
  }

  private func presentFamilyActivityPicker(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(selectionPayload(completed: false, errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      guard familyAuthorizationStatusName() == "approved" else {
        result(selectionPayload(completed: false, errorMessage: "Screen Time permission is required."))
        return
      }

      guard pendingPickerResult == nil else {
        result(
          FlutterError(
            code: "pickerAlreadyPresented",
            message: "The Screen Time app picker is already open.",
            details: nil
          )
        )
        return
      }

      guard let presenter = activeViewController() else {
        result(
          FlutterError(
            code: "missingPresenter",
            message: "Unable to present the Screen Time app picker.",
            details: nil
          )
        )
        return
      }

      pendingPickerResult = result
      let initialSelection = loadSelection()
      debugLog(
        "presenting activity picker; apps=\(initialSelection.applicationTokens.count) categories=\(initialSelection.categoryTokens.count) webDomains=\(initialSelection.webDomainTokens.count)"
      )
      let view = FamilyActivityPickerSheet(
        initialSelection: initialSelection,
        onCancel: { [weak self] in
          self?.finishPicker(completed: false, selection: nil, errorMessage: nil)
        },
        onDone: { [weak self] selection in
          self?.saveSelection(selection)
          self?.finishPicker(completed: true, selection: selection, errorMessage: nil)
        }
      )
      let hostingController = UIHostingController(rootView: view)
      hostingController.isModalInPresentation = true
      presenter.present(hostingController, animated: true)
    }
  }

  private func selectionMetadata(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(selectionPayload(completed: false, errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      let selection = loadSelection()
      debugLog(
        "selection metadata; apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
      )
      result(selectionPayload(completed: true, selection: selection, errorMessage: nil))
    }
  }

  private func presentSelectionPreview(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(selectionPayload(completed: false, errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      guard familyAuthorizationStatusName() == "approved" else {
        result(selectionPayload(completed: false, errorMessage: "Screen Time permission is required."))
        return
      }

      guard pendingPreviewResult == nil else {
        result(
          FlutterError(
            code: "previewAlreadyPresented",
            message: "The selected Screen Time apps preview is already open.",
            details: nil
          )
        )
        return
      }

      let selection = loadSelection()
      guard selectionTotalCount(selection) > 0 else {
        result(selectionPayload(completed: false, selection: selection, errorMessage: "No Screen Time apps selected."))
        return
      }

      guard let presenter = activeViewController() else {
        result(
          FlutterError(
            code: "missingPresenter",
            message: "Unable to show selected Screen Time apps.",
            details: nil
          )
        )
        return
      }

      pendingPreviewResult = result
      debugLog(
        "presenting selection preview; apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
      )
      let view = FamilyActivitySelectionPreviewSheet(
        selection: selection,
        onDone: { [weak self] in
          self?.finishPreview(selection: selection)
        }
      )
      presenter.present(UIHostingController(rootView: view), animated: true)
    }
  }

  private func syncLockState(_ arguments: Any?, _ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(operationPayload(success: false, action: "syncLockState", code: "unavailable", errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      let payload = arguments as? [String: Any] ?? [:]
      let lockEnabled = payload["lockEnabled"] as? Bool ?? false
      let indefiniteUnlock = payload["indefiniteUnlock"] as? Bool ?? false
      let unlockUntilMs = int64Value(from: payload["unlockUntilMs"]) ?? 0

      let premiumActive = payload["premiumActive"] as? Bool ?? false
      let premiumUntil = int64Value(from: payload["premiumValidUntilMs"]) ?? 0
      let premiumValid = premiumActive && premiumUntil > currentTimeMs()
      let manualLockPause = payload["manualLockPause"] as? Bool ?? false
      guard lockEnabled || manualLockPause || permitsUnlock(indefinite: indefiniteUnlock, untilMs: unlockUntilMs,
                                          premiumValid: premiumValid) else {
        result(operationPayload(success: false, action: "syncLockState",
                                code: "unlockDurationNotAllowed",
                                errorMessage: "Free unlocks cannot exceed 30 minutes."))
        return
      }
      sharedDefaults.set(manualLockPause, forKey: "ios.screenTime.manualLockPause.v1")
      scheduleBlockingOffReminders(
        turnedOff: manualLockPause && !lockEnabled,
        indefinite: indefiniteUnlock,
        untilMs: unlockUntilMs
      )
      sharedDefaults.set(premiumActive, forKey: "ios.screenTime.premiumActive.v1")
      sharedDefaults.set(premiumUntil, forKey: "ios.screenTime.premiumUntilMs.v1")

      saveRuntimeState(
        lockEnabled: lockEnabled,
        indefiniteUnlock: indefiniteUnlock,
        unlockUntilMs: unlockUntilMs
      )
      debugLog(
        "sync lock state; lockEnabled=\(lockEnabled) indefiniteUnlock=\(indefiniteUnlock) unlockUntilMs=\(unlockUntilMs)"
      )

      if lockEnabled {
        stopRelockMonitoring()
        result(applySelectionShields(action: "syncLockState"))
      } else if indefiniteUnlock {
        stopRelockMonitoring()
        clearShieldSettings()
        result(operationPayload(success: true, action: "syncLockState", shielded: false))
      } else if unlockUntilMs > currentTimeMs() {
        let scheduleResult = scheduleRelockMonitoring(unlockUntilMs: unlockUntilMs)
        guard scheduleResult.scheduled else {
          result(relockAfterSchedulingFailure(scheduleResult, action: "syncLockState"))
          return
        }
        clearShieldSettings()
        result(
          operationPayload(
            success: true,
            action: "syncLockState",
            shielded: false,
            relockMonitoringResult: scheduleResult
          )
        )
      } else if unlockUntilMs > 0 {
        saveRuntimeState(lockEnabled: true, indefiniteUnlock: false, unlockUntilMs: 0)
        stopRelockMonitoring()
        result(applySelectionShields(action: "syncLockStateExpired"))
      } else {
        stopRelockMonitoring()
        clearShieldSettings()
        result(operationPayload(success: true, action: "syncLockState", shielded: false))
      }
    }
  }

  private func applyShields(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(operationPayload(success: false, action: "applyShields", code: "unavailable", errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      result(applySelectionShields(action: "applyShields"))
    }
  }

  private func clearShields(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(operationPayload(success: false, action: "clearShields", code: "unavailable", errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      clearShieldSettings()
      result(operationPayload(success: true, action: "clearShields", shielded: false))
    }
  }

  private func startEnforcement(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(operationPayload(success: false, action: "startEnforcement", code: "unavailable", errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      debugLog("start enforcement requested")
      saveRuntimeState(lockEnabled: true, indefiniteUnlock: false, unlockUntilMs: 0)
      stopRelockMonitoring()
      result(applySelectionShields(action: "startEnforcement"))
    }
  }

  private func stopEnforcement(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(operationPayload(success: false, action: "stopEnforcement", code: "unavailable", errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      debugLog("stop enforcement requested")
      saveRuntimeState(lockEnabled: false, indefiniteUnlock: false, unlockUntilMs: 0)
      stopRelockMonitoring()
      clearShieldSettings()
      result(operationPayload(success: true, action: "stopEnforcement", shielded: false))
    }
  }

  private func unlockFor(_ arguments: Any?, _ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(operationPayload(success: false, action: "unlockFor", code: "unavailable", errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      let payload = arguments as? [String: Any] ?? [:]
      let indefiniteUnlock = payload["indefinite"] as? Bool ?? false
      let requestedDurationMs = int64Value(from: payload["durationMs"]) ?? 0
      let unlockUntilMs = int64Value(from: payload["unlockUntilMs"]) ?? 0
      let premiumValid = sharedDefaults.bool(forKey: "ios.screenTime.premiumActive.v1") &&
        Int64(sharedDefaults.integer(forKey: "ios.screenTime.premiumUntilMs.v1")) > currentTimeMs()
      guard sharedDefaults.bool(forKey: "ios.screenTime.manualLockPause.v1") ||
            permitsUnlock(indefinite: indefiniteUnlock, untilMs: unlockUntilMs,
                          premiumValid: premiumValid) else {
        result(operationPayload(success: false, action: "unlockFor",
                                code: "unlockDurationNotAllowed",
                                errorMessage: "Free unlocks cannot exceed 30 minutes."))
        return
      }
      guard indefiniteUnlock || unlockUntilMs > currentTimeMs() else {
        saveRuntimeState(lockEnabled: true, indefiniteUnlock: false, unlockUntilMs: 0)
        stopRelockMonitoring()
        result(applySelectionShields(action: "unlockForExpired"))
        return
      }
      saveRuntimeState(
        lockEnabled: false,
        indefiniteUnlock: indefiniteUnlock,
        unlockUntilMs: unlockUntilMs
      )
      debugLog(
        "unlockFor requested; indefinite=\(indefiniteUnlock) durationMs=\(requestedDurationMs) unlockUntilMs=\(unlockUntilMs)"
      )
      var scheduleResult: RelockMonitoringResult?
      if indefiniteUnlock {
        stopRelockMonitoring()
      } else if unlockUntilMs > currentTimeMs() {
        scheduleResult = scheduleRelockMonitoring(
          unlockUntilMs: unlockUntilMs,
          requestedDurationMs: requestedDurationMs
        )
        if let scheduleResult, !scheduleResult.scheduled {
          result(relockAfterSchedulingFailure(scheduleResult, action: "unlockFor"))
          return
        }
      } else {
        stopRelockMonitoring()
      }
      clearShieldSettings()
      result(
        operationPayload(
          success: true,
          action: "unlockFor",
          shielded: false,
          relockMonitoringResult: scheduleResult
        )
      )
    }
  }

  private func relockNow(_ result: @escaping FlutterResult) {
    guard #available(iOS 15.2, *) else {
      result(operationPayload(success: false, action: "relockNow", code: "unavailable", errorMessage: "Screen Time setup isn't available."))
      return
    }

    Task { @MainActor in
      debugLog("relockNow requested")
      saveRuntimeState(lockEnabled: true, indefiniteUnlock: false, unlockUntilMs: 0)
      stopRelockMonitoring()
      result(applySelectionShields(action: "relockNow"))
    }
  }

  private func statusPayload(status: String) -> [String: Any] {
    [
      "available": isScreenTimeApiAvailable,
      "status": status,
    ]
  }

  private func activeViewController() -> UIViewController? {
    let activeScene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    let window = activeScene?.windows.first { $0.isKeyWindow }
      ?? UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
        .first { $0.isKeyWindow }
    return topViewController(from: window?.rootViewController)
  }

  private func topViewController(from root: UIViewController?) -> UIViewController? {
    if let nav = root as? UINavigationController {
      return topViewController(from: nav.visibleViewController)
    }
    if let tab = root as? UITabBarController {
      return topViewController(from: tab.selectedViewController)
    }
    if let presented = root?.presentedViewController {
      return topViewController(from: presented)
    }
    return root
  }

  private func debugLog(_ message: String) {
    #if DEBUG
    print("[screen-time][ios] \(message)")
    #endif
  }
}

@available(iOS 15.2, *)
private extension ScreenTimeBridge {
  private var selectionStoreKey: String {
    familyActivitySelectionStoreKey
  }

  private var lockEnabledStoreKey: String {
    screenTimeLockEnabledStoreKey
  }

  private var indefiniteUnlockStoreKey: String {
    screenTimeIndefiniteUnlockStoreKey
  }

  private var unlockUntilStoreKey: String {
    screenTimeUnlockUntilStoreKey
  }

  private var sharedDefaults: UserDefaults {
    UserDefaults(suiteName: screenTimeAppGroupIdentifier) ?? .standard
  }

  @MainActor
  func familyAuthorizationStatusName() -> String {
    switch AuthorizationCenter.shared.authorizationStatus {
    case .notDetermined:
      return "notDetermined"
    case .denied:
      return "denied"
    case .approved:
      return "approved"
    @unknown default:
      return "unknown"
    }
  }

  func requestChildAuthorization() async throws {
    try await withCheckedThrowingContinuation { continuation in
      AuthorizationCenter.shared.requestAuthorization { result in
        switch result {
        case .success:
          continuation.resume()
        case .failure(let error):
          continuation.resume(throwing: error)
        }
      }
    }
  }

  func loadSelection() -> FamilyActivitySelection {
    if let data = sharedDefaults.data(forKey: selectionStoreKey),
       let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) {
      debugLog(
        "loaded selection from App Group; bytes=\(data.count) apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
      )
      return selection
    }

    guard let data = UserDefaults.standard.data(forKey: selectionStoreKey),
          let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
      debugLog("selection load missed App Group and standard defaults")
      return FamilyActivitySelection()
    }
    debugLog(
      "loaded selection from standard defaults fallback; bytes=\(data.count) apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
    )
    saveSelection(selection)
    return selection
  }

  func saveSelection(_ selection: FamilyActivitySelection) {
    guard let data = try? JSONEncoder().encode(selection) else {
      return
    }
    sharedDefaults.set(data, forKey: selectionStoreKey)
    sharedDefaults.set(selection.applicationTokens.count, forKey: screenTimeSelectionAppCountStoreKey)
    sharedDefaults.set(selection.categoryTokens.count, forKey: screenTimeSelectionCategoryCountStoreKey)
    sharedDefaults.set(selection.webDomainTokens.count, forKey: screenTimeSelectionWebDomainCountStoreKey)
    UserDefaults.standard.set(data, forKey: selectionStoreKey)
    debugLog(
      "saved selection to App Group; bytes=\(data.count) apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
    )
  }

  func saveRuntimeState(
    lockEnabled: Bool,
    indefiniteUnlock: Bool,
    unlockUntilMs: Int64
  ) {
    sharedDefaults.set(lockEnabled, forKey: lockEnabledStoreKey)
    sharedDefaults.set(indefiniteUnlock, forKey: indefiniteUnlockStoreKey)
    sharedDefaults.set(unlockUntilMs, forKey: unlockUntilStoreKey)
    UserDefaults.standard.set(lockEnabled, forKey: lockEnabledStoreKey)
    UserDefaults.standard.set(indefiniteUnlock, forKey: indefiniteUnlockStoreKey)
    UserDefaults.standard.set(unlockUntilMs, forKey: unlockUntilStoreKey)
  }

  // Preserve absolute deadlines on sync/resume, including legacy and paid
  // unlocks. Only a new grant is subject to the current entitlement.
  func permitsUnlock(indefinite: Bool, untilMs: Int64, premiumValid: Bool) -> Bool {
    if premiumValid { return true }
    let wasIndefinite = sharedDefaults.bool(forKey: indefiniteUnlockStoreKey)
    if indefinite { return wasIndefinite }
    let now = currentTimeMs()
    let existing = Int64(sharedDefaults.integer(forKey: unlockUntilStoreKey))
    if !wasIndefinite && existing > now && untilMs == existing { return true }
    return untilMs <= now + 30 * 60_000
  }

  func currentTimeMs() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
  }

  func thresholdComponents(durationMs: Int64) -> DateComponents {
    let totalSeconds = max(1, Int((durationMs + 999) / 1000))
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let seconds = totalSeconds % 60
    return DateComponents(hour: hours, minute: minutes, second: seconds)
  }

  func relockThresholdEvent(
    selection: FamilyActivitySelection,
    thresholdMs: Int64
  ) -> DeviceActivityEvent? {
    guard selectionTotalCount(selection) > 0, thresholdMs > 0 else {
      return nil
    }

    let threshold = thresholdComponents(durationMs: thresholdMs)
    if #available(iOS 17.4, *) {
      return DeviceActivityEvent(
        applications: selection.applicationTokens,
        categories: selection.categoryTokens,
        webDomains: selection.webDomainTokens,
        threshold: threshold,
        includesPastActivity: false
      )
    }

    return DeviceActivityEvent(
      applications: selection.applicationTokens,
      categories: selection.categoryTokens,
      webDomains: selection.webDomainTokens,
      threshold: threshold
    )
  }

  func scheduleRelockMonitoring(
    unlockUntilMs: Int64,
    requestedDurationMs: Int64? = nil
  ) -> RelockMonitoringResult {
    let nowMs = currentTimeMs()
    guard unlockUntilMs > nowMs else {
      return RelockMonitoringResult(
        scheduled: false,
        requestedUnlockUntilMs: unlockUntilMs,
        monitorUntilMs: 0,
        usedMinimumFallback: false,
        eventScheduled: false,
        eventThresholdMs: 0,
        eventApplicationCount: 0,
        eventCategoryCount: 0,
        eventWebDomainCount: 0,
        errorMessage: "unlock expiry is not in the future"
      )
    }

    let calendar = Calendar.current
    let durationMs = requestedDurationMs ?? (unlockUntilMs - nowMs)
    // Round up to whole seconds so intervalDidEnd cannot precede the saved expiry.
    let monitorUntilMs = ((unlockUntilMs + 999) / 1000) * 1000
    // Extend the start into the past when resuming near expiry, never the expiry.
    let monitorStartMs = min(nowMs, monitorUntilMs - minimumNativeRelockIntervalMs - 1000)
    let useMinimumFallback = monitorStartMs < nowMs
    let startDate = Date(timeIntervalSince1970: TimeInterval(monitorStartMs) / 1000)
    let endDate = Date(timeIntervalSince1970: TimeInterval(monitorUntilMs) / 1000)
    let startComponents = calendar.dateComponents(
      [.era, .year, .month, .day, .hour, .minute, .second],
      from: startDate
    )
    let endComponents = calendar.dateComponents(
      [.era, .year, .month, .day, .hour, .minute, .second],
      from: endDate
    )
    let schedule = DeviceActivitySchedule(
      intervalStart: startComponents,
      intervalEnd: endComponents,
      repeats: false
    )
    let selection = loadSelection()
    let eventThresholdMs = max(1, durationMs)
    let event = relockThresholdEvent(
      selection: selection,
      thresholdMs: eventThresholdMs
    )
    let events: [DeviceActivityEvent.Name: DeviceActivityEvent]
    if let event {
      events = [.chessUnlockRelockThreshold: event]
    } else {
      events = [:]
    }
    let eventScheduled = event != nil
    let includesPastActivityReset: Bool
    if #available(iOS 17.4, *) {
      includesPastActivityReset = eventScheduled
    } else {
      includesPastActivityReset = false
    }
    debugLog(
      "native relock monitor prepared; windowStartMs=\(nowMs) windowEndMs=\(monitorUntilMs) selectedDurationMs=\(durationMs) eventThresholdMs=\(eventThresholdMs) eventScheduled=\(eventScheduled) includesPastActivityReset=\(includesPastActivityReset) apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
    )

    do {
      try DeviceActivityCenter().startMonitoring(
        .chessUnlockRelock,
        during: schedule,
        events: events
      )
      debugLog(
        "scheduled native relock monitor; requestedUnlockUntilMs=\(unlockUntilMs) monitorUntilMs=\(monitorUntilMs) usedMinimumFallback=\(useMinimumFallback) eventScheduled=\(eventScheduled) eventThresholdMs=\(eventThresholdMs)"
      )
      return RelockMonitoringResult(
        scheduled: true,
        requestedUnlockUntilMs: unlockUntilMs,
        monitorUntilMs: monitorUntilMs,
        usedMinimumFallback: useMinimumFallback,
        eventScheduled: eventScheduled,
        eventThresholdMs: eventThresholdMs,
        eventApplicationCount: selection.applicationTokens.count,
        eventCategoryCount: selection.categoryTokens.count,
        eventWebDomainCount: selection.webDomainTokens.count,
        errorMessage: nil
      )
    } catch {
      let message = error.localizedDescription
      debugLog(
        "failed to schedule native relock monitor; requestedUnlockUntilMs=\(unlockUntilMs) monitorUntilMs=\(monitorUntilMs) usedMinimumFallback=\(useMinimumFallback) eventScheduled=\(eventScheduled) eventThresholdMs=\(eventThresholdMs) error=\(message)"
      )
      return RelockMonitoringResult(
        scheduled: false,
        requestedUnlockUntilMs: unlockUntilMs,
        monitorUntilMs: monitorUntilMs,
        usedMinimumFallback: useMinimumFallback,
        eventScheduled: eventScheduled,
        eventThresholdMs: eventThresholdMs,
        eventApplicationCount: selection.applicationTokens.count,
        eventCategoryCount: selection.categoryTokens.count,
        eventWebDomainCount: selection.webDomainTokens.count,
        errorMessage: message
      )
    }
  }

  func stopRelockMonitoring() {
    DeviceActivityCenter().stopMonitoring([.chessUnlockRelock])
    debugLog("native relock monitor stopped")
  }

  @MainActor
  private func relockAfterSchedulingFailure(
    _ scheduleResult: RelockMonitoringResult,
    action: String
  ) -> [String: Any] {
    saveRuntimeState(lockEnabled: true, indefiniteUnlock: false, unlockUntilMs: 0)
    stopRelockMonitoring()
    _ = applySelectionShields(action: "\(action)SchedulingFailed")
    return operationPayload(
      success: false,
      action: action,
      shielded: true,
      code: "relockSchedulingFailed",
      errorMessage: scheduleResult.errorMessage ?? "Unable to schedule automatic relocking."
    )
  }

  @MainActor
  func reconcileTimedUnlockIfNeeded(action: String) {
    let indefiniteUnlock = sharedDefaults.bool(forKey: indefiniteUnlockStoreKey)
    let unlockUntilMs = Int64(sharedDefaults.integer(forKey: unlockUntilStoreKey))
    guard !indefiniteUnlock, unlockUntilMs > 0 else {
      return
    }

    if unlockUntilMs <= currentTimeMs() {
      debugLog("timed unlock expired during \(action); reapplying shields")
      saveRuntimeState(lockEnabled: true, indefiniteUnlock: false, unlockUntilMs: 0)
      stopRelockMonitoring()
      _ = applySelectionShields(action: "\(action)Expired")
    } else {
      let scheduleResult = scheduleRelockMonitoring(unlockUntilMs: unlockUntilMs)
      if !scheduleResult.scheduled {
        _ = relockAfterSchedulingFailure(scheduleResult, action: action)
      }
    }
  }

  func int64Value(from value: Any?) -> Int64? {
    if let number = value as? NSNumber {
      return number.int64Value
    }
    if let intValue = value as? Int {
      return Int64(intValue)
    }
    if let int64Value = value as? Int64 {
      return int64Value
    }
    if let doubleValue = value as? Double {
      return Int64(doubleValue)
    }
    if let stringValue = value as? String {
      return Int64(stringValue)
    }
    return nil
  }

  @MainActor
  func applySelectionShields(action: String) -> [String: Any] {
    guard familyAuthorizationStatusName() == "approved" else {
      clearShieldSettings()
      debugLog("shield \(action) failed; authorization required")
      return operationPayload(
        success: false,
        action: action,
        code: "authorizationRequired",
        errorMessage: "Screen Time permission is required."
      )
    }

    let selection = loadSelection()
    guard selectionTotalCount(selection) > 0 else {
      clearShieldSettings()
      debugLog("shield \(action) no-op; empty selection")
      return operationPayload(
        success: true,
        action: action,
        selection: selection,
        shielded: false,
        message: "No Screen Time apps selected."
      )
    }

    store.shield.applications = selection.applicationTokens.isEmpty
      ? nil
      : selection.applicationTokens
    store.shield.webDomains = selection.webDomainTokens.isEmpty
      ? nil
      : selection.webDomainTokens

    if selection.categoryTokens.isEmpty {
      store.shield.applicationCategories = nil
      store.shield.webDomainCategories = nil
    } else {
      store.shield.applicationCategories =
        ManagedSettings.ShieldSettings.ActivityCategoryPolicy<ManagedSettings.Application>
          .specific(selection.categoryTokens)
      store.shield.webDomainCategories =
        ManagedSettings.ShieldSettings.ActivityCategoryPolicy<ManagedSettings.WebDomain>
        .specific(selection.categoryTokens)
    }

    debugLog(
      "shield \(action) applied; apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
    )
    return operationPayload(
      success: true,
      action: action,
      selection: selection,
      shielded: true
    )
  }

  @MainActor
  func clearShieldSettings() {
    store.shield.applications = nil
    store.shield.applicationCategories = nil
    store.shield.webDomains = nil
    store.shield.webDomainCategories = nil
    debugLog("shield settings cleared")
  }

  @MainActor
  func finishPicker(
    completed: Bool,
    selection: FamilyActivitySelection?,
    errorMessage: String?
  ) {
    let payload = selectionPayload(
      completed: completed,
      selection: selection,
      errorMessage: errorMessage
    )
    if let selection {
      debugLog(
        "picker finished; completed=\(completed) apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
      )
    } else {
      debugLog("picker finished; completed=\(completed)")
    }
    let result = pendingPickerResult
    pendingPickerResult = nil

    activeViewController()?.dismiss(animated: true) {
      result?(payload)
    }
  }

  @MainActor
  func finishPreview(selection: FamilyActivitySelection) {
    let payload = selectionPayload(
      completed: true,
      selection: selection,
      errorMessage: nil
    )
    debugLog(
      "selection preview dismissed; apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
    )
    let result = pendingPreviewResult
    pendingPreviewResult = nil

    activeViewController()?.dismiss(animated: true) {
      result?(payload)
    }
  }

  func selectionPayload(
    completed: Bool,
    selection: FamilyActivitySelection? = nil,
    errorMessage: String? = nil
  ) -> [String: Any] {
    let currentSelection = selection ?? FamilyActivitySelection()
    var payload: [String: Any] = [
      "completed": completed,
      "applicationCount": currentSelection.applicationTokens.count,
      "categoryCount": currentSelection.categoryTokens.count,
      "webDomainCount": currentSelection.webDomainTokens.count,
      "includeEntireCategory": currentSelection.includeEntireCategory,
    ]
    if let errorMessage {
      payload["errorMessage"] = errorMessage
    }
    return payload
  }

  func operationPayload(
    success: Bool,
    action: String,
    selection: FamilyActivitySelection? = nil,
    shielded: Bool = false,
    message: String? = nil,
    code: String? = nil,
    errorMessage: String? = nil,
    relockMonitoringResult: RelockMonitoringResult? = nil
  ) -> [String: Any] {
    let currentSelection = selection ?? loadSelection()
    var payload = selectionPayload(completed: true, selection: currentSelection)
    payload["success"] = success
    payload["action"] = action
    payload["shielded"] = shielded
    if let message {
      payload["message"] = message
    }
    if let code {
      payload["code"] = code
    }
    if let errorMessage {
      payload["errorMessage"] = errorMessage
    }
    if let relockMonitoringResult {
      payload["nativeRelockScheduled"] = relockMonitoringResult.scheduled
      payload["nativeRelockRequestedUnlockUntilMs"] =
        relockMonitoringResult.requestedUnlockUntilMs
      payload["nativeRelockMonitorUntilMs"] = relockMonitoringResult.monitorUntilMs
      payload["nativeRelockUsedMinimumFallback"] =
        relockMonitoringResult.usedMinimumFallback
      payload["nativeRelockEventScheduled"] = relockMonitoringResult.eventScheduled
      payload["nativeRelockEventThresholdMs"] =
        relockMonitoringResult.eventThresholdMs
      payload["nativeRelockEventApplicationCount"] =
        relockMonitoringResult.eventApplicationCount
      payload["nativeRelockEventCategoryCount"] =
        relockMonitoringResult.eventCategoryCount
      payload["nativeRelockEventWebDomainCount"] =
        relockMonitoringResult.eventWebDomainCount
      if let monitorErrorMessage = relockMonitoringResult.errorMessage {
        payload["nativeRelockErrorMessage"] = monitorErrorMessage
      }
    }
    return payload
  }

  func selectionTotalCount(_ selection: FamilyActivitySelection) -> Int {
    selection.applicationTokens.count
      + selection.categoryTokens.count
      + selection.webDomainTokens.count
  }
}

@available(iOS 15.2, *)
private struct FamilyActivityPickerSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var selection: FamilyActivitySelection

  let onCancel: () -> Void
  let onDone: (FamilyActivitySelection) -> Void

  init(
    initialSelection: FamilyActivitySelection,
    onCancel: @escaping () -> Void,
    onDone: @escaping (FamilyActivitySelection) -> Void
  ) {
    _selection = State(initialValue: initialSelection)
    self.onCancel = onCancel
    self.onDone = onDone
  }

  var body: some View {
    NavigationView {
      FamilyActivityPicker(selection: $selection)
        .navigationTitle("Choose Apps")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
              onCancel()
            }
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
              onDone(selection)
            }
          }
        }
    }
  }
}

@available(iOS 15.2, *)
private struct FamilyActivitySelectionPreviewSheet: View {
  let selection: FamilyActivitySelection
  let onDone: () -> Void

  private var applicationTokens: [ApplicationToken] {
    Array(selection.applicationTokens)
  }

  private var categoryTokens: [ActivityCategoryToken] {
    Array(selection.categoryTokens)
  }

  private var webDomainTokens: [WebDomainToken] {
    Array(selection.webDomainTokens)
  }

  var body: some View {
    NavigationView {
      List {
        if !applicationTokens.isEmpty {
          Section("Apps") {
            ForEach(applicationTokens, id: \.self) { token in
              Label(token)
            }
          }
        }

        if !categoryTokens.isEmpty {
          Section("Categories") {
            ForEach(categoryTokens, id: \.self) { token in
              Label(token)
            }
            if selection.includeEntireCategory {
              Text("Entire selected categories are restricted.")
                .font(.footnote)
                .foregroundColor(.secondary)
            }
          }
        }

        if !webDomainTokens.isEmpty {
          Section("Web Domains") {
            ForEach(webDomainTokens, id: \.self) { token in
              Label(token)
            }
          }
        }
      }
      .navigationTitle("Selected Apps")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            onDone()
          }
        }
      }
    }
  }
}

private final class ScreenTimeSelectionPreviewViewFactory: NSObject, FlutterPlatformViewFactory {
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    ScreenTimeSelectionPreviewPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args
    )
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

private final class ScreenTimeSelectionPreviewPlatformView: NSObject, FlutterPlatformView {
  private let containerView: UIView
  private let hostingController: UIHostingController<FamilyActivityInlinePreview>

  init(frame: CGRect, viewId: Int64, arguments: Any?) {
    let selection = ScreenTimeSelectionPreviewPlatformView.loadSelection()
    let expectedCount = ScreenTimeSelectionPreviewPlatformView.intValue(
      from: (arguments as? [String: Any])?["expectedCount"]
    )
    let totalCount = selection.applicationTokens.count
      + selection.categoryTokens.count
      + selection.webDomainTokens.count

    containerView = UIView(frame: frame)
    hostingController = UIHostingController(
      rootView: FamilyActivityInlinePreview(
        selection: selection,
        expectedCount: expectedCount
      )
    )

    super.init()

    containerView.backgroundColor = .clear
    hostingController.view.backgroundColor = .clear
    hostingController.view.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(hostingController.view)
    NSLayoutConstraint.activate([
      hostingController.view.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
      hostingController.view.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
      hostingController.view.topAnchor.constraint(equalTo: containerView.topAnchor),
      hostingController.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
    ])

    #if DEBUG
    print(
      "[screen-time][ios] inline preview render started; viewId=\(viewId) apps=\(selection.applicationTokens.count) categories=\(selection.categoryTokens.count) webDomains=\(selection.webDomainTokens.count)"
    )
    if totalCount == 0 && expectedCount > 0 {
      print("[screen-time][ios] inline preview fallback used; stored selection empty but Flutter expected \(expectedCount)")
    }
    #endif
  }

  func view() -> UIView {
    containerView
  }

  private static func loadSelection() -> FamilyActivitySelection {
    let defaults = UserDefaults(suiteName: screenTimeAppGroupIdentifier) ?? .standard
    if let data = defaults.data(forKey: familyActivitySelectionStoreKey),
       let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) {
      return selection
    }

    guard let data = UserDefaults.standard.data(forKey: familyActivitySelectionStoreKey),
          let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
      return FamilyActivitySelection()
    }
    return selection
  }

  private static func intValue(from value: Any?) -> Int {
    if let number = value as? NSNumber {
      return number.intValue
    }
    if let intValue = value as? Int {
      return intValue
    }
    return 0
  }
}

private struct FamilyActivityInlinePreview: View {
  let selection: FamilyActivitySelection
  let expectedCount: Int

  private var applicationTokens: [ApplicationToken] {
    Array(selection.applicationTokens)
  }

  private var categoryTokens: [ActivityCategoryToken] {
    Array(selection.categoryTokens)
  }

  private var webDomainTokens: [WebDomainToken] {
    Array(selection.webDomainTokens)
  }

  private var totalCount: Int {
    applicationTokens.count + categoryTokens.count + webDomainTokens.count
  }

  var body: some View {
    if totalCount == 0 {
      InlinePreviewFallbackText(expectedCount: expectedCount)
    } else {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 7) {
          ForEach(applicationTokens, id: \.self) { token in
            InlinePreviewTokenCard {
              Label(token)
            }
          }
          ForEach(categoryTokens, id: \.self) { token in
            InlinePreviewTokenCard {
              Label(token)
            }
          }
          ForEach(webDomainTokens, id: \.self) { token in
            InlinePreviewTokenCard {
              Label(token)
            }
          }
        }
        .padding(.vertical, 2)
        .padding(.trailing, 2)
      }
    }
  }
}

private struct InlinePreviewTokenCard<Content: View>: View {
  let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    content
      .labelStyle(.iconOnly)
      .imageScale(.large)
      .frame(width: 42, height: 42)
      .background(Color(UIColor.secondarySystemBackground))
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(Color(UIColor.separator).opacity(0.35), lineWidth: 0.5)
      )
  }
}

private struct InlinePreviewFallbackText: View {
  let expectedCount: Int

  var body: some View {
    Text(fallbackText)
      .font(.subheadline.weight(.semibold))
      .foregroundColor(.secondary)
      .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
  }

  private var fallbackText: String {
    if expectedCount <= 0 {
      return "No apps selected yet."
    }
    if expectedCount == 1 {
      return "1 app selected"
    }
    return "\(expectedCount) selections saved"
  }
}
