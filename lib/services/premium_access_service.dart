import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'revenuecat_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class PremiumAccessService extends ChangeNotifier {
  PremiumAccessService(this._prefsFuture, {RevenueCatClient? client})
      : _client = client ?? StoreRevenueCatClient();

  final Future<SharedPreferences> _prefsFuture;

  static const freeUnlockMinutes = 30;
  static const premiumUnlockMinutes = 180;
  static const defaultUnlockMinutes = 15;
  static const unlockDurationPrefsKey = "unlockDurationMinutes";
  static const unlockMinuteOptions = <int>[
    5,
    10,
    15,
    30,
    45,
    60,
    120,
    180,
  ];
  static const premiumPuzzleActionDelay = Duration(seconds: 30);

  final RevenueCatClient _client;
  static const entitlementIdentifier = 'premium';
  static const offeringIdentifier =
      String.fromEnvironment('REVENUECAT_OFFERING_ID');
  bool _isPremium = false;
  bool _localOverride = false;
  Future<void>? _localInitialization;
  static const _overrideKey = 'premium.reviewerOverride.v1';
  bool get supportsRedeemCode =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get hasLocalOverride => supportsRedeemCode && _localOverride;
  bool _configured = false;
  bool _disposed = false;
  bool busy = false;
  Future<void>? _initialization;
  Future<void>? _refresh;
  Timer? _expiryTimer;
  Timer? _refreshTimer;
  DateTime? _validUntil;

  /// When the access deadline passes (paid expiry or the 3-day offline cache
  /// limit), access is kept while RevenueCat is asked again. It ends early
  /// only if RevenueCat answers that the user isn't Premium; if RevenueCat
  /// can't be reached at all, it ends after this long.
  static const deadlineRecheckGrace = Duration(hours: 24);
  DateTime? _graceUntil;
  Package? monthlyPackage;
  String? storeMessage;
  String? _managementURL;

  Future<bool> manageSubscription({
    Future<bool> Function(Uri)? openUrl,
  }) async {
    await refreshPremiumStatus();
    final fallback = switch (defaultTargetPlatform) {
      TargetPlatform.android =>
        Uri.parse('https://play.google.com/store/account/subscriptions'),
      TargetPlatform.iOS =>
        Uri.parse('https://apps.apple.com/account/subscriptions'),
      _ => null,
    };
    final management = Uri.tryParse(_managementURL ?? '');
    final urls = <Uri>{
      if (management != null &&
          management.scheme == 'https' &&
          management.host.isNotEmpty)
        management,
      if (fallback != null) fallback,
    };
    for (final url in urls) {
      try {
        final opened = await (openUrl != null
            ? openUrl(url)
            : launchUrl(url, mode: LaunchMode.externalApplication));
        if (opened) return true;
      } catch (_) {
        // Try the store fallback if the customer's link cannot be opened.
      }
    }
    return false;
  }

  bool get hasSubscriptionPremium {
    if (!_isPremium) return false;
    final deadline = _accessDeadline;
    return deadline == null || DateTime.now().isBefore(deadline);
  }

  DateTime? get _accessDeadline {
    final validUntil = _validUntil;
    final grace = _graceUntil;
    if (validUntil == null) return grace;
    if (grace == null) return validUntil;
    return grace.isAfter(validUntil) ? grace : validUntil;
  }
  bool get isPremium => hasLocalOverride || hasSubscriptionPremium;
  // The native Android watcher also needs a persistent validity deadline.
  // Local access has no expiry; disabling it re-syncs the subscription deadline.
  int get premiumValidUntilMs => hasLocalOverride
      ? 253402300799000
      : hasSubscriptionPremium
          ? (_accessDeadline?.millisecondsSinceEpoch ?? 0)
          : 0;
  String? get monthlyPrice => monthlyPackage?.storeProduct.priceString;

  Future<void> _loadLocalOverride() => _localInitialization ??= () async {
        if (!supportsRedeemCode) return;
        final prefs = await _prefsFuture;
        _localOverride = prefs.getBool(_overrideKey) ?? false;
        if (!_disposed) notifyListeners();
      }();

  Future<String> redeemCode(String code) async {
    if (!supportsRedeemCode) return 'Code redemption is unavailable.';
    if (code.trim() != '8SNLQP-GDKJLE-686ST2-S494WB') {
      return 'Incorrect access code. Please try again.';
    }
    return _saveLocalOverride(true);
  }

  Future<String> disableLocalOverride() => _saveLocalOverride(false);

  Future<String> _saveLocalOverride(bool enabled) async {
    if (!supportsRedeemCode) return 'Code redemption is unavailable.';
    if (busy) return 'An operation is already in progress. Please try again.';
    busy = true;
    if (!_disposed) notifyListeners();
    try {
      await _loadLocalOverride();
      final prefs = await _prefsFuture;
      if (!await prefs.setBool(_overrideKey, enabled)) {
        return 'Could not save access code settings. Please try again.';
      }
      _localOverride = enabled;
      return enabled
          ? 'Code redeemed. Premium is now active.'
          : 'Code access disabled. Normal subscription access restored.';
    } catch (_) {
      return 'Could not save access code settings. Please try again.';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  bool canUnlockForMinutes(int minutes) =>
      unlockMinuteOptions.contains(minutes) &&
      minutes <= (isPremium ? premiumUnlockMinutes : freeUnlockMinutes);

  int normalizeUnlockMinutes(int? minutes) {
    final limit = isPremium ? premiumUnlockMinutes : freeUnlockMinutes;
    final clamped = (minutes ?? defaultUnlockMinutes)
        .clamp(unlockMinuteOptions.first, limit);
    return unlockMinuteOptions.lastWhere((option) => option <= clamped);
  }

  Future<int> loadUnlockMinutes() async {
    final prefs = await _prefsFuture;
    final minutes =
        normalizeUnlockMinutes(prefs.getInt(unlockDurationPrefsKey));
    await prefs.setInt(unlockDurationPrefsKey, minutes);
    return minutes;
  }

  Future<void> saveUnlockMinutes(int minutes) async {
    final prefs = await _prefsFuture;
    if (!canUnlockForMinutes(minutes)) {
      throw ArgumentError.value(
          minutes, "minutes", "Unlock duration not allowed");
    }
    await prefs.setInt(unlockDurationPrefsKey, minutes);
  }

  static String formatUnlockMinutes(int minutes) {
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    if (hours == 0) return "$remainder min";
    return remainder == 0
        ? "$hours ${hours == 1 ? 'hr' : 'hrs'}"
        : "$hours hr $remainder min";
  }

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    await _loadLocalOverride();
    final prefs = await _prefsFuture;
    await prefs.remove('premium.enabled');
    await prefs.remove('premium.developerOverride');
    try {
      await _client.configure();
      if (_disposed) return;
      _configured = true;
      _client.addListener(_applyCustomerInfo);
      _refreshTimer = Timer.periodic(const Duration(minutes: 5), (_) {
        unawaited(refreshPremiumStatus());
      });
    } catch (_) {
      storeMessage = 'Subscriptions are unavailable. Please try again.';
      _initialization = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> refreshPremiumStatus() =>
      _refresh ??= _refreshStatus().whenComplete(() => _refresh = null);

  Future<void> _refreshStatus() async {
    await initialize();
    if (!_configured || _disposed) return;
    try {
      // RevenueCat owns the persistent cache. Do not replace it with a saved bool
      // or invalidate it before fetching, so offline startup can use valid data.
      _applyCustomerInfo(await _client.customerInfo());
    } catch (_) {
      // Retain only previously verified, unexpired access on transport failures.
      // During a deadline recheck the grace window keeps access until
      // RevenueCat answers or the grace ends.
      if (!isPremium) _setPremium(false);
    }
  }

  void _applyCustomerInfo(CustomerInfo info) {
    if (_disposed) return;
    _managementURL = info.managementURL;
    final entitlement = info.entitlements.active[entitlementIdentifier];
    if (info.entitlements.verification == VerificationResult.failed ||
        entitlement?.verification == VerificationResult.failed) {
      // A failed signature never grants access, including through a listener.
      _setPremium(false);
      return;
    }
    if (entitlement == null ||
        !entitlement.isActive ||
        entitlement.store == Store.testStore) {
      _setPremium(false);
      return;
    }
    final requestDate = DateTime.tryParse(info.requestDate);
    final expiration = DateTime.tryParse(entitlement.expirationDate ?? '');
    // Bound fallback access to the SDK's offline grace window and the paid expiry.
    final cacheLimit =
        (requestDate ?? DateTime.now()).add(const Duration(days: 3));
    final previousValidUntil = _validUntil;
    _validUntil = expiration != null && expiration.isBefore(cacheLimit)
        ? expiration
        : cacheLimit;
    _expiryTimer?.cancel();
    if (!DateTime.now().isBefore(_validUntil!)) {
      // Active entitlement, but this information is too old to trust (the
      // device has been offline past the cache limit or the paid expiry).
      // That isn't a confirmed "not Premium", so a Premium user keeps access
      // while we keep asking RevenueCat.
      if (_isPremium) {
        _startDeadlineRecheck();
      } else {
        _setPremium(false);
      }
      return;
    }
    _graceUntil = null;
    _expiryTimer = Timer(
      _validUntil!.difference(DateTime.now()),
      _startDeadlineRecheck,
    );
    // willRenew is deliberately ignored: cancellation retains paid access.
    _setPremium(true);
    if (previousValidUntil != _validUntil && !_disposed) notifyListeners();
  }

  /// Called when the access deadline passes. Keeps Premium for a grace
  /// window and asks RevenueCat; only its answer (or the end of the grace
  /// window with no answer) removes Premium.
  void _startDeadlineRecheck() {
    if (_disposed || !_isPremium) return;
    if (_graceUntil == null || !DateTime.now().isBefore(_graceUntil!)) {
      if (_graceUntil != null) {
        // Grace already used up without any confirmation.
        _setPremium(false);
        return;
      }
      _graceUntil = DateTime.now().add(deadlineRecheckGrace);
      if (!_disposed) notifyListeners();
    }
    _expiryTimer?.cancel();
    _expiryTimer = Timer(_graceUntil!.difference(DateTime.now()), () {
      if (_disposed) return;
      _setPremium(false);
    });
    unawaited(refreshPremiumStatus());
  }

  void _setPremium(bool value) {
    final changed = _isPremium != value;
    _isPremium = value;
    if (!value) {
      _validUntil = null;
      _graceUntil = null;
      _expiryTimer?.cancel();
    }
    if (changed && !_disposed) notifyListeners();
  }

  Future<void> loadOffering() async {
    await initialize();
    if (!_configured || _disposed) return;
    try {
      final offerings = await _client.offerings();
      final offering = offeringIdentifier.isEmpty
          ? offerings.current
          : offerings.all[offeringIdentifier];
      final package = offering?.monthly;
      monthlyPackage =
          package?.storeProduct.subscriptionPeriod == 'P1M' ? package : null;
      storeMessage = monthlyPackage == null
          ? 'Monthly subscription is unavailable. Please try again later.'
          : null;
    } catch (_) {
      monthlyPackage = null;
      storeMessage =
          'Could not load the subscription. Check your connection and retry.';
    }
    if (!_disposed) notifyListeners();
  }

  Future<String> subscribe() => _transact(restore: false);
  Future<String> restorePurchases() => _transact(restore: true);

  Future<String> _transact({required bool restore}) async {
    if (busy) return 'A purchase operation is already in progress.';
    busy = true;
    if (!_disposed) notifyListeners();
    try {
      await initialize();
      if (!_configured) return storeMessage ?? 'Subscriptions are unavailable.';
      if (!restore && monthlyPackage == null) await loadOffering();
      if (!restore && monthlyPackage == null) {
        return storeMessage ?? 'Monthly subscription is unavailable.';
      }
      final info = restore
          ? await _client.restore()
          : await _client.purchase(monthlyPackage!);
      _applyCustomerInfo(info);
      // Purchase/restore CustomerInfo is authoritative; the SDK also updates its cache.
      return hasSubscriptionPremium
          ? (restore ? 'Premium purchases restored.' : 'Premium is now active.')
          : (restore
              ? 'No active Premium subscription was found.'
              : 'Purchase received. Premium will activate when the store confirms payment.');
    } on PlatformException catch (error) {
      final code = PurchasesErrorHelper.getErrorCode(error);
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        return 'Purchase cancelled.';
      }
      if (code == PurchasesErrorCode.paymentPendingError) {
        return 'Payment is pending. Premium will activate after approval.';
      }
      return restore
          ? 'Could not restore purchases. Please try again.'
          : 'Purchase failed. Please try again.';
    } catch (_) {
      return 'The store is unavailable. Please try again.';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _expiryTimer?.cancel();
    _refreshTimer?.cancel();
    if (_configured) _client.removeListener(_applyCustomerInfo);
    super.dispose();
  }
}
