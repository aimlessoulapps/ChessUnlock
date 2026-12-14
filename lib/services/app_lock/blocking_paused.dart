import 'app_lock_service.dart';

/// Text for the banner shown while blocking is switched on but can't run
/// because a permission is missing. Returns null when no banner is needed.
String? blockingPausedMessage(AppLockPermissionIssue? issue) {
  switch (issue) {
    case AppLockPermissionIssue.usageAccessRequired:
      return "Blocking is paused. ChessUnlock needs Usage Access.";
    case AppLockPermissionIssue.overlayPermissionRequired:
      return "Blocking is paused. ChessUnlock needs Display over other apps.";
    case AppLockPermissionIssue.screenTimeAuthorizationRequired:
      return "Blocking is paused. ChessUnlock needs Screen Time permission.";
    case AppLockPermissionIssue.none:
    case AppLockPermissionIssue.unsupported:
    case null:
      return null;
  }
}
