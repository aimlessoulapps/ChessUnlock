import 'package:chessUnlock/services/emergency_unlock_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'shared daily quota survives restart and plan changes, resets at midnight',
      () async {
    SharedPreferences.setMockInitialValues({});
    var premium = false;
    var now = DateTime(2026, 11, 1, 23, 59);
    EmergencyUnlockService create() =>
        EmergencyUnlockService(SharedPreferences.getInstance(),
            isPremium: () => premium, now: () => now);
    final service = create();
    addTearDown(service.dispose);
    await service.refreshUsage();
    expect(service.remainingToday, 3);
    expect(service.unlockMinutes, 1);
    for (var i = 0; i < 3; i++) {
      expect(await service.recordUseIfAvailable(), isTrue);
    }
    expect(await service.recordUseIfAvailable(), isFalse);
    premium = true;
    expect(service.remainingToday, 2);
    expect(service.unlockMinutes, 3);
    final restarted = create();
    addTearDown(restarted.dispose);
    await restarted.refreshUsage();
    expect(restarted.usedToday, 3);
    expect(await restarted.recordUseIfAvailable(), isTrue);
    premium = false;
    await restarted.refreshUsage();
    expect(restarted.usedToday, 4);
    expect(restarted.remainingToday, 0);
    premium = true;
    expect(restarted.remainingToday, 1);
    expect(await restarted.recordUseIfAvailable(), isTrue);
    expect(await restarted.recordUseIfAvailable(), isFalse);
    now = DateTime(2026, 11, 2);
    await restarted.refreshUsage();
    expect(restarted.usedToday, 0);
    expect(restarted.remainingToday, 5);
    premium = false;
    expect(restarted.remainingToday, 3);
    final results = await Future.wait(
        [restarted.recordUseIfAvailable(), restarted.recordUseIfAvailable()]);
    expect(results.where((value) => value).length, 1);
  });
  test(
      'failed iOS reservation refunds once and committed use cannot be refunded',
      () async {
    SharedPreferences.setMockInitialValues({});
    final service = EmergencyUnlockService(SharedPreferences.getInstance(),
        isPremium: () => false);
    addTearDown(service.dispose);
    expect(await service.recordUseIfAvailable(refundable: true), isTrue);
    expect(service.remainingToday, 2);
    expect(await service.recordUseIfAvailable(refundable: true), isFalse);
    await service.refundFailedUse();
    await service.refundFailedUse();
    expect(service.remainingToday, 3);
    expect(await service.recordUseIfAvailable(refundable: true), isTrue);
    service.completeUse();
    await service.refundFailedUse();
    expect(service.remainingToday, 2);
  });

  test('refund does not erase another use or a new day', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime(2026, 11, 5, 23, 59);
    final service = EmergencyUnlockService(Future.value(prefs),
        isPremium: () => true, now: () => now);
    addTearDown(service.dispose);
    await service.recordUseIfAvailable(refundable: true);
    await prefs.setInt(EmergencyUnlockService.countPrefsKey, 2);
    await service.refundFailedUse();
    expect(service.usedToday, 2);
    await service.recordUseIfAvailable(refundable: true);
    now = DateTime(2026, 11, 6);
    await service.refundFailedUse();
    expect(service.usedToday, 0);
  });

  test('malformed Android usage answer falls back to saved usage', () async {
    SharedPreferences.setMockInitialValues({});
    const channel = MethodChannel('chesslock/system');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getEmergencyUnlockUsage') {
        return <String, dynamic>{'dayKey': null, 'count': 'x'};
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final service = EmergencyUnlockService(SharedPreferences.getInstance(),
        isPremium: () => false,
        useAndroidQuota: true,
        now: () => DateTime(2026, 12, 14));
    addTearDown(service.dispose);
    await service.refreshUsage();
    expect(service.usedToday, 0);
  });
}
