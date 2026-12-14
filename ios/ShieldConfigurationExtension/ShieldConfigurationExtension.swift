import ManagedSettings
import ManagedSettingsUI
import UIKit

final class ShieldConfigurationExtension: ShieldConfigurationDataSource {
  private let title = ShieldConfiguration.Label(
    text: "This app is Restricted",
    color: .label
  )
  private let subtitle = ShieldConfiguration.Label(
    text: "Solve a chess puzzle in ChessUnlock to use this app.",
    color: .secondaryLabel
  )
  private let primaryButtonLabel = ShieldConfiguration.Label(
    text: "Open ChessUnlock",
    color: .white
  )
  // Fix 12: iOS can't open ChessUnlock from a shield. The button posts a
  // notification that does (ShieldActionExtension); without notification
  // permission it can only close, so say that instead.
  private let closeButtonLabel = ShieldConfiguration.Label(
    text: "Close",
    color: .white
  )
  private let closeSubtitle = ShieldConfiguration.Label(
    text: "Open ChessUnlock to solve a puzzle.",
    color: .secondaryLabel
  )

  private var notificationsAllowed: Bool {
    UserDefaults(suiteName: "group.com.aimlessoul.chessunlock")?
      .bool(forKey: "ios.shield.notificationsAllowed.v1") ?? false
  }
  private let primaryButtonBackgroundColor = UIColor(
    red: 0.263,
    green: 0.839,
    blue: 0.431,
    alpha: 1.0
  )

  override func configuration(
    shielding application: Application
  ) -> ShieldConfiguration {
    configuration()
  }

  override func configuration(
    shielding application: Application,
    in category: ActivityCategory
  ) -> ShieldConfiguration {
    configuration()
  }

  override func configuration(
    shielding webDomain: WebDomain
  ) -> ShieldConfiguration {
    configuration()
  }

  override func configuration(
    shielding webDomain: WebDomain,
    in category: ActivityCategory
  ) -> ShieldConfiguration {
    configuration()
  }

  private func configuration() -> ShieldConfiguration {
    ShieldConfiguration(
      backgroundBlurStyle: .systemMaterial,
      backgroundColor: .systemBackground,
      icon: appIcon(),
      title: title,
      subtitle: notificationsAllowed ? subtitle : closeSubtitle,
      primaryButtonLabel: notificationsAllowed ? primaryButtonLabel : closeButtonLabel,
      primaryButtonBackgroundColor: primaryButtonBackgroundColor
    )
  }

  private func appIcon() -> UIImage? {
    UIImage(named: "AppIcon")
  }
}
