# Adding the Shield Action extension (one time, in Xcode)

The "Open ChessUnlock" button on the iPhone block screen needs a new
extension target. Its code is in `ChessUnlockShieldAction.swift` in this
folder. Do these steps once on the Mac, then build as usual.

1. Open `ios/Runner.xcworkspace` in Xcode.
2. File > New > Target... > iOS > **Shield Action Extension** > Next.
3. Product Name: `ShieldActionExtension`. Team: same as Runner.
   Embed in Application: **Runner**. Click Finish. If asked to activate the
   scheme, click **Cancel** (keep building Runner).
4. In the Project navigator, open the new `ShieldActionExtension` group.
   Delete the template file Xcode made (`ShieldActionExtension.swift`),
   choosing **Move to Trash**.
5. Right-click the `ShieldActionExtension` group > Add Files to "Runner"...
   Pick `ios/ShieldActionExtension/ChessUnlockShieldAction.swift`.
   Untick "Copy items if needed". Under Targets tick **ShieldActionExtension**
   only. Click Add.
6. Open the extension's `Info.plist` (in the same group) > NSExtension >
   change `NSExtensionPrincipalClass` to
   `$(PRODUCT_MODULE_NAME).ChessUnlockShieldAction`.
7. Select the **ShieldActionExtension** target > General > Minimum
   Deployments: set iOS to **15.2** (same as Runner).
8. Same target > Signing & Capabilities:
   - Automatically manage signing: on, Team: yours.
   - Bundle Identifier should be
     `com.aimlessoul.chessunlock.ShieldActionExtension` (Xcode fills this).
   - "+ Capability" > **Family Controls**.
   - "+ Capability" > **App Groups** > tick `group.com.aimlessoul.chessunlock`.
9. Select the **ShieldConfigurationExtension** target > Signing &
   Capabilities. Check that **App Groups** shows with
   `group.com.aimlessoul.chessunlock` ticked (its entitlements file now
   lists it). If it doesn't show, add it with "+ Capability" > App Groups.
10. Product > Build (Runner scheme). Then archive as usual.

Family Controls: if your Apple distribution approval for Family Controls
covers only listed bundle IDs, the new extension's bundle ID must be added
in the developer account (Certificates, Identifiers & Profiles >
Identifiers > the new ID > Family Controls) before an App Store build.

How to test on the iPhone
- Turn blocking on in ChessUnlock. Allow notifications when asked.
- Open a blocked app. The shield shows "Open ChessUnlock". Tap it: the
  shield closes and a notification "Solve a puzzle to unlock" appears.
  Tap the notification: ChessUnlock opens on the puzzle.
- Turn ChessUnlock's notifications off in iOS Settings, open ChessUnlock
  once, then open a blocked app: the button reads "Close" and the
  subtitle says "Open ChessUnlock to solve a puzzle."
