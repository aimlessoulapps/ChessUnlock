import 'package:chessUnlock/services/analytics_consent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

void main() {
  test('consent not required keeps full collection', () {
    expect(decideAnalyticsConsent(status: ConsentStatus.notRequired),
        const AnalyticsConsentDecision.all(true));
  });

  test('required but not given, or unknown, collects nothing', () {
    expect(decideAnalyticsConsent(status: ConsentStatus.required),
        const AnalyticsConsentDecision.all(false));
    expect(decideAnalyticsConsent(status: ConsentStatus.unknown),
        const AnalyticsConsentDecision.all(false));
  });

  test('accept all grants everything', () {
    expect(
      decideAnalyticsConsent(
        status: ConsentStatus.obtained,
        tcfPurposeConsents: '11111111111',
        tcfGdprApplies: 1,
      ),
      const AnalyticsConsentDecision.all(true),
    );
  });

  test('reject all grants nothing', () {
    expect(
      decideAnalyticsConsent(
        status: ConsentStatus.obtained,
        tcfPurposeConsents: '00000000000',
        tcfGdprApplies: 1,
      ),
      const AnalyticsConsentDecision.all(false),
    );
  });

  test('partial consent maps purposes', () {
    // Purposes 1 and 8 only: analytics and ad storage, no ad data/personalisation.
    expect(
      decideAnalyticsConsent(
        status: ConsentStatus.obtained,
        tcfPurposeConsents: '10000001000',
        tcfGdprApplies: 1,
      ),
      const AnalyticsConsentDecision(
        analyticsStorage: true,
        adStorage: true,
        adUserData: false,
        adPersonalization: false,
      ),
    );
  });

  test('obtained with no TCF data collects nothing; GDPR not applying grants',
      () {
    expect(decideAnalyticsConsent(status: ConsentStatus.obtained),
        const AnalyticsConsentDecision.all(false));
    expect(
        decideAnalyticsConsent(
            status: ConsentStatus.obtained, tcfGdprApplies: 0),
        const AnalyticsConsentDecision.all(true));
  });
}
