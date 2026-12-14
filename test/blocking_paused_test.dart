import 'package:chessUnlock/services/app_lock/app_lock_service.dart';
import 'package:chessUnlock/services/app_lock/blocking_paused.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('missing permissions get a paused message', () {
    expect(
      blockingPausedMessage(AppLockPermissionIssue.usageAccessRequired),
      contains('Usage Access'),
    );
    expect(
      blockingPausedMessage(AppLockPermissionIssue.overlayPermissionRequired),
      contains('Display over other apps'),
    );
    expect(
      blockingPausedMessage(
          AppLockPermissionIssue.screenTimeAuthorizationRequired),
      contains('Screen Time'),
    );
  });

  test('no banner when nothing is missing', () {
    expect(blockingPausedMessage(null), isNull);
    expect(blockingPausedMessage(AppLockPermissionIssue.none), isNull);
    expect(blockingPausedMessage(AppLockPermissionIssue.unsupported), isNull);
  });
}
