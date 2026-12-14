import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_android/shared_preferences_android.dart';

/// What Firebase Analytics may collect, from the user's ad consent (UMP).
@immutable
class AnalyticsConsentDecision {
  const AnalyticsConsentDecision({
    required this.analyticsStorage,
    required this.adStorage,
    required this.adUserData,
    required this.adPersonalization,
  });

  const AnalyticsConsentDecision.all(bool granted)
      : analyticsStorage = granted,
        adStorage = granted,
        adUserData = granted,
        adPersonalization = granted;

  final bool analyticsStorage;
  final bool adStorage;
  final bool adUserData;
  final bool adPersonalization;

  @override
  bool operator ==(Object other) =>
      other is AnalyticsConsentDecision &&
      other.analyticsStorage == analyticsStorage &&
      other.adStorage == adStorage &&
      other.adUserData == adUserData &&
      other.adPersonalization == adPersonalization;

  @override
  int get hashCode =>
      Object.hash(analyticsStorage, adStorage, adUserData, adPersonalization);

  @override
  String toString() => 'AnalyticsConsentDecision(analytics: $analyticsStorage, '
      'adStorage: $adStorage, adUserData: $adUserData, '
      'adPersonalization: $adPersonalization)';
}

/// Maps the UMP consent status (and, when consent was given through the
/// GDPR form, the IAB TCF purpose consents UMP saved) to Firebase consent.
///
/// - Consent not required: everything granted (unchanged behaviour).
/// - Required but not given yet, or unknown: nothing granted.
/// - Given: Google's TCF mapping for the ad signals (ad storage = purpose 1,
///   ad user data = purposes 1 and 7, ad personalization = purposes 3 and 4)
///   and purpose 1 plus 8 or 9 (measurement/statistics) for analytics.
AnalyticsConsentDecision decideAnalyticsConsent({
  required ConsentStatus status,
  String? tcfPurposeConsents,
  int? tcfGdprApplies,
}) {
  switch (status) {
    case ConsentStatus.notRequired:
      return const AnalyticsConsentDecision.all(true);
    case ConsentStatus.required:
    case ConsentStatus.unknown:
      return const AnalyticsConsentDecision.all(false);
    case ConsentStatus.obtained:
      if (tcfGdprApplies == 0) return const AnalyticsConsentDecision.all(true);
      final purposes = tcfPurposeConsents ?? "";
      bool p(int n) => purposes.length >= n && purposes[n - 1] == "1";
      return AnalyticsConsentDecision(
        analyticsStorage: p(1) && (p(8) || p(9)),
        adStorage: p(1),
        adUserData: p(1) && p(7),
        adPersonalization: p(3) && p(4),
      );
  }
}

/// Applies the decision to Firebase Analytics. Crashlytics is not changed.
class AnalyticsConsent {
  AnalyticsConsent._();

  // UMP writes TCF data to the app's default SharedPreferences file on
  // Android and to standard UserDefaults on iOS.
  static const _androidDefaultPrefsFile =
      "com.aimlessoul.chessunlock_preferences";

  static AnalyticsConsentDecision? _applied;

  static Future<void> apply({ConsentInformation? information}) async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    try {
      final info = information ?? ConsentInformation.instance;
      final status = await info.getConsentStatus();
      String? purposes;
      int? gdprApplies;
      if (status == ConsentStatus.obtained) {
        final prefs = SharedPreferencesAsync(
          options: defaultTargetPlatform == TargetPlatform.android
              ? const SharedPreferencesAsyncAndroidOptions(
                  backend: SharedPreferencesAndroidBackendLibrary
                      .SharedPreferences,
                  originalSharedPreferencesOptions:
                      AndroidSharedPreferencesStoreOptions(
                    fileName: _androidDefaultPrefsFile,
                  ),
                )
              : const SharedPreferencesOptions(),
        );
        try {
          purposes = await prefs.getString("IABTCF_PurposeConsents");
          gdprApplies = await prefs.getInt("IABTCF_gdprApplies");
        } catch (_) {}
      }
      final decision = decideAnalyticsConsent(
        status: status,
        tcfPurposeConsents: purposes,
        tcfGdprApplies: gdprApplies,
      );
      if (decision == _applied) return;
      await FirebaseAnalytics.instance.setConsent(
        analyticsStorageConsentGranted: decision.analyticsStorage,
        adStorageConsentGranted: decision.adStorage,
        adUserDataConsentGranted: decision.adUserData,
        adPersonalizationSignalsConsentGranted: decision.adPersonalization,
      );
      _applied = decision;
    } catch (_) {
      // Firebase not configured or the platform call failed; keep defaults.
    }
  }
}
