import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';
import 'dart:typed_data';
import 'package:firebase_core/firebase_core.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:advanced_chess_board/advanced_chess_board.dart'
    show BoardMoveAnimation;
import 'package:advanced_chess_board/chess_board_controller.dart';
import 'package:chess/chess.dart' as ch;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' hide Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_options.dart';
import 'legal_links.dart';
import 'services/app_lock/app_lock_service.dart';
import 'services/app_lock/blocking_paused.dart';
import 'services/analytics_service.dart';
import 'services/crashlytics_service.dart';
import 'services/emergency_unlock_service.dart';
import 'services/ad_consent_service.dart';
import 'services/ad_units.dart';
import 'services/practice_interstitial.dart';
import 'services/native_ad_cache.dart';
import 'services/level_service.dart';
import 'services/lock_state_controller.dart';
import 'services/premium_access_service.dart';
import 'services/puzzle_queue_service.dart';
import 'services/puzzle_moves.dart';
import 'services/analytics_consent.dart';
import 'services/icon_file_cache.dart';
import 'services/stats_repository.dart';
import 'ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final firebaseReady = await _initializeFirebaseIfConfigured();
  if (firebaseReady) {
    // Fix 13: apply the last known privacy consent before any analytics
    // event; refreshed again once UMP has checked (below).
    await AnalyticsConsent.apply();
    AppCrashlytics.initializeErrorHandling();
    AppCrashlytics.logAppOpened();
    AppCrashlytics.runDebugCrashTestIfRequested();
  }
  final openPuzzleOnStart =
      await createAppLockService().consumeOpenPuzzleRequest();
  runApp(MyApp(initialTab: openPuzzleOnStart ? 1 : 0));
  if (firebaseReady) {
    // Runs after the UMP update/form and after the privacy options form.
    AdConsentService.instance
        .addListener(() => unawaited(AnalyticsConsent.apply()));
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(AdConsentService.instance.initialize());
  });
}

Future<bool> _initializeFirebaseIfConfigured() async {
  final FirebaseOptions options;
  try {
    options = DefaultFirebaseOptions.currentPlatform;
  } on UnsupportedError catch (error) {
    debugPrint("[firebase][init] Firebase not configured: $error");
    return false;
  }

  await Firebase.initializeApp(options: options);
  return true;
}

class MyApp extends StatefulWidget {
  final int initialTab;

  const MyApp({
    super.key,
    this.initialTab = 0,
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static const _kThemeMode = "themeMode"; // system/dark/light
  late final Future<SharedPreferences> _prefsFuture =
      SharedPreferences.getInstance();
  AppThemeMode _mode = AppThemeMode.system;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await _prefsFuture;
    final raw = (prefs.getString(_kThemeMode) ?? "system").toLowerCase();
    final mode = switch (raw) {
      "dark" => AppThemeMode.dark,
      "light" => AppThemeMode.light,
      _ => AppThemeMode.system,
    };
    if (!mounted) return;
    if (mode != _mode) {
      setState(() => _mode = mode);
    }
  }

  Future<void> _setTheme(AppThemeMode mode) async {
    final prefs = await _prefsFuture;
    await prefs.setString(
      _kThemeMode,
      switch (mode) {
        AppThemeMode.dark => "dark",
        AppThemeMode.light => "light",
        AppThemeMode.system => "system",
      },
    );
    if (!mounted) return;
    setState(() => _mode = mode);
  }

  ThemeMode get _themeMode => switch (_mode) {
        AppThemeMode.dark => ThemeMode.dark,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.system => ThemeMode.system,
      };

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "ChessUnlock",
      debugShowCheckedModeBanner: false,
      theme: _buildAppTheme(Brightness.light),
      darkTheme: _buildAppTheme(Brightness.dark),
      themeMode: _themeMode,
      home: ChessUnlockShell(
        initialTab: widget.initialTab,
        themeMode: _mode,
        onThemeModeChanged: _setTheme,
      ),
    );
  }
}

ThemeData _buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: dark ? const Color(0xFF43D66E) : const Color(0xFF16A34A),
    onPrimary: dark ? const Color(0xFF06110A) : Colors.white,
    secondary: dark ? const Color(0xFF74E59A) : const Color(0xFF22C55E),
    onSecondary: dark ? const Color(0xFF06110A) : Colors.white,
    error: dark ? const Color(0xFFFFB4AB) : const Color(0xFFBA1A1A),
    onError: dark ? const Color(0xFF690005) : Colors.white,
    surface: dark ? const Color(0xFF0B0F0D) : const Color(0xFFF7FAF8),
    onSurface: dark ? const Color(0xFFF4F7F5) : const Color(0xFF101513),
    surfaceContainerLowest:
        dark ? const Color(0xFF080B09) : const Color(0xFFFFFFFF),
    surfaceContainerLow:
        dark ? const Color(0xFF101411) : const Color(0xFFFFFFFF),
    surfaceContainer: dark ? const Color(0xFF151A17) : const Color(0xFFFFFFFF),
    surfaceContainerHigh:
        dark ? const Color(0xFF171D19) : const Color(0xFFF0F6F2),
    surfaceContainerHighest:
        dark ? const Color(0xFF1E2420) : const Color(0xFFEEF5F0),
    onSurfaceVariant: dark ? const Color(0xFF8F9B94) : const Color(0xFF647067),
    outline: dark ? const Color(0xFF536157) : const Color(0xFFB8C3BA),
    outlineVariant: dark ? const Color(0xFF27342C) : const Color(0xFFD7E2D9),
    inverseSurface: dark ? const Color(0xFFF4F7F5) : const Color(0xFF1B1F1C),
    onInverseSurface: dark ? const Color(0xFF101513) : const Color(0xFFF4F7F5),
    inversePrimary: dark ? const Color(0xFF16A34A) : const Color(0xFF43D66E),
    shadow: Colors.black,
    scrim: Colors.black,
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
  );
  final textTheme = _safeScaleTextTheme(base.textTheme, 0.94).apply(
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );
  return base.copyWith(
    textTheme: textTheme,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w800,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dark ? scheme.surfaceContainerHighest : scheme.onSurface,
      contentTextStyle: TextStyle(
        color: dark ? scheme.onSurface : scheme.surface,
        fontWeight: FontWeight.w600,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        disabledBackgroundColor: scheme.surfaceContainerHighest,
        disabledForegroundColor:
            scheme.onSurfaceVariant.withValues(alpha: 0.65),
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      indicatorColor: scheme.primary.withValues(alpha: dark ? 0.18 : 0.12),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor:
          scheme.surfaceContainerHighest.withValues(alpha: dark ? 0.45 : 0.7),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide:
            BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide:
            BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: scheme.primary.withValues(alpha: 0.85)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.onPrimary
            : scheme.onSurfaceVariant,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.surfaceContainerHighest,
      ),
    ),
  );
}

TextTheme _safeScaleTextTheme(TextTheme t, double factor) {
  TextStyle? scale(TextStyle? s) {
    if (s == null) return null;
    final fs = s.fontSize;
    if (fs == null) return s;
    return s.copyWith(fontSize: fs * factor);
  }

  return t.copyWith(
    displayLarge: scale(t.displayLarge),
    displayMedium: scale(t.displayMedium),
    displaySmall: scale(t.displaySmall),
    headlineLarge: scale(t.headlineLarge),
    headlineMedium: scale(t.headlineMedium),
    headlineSmall: scale(t.headlineSmall),
    titleLarge: scale(t.titleLarge),
    titleMedium: scale(t.titleMedium),
    titleSmall: scale(t.titleSmall),
    bodyLarge: scale(t.bodyLarge),
    bodyMedium: scale(t.bodyMedium),
    bodySmall: scale(t.bodySmall),
    labelLarge: scale(t.labelLarge),
    labelMedium: scale(t.labelMedium),
    labelSmall: scale(t.labelSmall),
  );
}

///
/// ChessUnlockShell = app logic + state + platform calls
/// UI widgets live in ui.dart
///
class ChessUnlockShell extends StatefulWidget {
  final int initialTab;
  final PremiumAccessService? premiumAccess;
  final PuzzleQueueService? puzzleQueue;
  final AppThemeMode themeMode;
  final Future<void> Function(AppThemeMode mode) onThemeModeChanged;

  const ChessUnlockShell({
    super.key,
    this.initialTab = 0,
    required this.themeMode,
    this.premiumAccess,
    this.puzzleQueue,
    required this.onThemeModeChanged,
  });

  @override
  State<ChessUnlockShell> createState() => _ChessUnlockShellState();
}

class _ChessUnlockShellState extends State<ChessUnlockShell>
    with WidgetsBindingObserver {
  late final Future<SharedPreferences> _prefsFuture =
      SharedPreferences.getInstance();
  late final LockStateController _lockState;
  late final StatsRepository _statsRepository;
  late final PuzzleQueueService _puzzleQueue;
  late final PremiumAccessService _premiumAccess;
  late final EmergencyUnlockService _emergencyUnlock;
  late final AppLockService _appLock;
  bool _unsupportedAppLockMessageShown = false;
  NativeAppSelectionResult? _appLockSelectionSummary;
  bool _returnHomeAfterEditPuzzleSolve = false;
  int _appLockSelectionPreviewRevision = 0;

  DateTime? get _unlockedUntil => _lockState.unlockedUntil;
  set _unlockedUntil(DateTime? value) => _lockState.unlockedUntil = value;

  bool get _indefiniteUnlock => _lockState.indefiniteUnlock;
  set _indefiniteUnlock(bool value) => _lockState.indefiniteUnlock = value;

  bool get _lockEnabled => _lockState.lockEnabled;
  set _lockEnabled(bool value) => _lockState.lockEnabled = value;

  Set<String> get _lockedPackages => _lockState.lockedPackages;
  set _lockedPackages(Set<String> value) => _lockState.lockedPackages = value;

  int get _lockedSelectionCount =>
      _appLockSelectionSummary?.totalCount ?? _lockedPackages.length;

  List<String> get _lockedSelectionSummaryLines =>
      _appLockSelectionSummary?.summaryLines ?? const <String>[];

  bool get _hasAnyLockedSelection => _lockedSelectionCount > 0;

  // Board
  final ChessBoardController _boardController = ChessBoardController();
  bool _suppressBoardListener = false;

  // Puzzle
  ChessPuzzle? _puzzle;
  ch.Chess? _engine;

  int _progressIndex = 0;
  bool _solved = false;
  bool _unlockAvailable = false;
  bool _extraPuzzleMode = false;
  late final PracticeInterstitial _practiceInterstitial;
  Future<void>? _practiceCompletion;
  bool _practiceTransitionBusy = false;
  bool _puzzleSolvedChoiceShown = false;
  bool _puzzleSolvedDialogShowing = false;
  bool _needsFreshPuzzleOnNextOpen = false;

  bool _loadingPuzzle = false;
  String? _loadError;

  // confirmed position
  String _positionFen = startingFen;

  // pending user move
  String? _pendingUserFen;

  // auto-check
  bool _isChecking = false;
  bool _waitingForOpponent = false;

  /// From and to squares of the last move played in the puzzle.
  List<String> _lastMoveSquares = const [];

  /// How long the opponent waits before replying.
  static const _opponentReplyDelay = Duration(milliseconds: 250);

  /// The opponent's reply, slid slowly across the board so it's easy to see.
  BoardMoveAnimation? _replyAnimation;
  int _replyAnimationId = 0;
  Timer? _autoCheckTimer;
  Timer? _checkTimeout;
  int _checkToken = 0;

  Timer? _ticker;
  bool _syncExpiryInFlight = false;
  String? _lastTickerUiSnapshot;

  // orientation
  bool _userPlaysBlack = false;

  // Difficulty
  static const List<String> _difficultyOptions = [
    "easiest",
    "easier",
    "normal",
    "harder",
    "hardest",
  ];
  late final LevelService _levelService = LevelService(_prefsFuture);

  // Shared prefs keys
  static const _kDifficulty = "puzzleDifficulty";
  // A solved puzzle's unlock survives the app being closed, for a short time.
  static const _kSolvedUnlockUntilMs = "unlock.solvedPendingUntilMs";
  static const _solvedUnlockKeepFor = Duration(minutes: 10);
  static const _kOnboardingComplete = "onboardingComplete";
  static const _kOnboardingAnswers = "onboardingAnswers.v1";
  static const _kLockedAppIconCache = "lockedAppIconCache.v1";
  static const Duration _kLaunchableAppsCacheTtl = Duration(minutes: 10);

  bool _onboardingDialogQueued = false;

  int _statSolved = 0;
  int _statBestRating = 0;
  int _statFirstTry = 0;
  int _statSkipped = 0;
  List<PuzzleResult> _puzzleResults = <PuzzleResult>[];
  bool _hintUsedThisPuzzle = false;

  // attempts per puzzle
  int _attemptsThisPuzzle = 0;

  // =========================
  // Hint + Skip ads
  // =========================
  static const Duration _rewardedInitialRetryDelay = Duration(seconds: 30);
  static const Duration _rewardedMaxRetryDelay = Duration(minutes: 5);

  RewardedAd? _rewardedAd;
  Future<RewardedAd?>? _rewardedAdLoadFuture;
  LoadAdError? _lastRewardedAdLoadError;
  AdError? _lastRewardedAdShowError;
  DateTime? _nextRewardedRetryAt;
  Duration _rewardedRetryDelay = _rewardedInitialRetryDelay;
  Timer? _rewardedRetryTimer;
  bool _rewardedAdShowing = false;
  bool _rewardedActionInProgress = false;
  bool _rewardedDialogShowing = false;
  bool _loggedInvalidRewardedAdUnitId = false;
  bool _loggedRewardedConfiguration = false;
  Timer? _premiumHintWaitTimer;
  Timer? _premiumSkipWaitTimer;
  DateTime? _premiumHintReadyAt;
  DateTime? _premiumSkipReadyAt;
  bool _premiumHintReady = false;
  bool _premiumSkipReady = false;
  DateTime? _homeEmergencyUnlockActiveUntil;
  bool _homeEmergencyUnlockBusy = false;

  // Blink hint overlay
  String? _hintFromSquare;
  bool _hintBlinkOn = false;
  Timer? _hintBlinkTimer;

  // Tabs
  late int _tab; // 0 Home, 1 Puzzle, 2 Settings

  // Icons cache
  Map<String, Uint8List> _iconsByPkg = {};
  Map<String, String> _iconBase64ByPkg = {};
  Future<IconFileCache?>? _iconFileCacheFuture;

  Future<IconFileCache?> _iconFileCache() =>
      _iconFileCacheFuture ??= _appLock.getIconCacheDir().then(
            (dir) => dir == null ? null : IconFileCache(Directory(dir)),
          );
  Future<void>? _lockedIconCacheLoadFuture;
  bool _lockedIconPrefetchScheduled = false;
  bool _lockedIconPrefetchInFlight = false;
  List<Map<String, dynamic>>? _launchableAppsCache;
  DateTime? _launchableAppsCacheAt;
  Future<List<Map<String, dynamic>>>? _launchableAppsLoadFuture;
  bool _launchableAppsPrefetchScheduled = false;

  // =========================
  // ✅ NEW: local queues per difficulty
  // =========================
  // =========================
  // Lifecycle
  // =========================
  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 2).toInt();
    _logScreenViewedForTab(_tab);
    _lockState = LockStateController(_prefsFuture);
    _statsRepository = StatsRepository(_prefsFuture);
    _puzzleQueue = widget.puzzleQueue ??
        PuzzleQueueService(
          _prefsFuture,
          difficultyOptions: _difficultyOptions,
        );
    _premiumAccess = widget.premiumAccess ?? PremiumAccessService(_prefsFuture);
    _emergencyUnlock = EmergencyUnlockService(
      _prefsFuture,
      isPremium: () => _isPremium,
      useAndroidQuota:
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
    );
    _appLock = createAppLockService();
    _practiceInterstitial = PracticeInterstitial(_prefsFuture,
        allowed: () =>
            mounted &&
            _premiumStatusReady &&
            !_adFree &&
            AdConsentService.instance.canRequestAds);
    AdConsentService.instance.addListener(_onAdConsentChanged);
    _premiumAccess.addListener(_onPremiumStateChanged);
    _emergencyUnlock.addListener(_onEmergencyUnlockStateChanged);
    WidgetsBinding.instance.addObserver(this);

    _boardController.addListener(_onBoardChanged);

    _init();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_premiumStatusReady && !_adFree) _preloadRewardedAd();
      _scheduleLaunchableAppsPrefetch(reason: "startup");
    });

    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      _queueExpirySync();
      if ((_ticker?.tick ?? 0) % 30 == 0) {
        // A failed background refresh just keeps the last known count.
        unawaited(_emergencyUnlock
            .refreshUsage()
            .catchError((Object _, StackTrace __) {}));
      }
      if (_shouldRebuildForTicker()) {
        setState(() {});
      }
    });
  }

  Future<void> _init() async {
    await _loadPrefs();
    if (!mounted) return;
    await _refreshPremiumAndEmergencyState();
    if (!mounted) return;

    await _loadQueuesFromPrefs(); // ✅ load stored queues
    if (!mounted) return;
    debugPrint("[puzzle][first-load] started; reason=init");
    final puzzleLoad = _showNextPuzzleForCurrentDifficulty(
      reason: "init",
    ).then((_) {
      debugPrint("[puzzle][first-load] completed; reason=init");
    }).catchError((Object error, StackTrace stackTrace) {
      debugPrint(
        "[puzzle][first-load] completed with error; reason=init error=$error",
      );
      if (mounted) _snack("Puzzle load failed.");
    });
    try {
      await _ensureAppLockReadyIfNeeded();
    } catch (_) {
      _snack("Couldn't start app blocking. Check permissions and try again.");
    }
    await _openPuzzleFromOverlayRequestIfNeeded();
    await _maybeShowFirstLaunchOnboarding();

    // ✅ Show a puzzle instantly if queue has one, otherwise cached, otherwise network.
    await puzzleLoad;
    _scheduleDeferredLockedIconPrefetch();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _practiceInterstitial.dispose();
    _ticker?.cancel();
    _autoCheckTimer?.cancel();
    _checkTimeout?.cancel();
    _hintBlinkTimer?.cancel();
    _resetPremiumPuzzleActionState(notify: false);
    _disposeRewardedAd();
    _cancelRewardedRetryTimer();
    AdConsentService.instance.removeListener(_onAdConsentChanged);
    _premiumAccess.removeListener(_onPremiumStateChanged);
    _emergencyUnlock.removeListener(_onEmergencyUnlockStateChanged);
    _premiumAccess.dispose();
    _emergencyUnlock.dispose();
    _boardController.removeListener(_onBoardChanged);
    _boardController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final waiter = _resumeWaiter;
      _resumeWaiter = null;
      if (waiter != null && !waiter.isCompleted) waiter.complete();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        _queueExpirySync();
      }
      unawaited(
        _refreshPremiumAndEmergencyState()
            .then(
          (_) => _ensureAppLockReadyIfNeeded(),
        )
            .catchError((Object _, StackTrace __) {
          _snack(
              "Couldn't update app blocking. Check permissions and try again.");
        }),
      );
      unawaited(_openPuzzleFromOverlayRequestIfNeeded());
      _scheduleLaunchableAppsPrefetch(reason: "app_resumed");
    }
  }

  // =========================
  // Helpers
  // =========================
  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  bool _premiumStatusReady = false;
  bool get _isPremium => _premiumAccess.isPremium;
  // Lite has Premium features but keeps ads, so ad checks use this.
  bool get _adFree => _premiumAccess.isAdFree;
  // Everyone plays at their automatic level. A level picked by hand counts
  // only while Premium is active, and is kept for when Premium comes back.
  String get _effectiveDifficulty =>
      _levelService.difficultyFor(premium: _isPremium);

  Future<void> _refreshPremiumAndEmergencyState() async {
    await _premiumAccess.refreshPremiumStatus();
    if (!mounted) return;
    _premiumStatusReady = true;
    _practiceInterstitial.sync();
    await _premiumAccess.loadUnlockMinutes();
    await _emergencyUnlock.refreshUsage();
    if (mounted) setState(() {});
  }

  bool _lastPremiumState = false;
  bool _lastAdFreeState = false;
  int _lastPremiumValidUntilMs = 0;

  void _onPremiumStateChanged() {
    if (!mounted) return;
    _practiceInterstitial.sync();
    final validUntil = _premiumAccess.premiumValidUntilMs;
    if (_lastPremiumState == _isPremium && _lastAdFreeState == _adFree) {
      if (_lastPremiumValidUntilMs != validUntil) {
        _lastPremiumValidUntilMs = validUntil;
        _queueAppLockReconciliation();
      }
      return;
    }
    _lastPremiumValidUntilMs = validUntil;
    _lastPremiumState = _isPremium;
    _lastAdFreeState = _adFree;
    unawaited(_premiumAccess.loadUnlockMinutes());
    _resetPremiumPuzzleActionState(notify: false);
    if (_adFree) {
      _disposeRewardedAd();
    } else {
      _preloadRewardedAd();
    }
    setState(() {});
    _queueAppLockReconciliation();
  }

  void _onAdConsentChanged() {
    if (!mounted) return;
    _practiceInterstitial.sync();
    if (AdConsentService.instance.canRequestAds &&
        _premiumStatusReady &&
        !_adFree) {
      _preloadRewardedAd();
    } else {
      _disposeRewardedAd();
      _cancelRewardedRetryTimer();
    }
    setState(() {});
  }

  Future<void> _onAdPrivacyChoices() async {
    if (!await AdConsentService.instance.showPrivacyOptions()) {
      _snack("Couldn't open ad privacy choices. Please try again.");
    }
  }

  void _onEmergencyUnlockStateChanged() {
    if (!mounted) return;
    setState(() {});
    _queueAppLockReconciliation();
  }

  Future<void> _openPuzzleFromOverlayRequestIfNeeded() async {
    final openPuzzle = await _appLock.consumeOpenPuzzleRequest();
    final openPaywall = await _appLock.consumeOpenPaywallRequest();
    if (!mounted) return;
    if (openPaywall) {
      _openPremiumPaywall();
      return;
    }
    if (openPuzzle) _goPuzzle();
  }

  Future<void> _maybeShowFirstLaunchOnboarding() async {
    final prefs = await _prefsFuture;

    if (_hasAnyLockedSelection) {
      if (prefs.getBool(_kOnboardingComplete) != true) {
        await prefs.setBool(_kOnboardingComplete, true);
      }
      return;
    }

    if (prefs.getBool(_kOnboardingComplete) == true ||
        _onboardingDialogQueued) {
      return;
    }

    _onboardingDialogQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_showFirstLaunchOnboardingFlow());
    });
  }

  Future<void> _completeOnboarding() async {
    final prefs = await _prefsFuture;
    await prefs.setBool(_kOnboardingComplete, true);
  }

  Future<void> _saveOnboardingAnswer(String key, String answer) async {
    final prefs = await _prefsFuture;
    final raw = prefs.getString(_kOnboardingAnswers);
    final answers = <String, String>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            answers[entry.key.toString()] = entry.value.toString();
          }
        }
      } catch (_) {}
    }

    answers[key] = answer;
    await prefs.setString(_kOnboardingAnswers, jsonEncode(answers));

    if (key == "level") {
      // The first puzzles start from this answer (placement).
      await _levelService.startPlacement(answer);
    }

    if (key == "level" ||
        key == "source" ||
        key == "distraction" ||
        key == "goal" ||
        key == "strictness") {
      // The "Other" text box saves on every keystroke; log the answer only
      // when its label changes, not once per letter.
      final label = answer.startsWith("Other") ? "Other" : answer;
      if (_loggedOnboardingAnswers[key] != label) {
        _loggedOnboardingAnswers[key] = label;
        AppAnalytics.onboardingAnswer(question: key, answer: answer);
      }
    }
  }

  final Map<String, String> _loggedOnboardingAnswers = {};
  Completer<void>? _resumeWaiter;

  /// Completes the next time the app comes back to the foreground.
  Future<void> _waitForAppResume({
    Duration timeout = const Duration(minutes: 10),
  }) {
    final waiter = _resumeWaiter ??= Completer<void>();
    return waiter.future.timeout(timeout, onTimeout: () {});
  }

  Future<NativeAppSelectionResult?> _refreshAppLockSelectionSummary({
    bool notify = true,
  }) async {
    final summary = await _appLock.getSelectionSummary();
    if (!mounted) return summary;
    if (summary == null && _appLock.usesNativeAppPicker) {
      // A failed read on iOS isn't "no apps chosen"; keep what we last knew.
      return null;
    }

    if (_sameSelectionSummary(_appLockSelectionSummary, summary)) {
      return summary;
    }

    _appLockSelectionSummary = summary;
    if (notify) {
      setState(() {});
    }
    return summary;
  }

  bool _sameSelectionSummary(
    NativeAppSelectionResult? a,
    NativeAppSelectionResult? b,
  ) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return a == null && b == null;
    return a.applicationCount == b.applicationCount &&
        a.categoryCount == b.categoryCount &&
        a.webDomainCount == b.webDomainCount &&
        a.includeEntireCategory == b.includeEntireCategory;
  }

  Future<void> _showFirstLaunchOnboardingFlow() async {
    if (!mounted) return;

    if (_hasAnyLockedSelection) {
      await _completeOnboarding();
      return;
    }

    AppAnalytics.onboardingScreenViewed();
    AppAnalytics.onboardingStarted();
    final chooseApps = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => OnboardingFlow(
          onAnswerSelected: _saveOnboardingAnswer,
          onPermissionContinue: _runOnboardingPermissionSetup,
          onPageViewed: (index, name) =>
              AppAnalytics.onboardingPageViewed(index: index, page: name),
        ),
      ),
    );

    if (!mounted || chooseApps != true) return;

    AppAnalytics.onboardingChooseAppsButtonTapped();
    await _completeOnboarding();
    AppAnalytics.onboardingCompleted();
    if (!mounted) return;
    await _openAppPicker(requireSolved: false);
  }

  Future<void> _runOnboardingPermissionSetup() async {
    if (!_appLock.isSupported) {
      _snack(_appLock.unsupportedMessage);
      return;
    }

    final permissionStatus = await _appLock.checkPermissions(
      requiresOverlay: false,
    );
    final permissionName =
        _appLock.usesNativeAppPicker ? "screen_time" : "usage_access";
    AppAnalytics.onboardingPermissionState(
      permission: permissionName,
      stage: "before",
      granted: permissionStatus.isReady,
    );

    Future<void> logAfter() async {
      final after = await _appLock.checkPermissions(requiresOverlay: false);
      AppAnalytics.onboardingPermissionState(
        permission: permissionName,
        stage: "after",
        granted: after.isReady,
      );
    }

    switch (permissionStatus.issue) {
      case AppLockPermissionIssue.usageAccessRequired:
        final resumed = _waitForAppResume();
        await _appLock.openUsageAccessSettings();
        // Check again when the user comes back from Settings. If Settings
        // never opened, don't leave onboarding waiting.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        if (WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed &&
            _resumeWaiter != null) {
          _resumeWaiter = null;
        } else {
          await resumed;
        }
        if (!mounted) return;
        await logAfter();
        break;
      case AppLockPermissionIssue.screenTimeAuthorizationRequired:
        await _appLock.requestInitialPermissionSetup();
        if (!mounted) return;
        await logAfter();
        break;
      case AppLockPermissionIssue.unsupported:
        _snack(_appLock.unsupportedMessage);
        break;
      case AppLockPermissionIssue.overlayPermissionRequired:
      case AppLockPermissionIssue.none:
        break;
    }
  }

  bool get _isUnlocked => _lockState.isUnlocked;

  Duration get _unlockRemaining => _lockState.unlockRemaining;

  String _tickerUiSnapshot() {
    final parts = <String>["tab:$_tab"];

    final unlockCountdownVisible =
        (_tab == 0 || _tab == 2) && !_lockEnabled && !_indefiniteUnlock;
    if (unlockCountdownVisible) {
      parts.add("unlock:${_unlockRemaining.inSeconds}");
    }

    final premiumPuzzleActionCountdownVisible =
        _tab == 1 && _isPremium && _puzzle != null && !_solved;
    if (premiumPuzzleActionCountdownVisible) {
      if (_premiumPuzzleActionWaiting(_RewardedPuzzleAction.hint)) {
        parts.add(
          "premium_hint:${_premiumPuzzleActionRemaining(_RewardedPuzzleAction.hint).inSeconds}",
        );
      }
      if (_premiumPuzzleActionWaiting(_RewardedPuzzleAction.skip)) {
        parts.add(
          "premium_skip:${_premiumPuzzleActionRemaining(_RewardedPuzzleAction.skip).inSeconds}",
        );
      }
    }

    final emergencyRemaining = _homeEmergencyUnlockActiveRemaining;
    if (emergencyRemaining > Duration.zero) {
      parts.add("emergency:${emergencyRemaining.inSeconds}");
    }

    return parts.join("|");
  }

  bool _shouldRebuildForTicker() {
    final snapshot = _tickerUiSnapshot();
    if (snapshot == _lastTickerUiSnapshot) return false;
    _lastTickerUiSnapshot = snapshot;
    return true;
  }

  void _queueExpirySync() {
    if (_syncExpiryInFlight) return;
    _syncExpiryInFlight = true;
    unawaited(
      _syncExpiry().catchError((Object error, StackTrace stackTrace) {
        if (mounted) {
          _snack("Couldn't update lock state. Please try again.");
        }
      }).whenComplete(() => _syncExpiryInFlight = false),
    );
  }

  void _debugUnlock(String message) {
    if (kDebugMode) debugPrint("[unlock] $message");
  }

  bool get _isBlackToMove => _isBlackToMoveFromFen(_positionFen);

  bool get _canUnlockApps => _unlockAvailable || _solved;

  String get _sideToMoveLabel {
    if (_loadingPuzzle && _canUnlockApps) return "Loading next puzzle…";
    if (_solved) return "Puzzle solved";
    return _isBlackToMove ? "Black to move" : "White to move";
  }

  bool _isBlackToMoveFromFen(String fen) {
    final parts = fen.split(" ");
    return parts.length >= 2 && parts[1] == "b";
  }

  double get _accuracyPct => _statsSnapshot.accuracyPct;

  StatsSnapshot get _statsSnapshot => StatsSnapshot(
        solved: _statSolved,
        bestRating: _statBestRating,
        firstTry: _statFirstTry,
        skipped: _statSkipped,
      );

  // compare only first 4 fields of FEN (stable across libs)
  String _fenKey4(String fen) {
    final parts = fen.split(' ');
    if (parts.length < 4) return fen.trim();
    return parts.take(4).join(' ');
  }

  // =========================
  // Launchable apps + icons
  // =========================
  bool get _shouldCacheLaunchableApps =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      _appLock.isSupported &&
      !_appLock.usesNativeAppPicker;

  Future<List<Map<String, dynamic>>> _getLaunchableAppsRaw() {
    return _getLaunchableAppsCached(reason: "picker_open");
  }

  bool get _hasFreshLaunchableAppsCache {
    final cachedAt = _launchableAppsCacheAt;
    return _launchableAppsCache != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _kLaunchableAppsCacheTtl;
  }

  Future<List<Map<String, dynamic>>> _getLaunchableAppsCached({
    required String reason,
    bool forceRefresh = false,
  }) async {
    if (!_shouldCacheLaunchableApps) {
      return _appLock.getLockableApps();
    }

    final cached = _launchableAppsCache;
    if (!forceRefresh && cached != null) {
      final fresh = _hasFreshLaunchableAppsCache;
      _debugAppList(
        "cache ${fresh ? "hit" : "stale_hit"}; "
        "reason=$reason count=${cached.length}",
      );
      if (!fresh) {
        _scheduleLaunchableAppsPrefetch(reason: "stale_$reason");
      }
      return _copyLaunchableApps(cached);
    }

    final inFlight = _launchableAppsLoadFuture;
    if (inFlight != null) {
      _debugAppList("join in-flight request; reason=$reason");
      final apps = await inFlight;
      return _copyLaunchableApps(apps);
    }

    final stopwatch = Stopwatch()..start();
    _debugAppList(
      "cache miss; reason=$reason forceRefresh=$forceRefresh",
    );

    final future = _loadLaunchableAppsFromPlatform(reason: reason);
    _launchableAppsLoadFuture = future;
    try {
      final apps = await future;
      _launchableAppsCache = _copyLaunchableApps(apps);
      _launchableAppsCacheAt = DateTime.now();
      _debugAppList(
        "cache stored; reason=$reason count=${apps.length} "
        "durationMs=${stopwatch.elapsedMilliseconds}",
      );
      return _copyLaunchableApps(apps);
    } finally {
      if (identical(_launchableAppsLoadFuture, future)) {
        _launchableAppsLoadFuture = null;
      }
    }
  }

  Future<List<Map<String, dynamic>>> _loadLaunchableAppsFromPlatform({
    required String reason,
  }) async {
    final stopwatch = Stopwatch()..start();
    _debugAppList("platform request start; reason=$reason");
    final apps = await _appLock.getLockableApps();
    _debugAppList(
      "platform request end; reason=$reason count=${apps.length} "
      "durationMs=${stopwatch.elapsedMilliseconds}",
    );
    return apps;
  }

  void _scheduleLaunchableAppsPrefetch({required String reason}) {
    if (!_shouldCacheLaunchableApps ||
        _launchableAppsPrefetchScheduled ||
        _launchableAppsLoadFuture != null ||
        _hasFreshLaunchableAppsCache) {
      return;
    }

    _launchableAppsPrefetchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _launchableAppsPrefetchScheduled = false;
      if (!mounted || !_shouldCacheLaunchableApps) return;
      unawaited(
        _getLaunchableAppsCached(
          reason: "prefetch_$reason",
          forceRefresh: true,
        ).catchError((Object error, StackTrace stackTrace) {
          _debugAppList("prefetch failed; reason=$reason error=$error");
          return <Map<String, dynamic>>[];
        }),
      );
    });
  }

  List<Map<String, dynamic>> _copyLaunchableApps(
    List<Map<String, dynamic>> apps,
  ) {
    return [
      for (final app in apps) Map<String, dynamic>.from(app),
    ];
  }

  void _debugAppList(String message) {
    if (!kDebugMode) return;
    debugPrint("[app-list] $message");
  }

  Future<List<Map<String, dynamic>>> _getLockedAppIconsRaw(
    Set<String> packages,
  ) =>
      _appLock.getLockableAppIcons(packages);

  Future<Set<String>> _sanitizeLockedPackages(Set<String> packages) async {
    return _appLock.sanitizeLockedAppIds(packages);
  }

  Future<void> _removeOwnPackageFromLockedAppsIfPresent() async {
    final sanitized = await _sanitizeLockedPackages(_lockedPackages);
    if (setEquals(sanitized, _lockedPackages)) return;

    _lockedPackages = sanitized;
    await _saveLockedPackages();
  }

  void _scheduleDeferredLockedIconPrefetch() {
    if (_lockedPackages.isEmpty ||
        _lockedIconPrefetchScheduled ||
        _lockedIconPrefetchInFlight) {
      return;
    }

    _lockedIconPrefetchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _lockedIconPrefetchScheduled = false;
      if (!mounted) return;
      unawaited(_prefetchLockedAppIcons());
    });
  }

  Future<void> _prefetchLockedAppIcons() async {
    if (_lockedIconPrefetchInFlight || _lockedPackages.isEmpty) return;
    _lockedIconPrefetchInFlight = true;

    try {
      final cacheLoad = _lockedIconCacheLoadFuture;
      if (cacheLoad != null) {
        await cacheLoad.catchError((_) {});
      }
      if (!mounted) return;

      final lockedPackages = {..._lockedPackages};
      final missingPackages =
          lockedPackages.where((pkg) => !_iconsByPkg.containsKey(pkg)).toSet();
      if (missingPackages.isEmpty) return;

      final list = await _getLockedAppIconsRaw(missingPackages);
      final map = <String, Uint8List>{};
      final base64ByPkg = <String, String>{};

      for (final m in list) {
        final pkg = (m["packageName"] ?? "").toString();
        if (!missingPackages.contains(pkg)) continue;
        final b64 = (m["iconPngBase64"] ?? "").toString();
        if (pkg.isEmpty || b64.isEmpty) continue;
        final bytes = decodeIconPngBase64(b64);
        if (bytes == null) continue;
        map[pkg] = bytes;
        base64ByPkg[pkg] = b64;
      }

      if (!mounted) return;
      if (map.isNotEmpty) {
        _iconBase64ByPkg = {..._iconBase64ByPkg, ...base64ByPkg};
        setState(() => _iconsByPkg = {..._iconsByPkg, ...map});
        unawaited(_persistLockedAppIconCache(lockedPackages));
      }
    } catch (_) {
      // ignore
    } finally {
      _lockedIconPrefetchInFlight = false;
    }
  }

  void _restoreCachedLockedAppIconsInBackground() {
    if (_lockedIconCacheLoadFuture != null) return;
    _lockedIconCacheLoadFuture = _restoreCachedLockedAppIcons();
    unawaited(_lockedIconCacheLoadFuture!.catchError((_) {}));
  }

  Future<void> _restoreCachedLockedAppIcons() async {
    final fileCache = await _iconFileCache();
    if (fileCache != null) {
      await _migrateLockedAppIconPrefsToFiles(fileCache);
      final lockedPackages = {..._lockedPackages};
      if (lockedPackages.isEmpty) return;
      final restored = await fileCache.read(lockedPackages);
      if (mounted && restored.isNotEmpty) {
        setState(() => _iconsByPkg = {..._iconsByPkg, ...restored});
      }
      return;
    }
    try {
      final prefs = await _prefsFuture;
      final raw = prefs.getString(_kLockedAppIconCache);
      if (raw == null || raw.trim().isEmpty) return;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      final lockedPackages = {..._lockedPackages};
      if (lockedPackages.isEmpty) return;

      final restoredBase64 = <String, String>{};
      final restoredIcons = <String, Uint8List>{};

      for (final entry in decoded.entries) {
        final pkg = entry.key.toString().trim();
        final b64 = entry.value?.toString().trim() ?? "";
        if (pkg.isEmpty || b64.isEmpty) continue;

        final bytes = decodeIconPngBase64(b64);
        if (bytes == null) continue;

        restoredBase64[pkg] = b64;
        if (lockedPackages.contains(pkg)) {
          restoredIcons[pkg] = bytes;
        }
      }

      if (!mounted) return;
      _iconBase64ByPkg = restoredBase64;
      if (restoredIcons.isNotEmpty) {
        setState(() => _iconsByPkg = {..._iconsByPkg, ...restoredIcons});
      }
    } catch (_) {
      // ignore corrupt or old cache data; initials remain the fallback.
    }
  }

  /// One-time move of the old base64 prefs cache into icon files.
  Future<void> _migrateLockedAppIconPrefsToFiles(IconFileCache cache) async {
    try {
      final prefs = await _prefsFuture;
      final raw = prefs.getString(_kLockedAppIconCache);
      if (raw == null) return;
      final icons = <String, Uint8List>{};
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final pkg = entry.key.toString().trim();
            final bytes =
                decodeIconPngBase64(entry.value?.toString().trim() ?? "");
            if (pkg.isNotEmpty && bytes != null) icons[pkg] = bytes;
          }
        }
      } catch (_) {}
      await cache.write(icons);
      await prefs.remove(_kLockedAppIconCache);
    } catch (_) {}
  }

  Future<void> _persistLockedAppIconCache(Set<String> lockedPackages) async {
    final fileCache = await _iconFileCache();
    if (fileCache != null) {
      final icons = <String, Uint8List>{
        for (final entry in _iconsByPkg.entries)
          if (lockedPackages.contains(entry.key)) entry.key: entry.value,
      };
      await fileCache.write(icons);
      await fileCache.retainOnly(lockedPackages);
      return;
    }
    try {
      final cache = <String, String>{
        for (final entry in _iconBase64ByPkg.entries)
          if (lockedPackages.contains(entry.key) &&
              entry.value.trim().isNotEmpty)
            entry.key: entry.value,
      };

      final prefs = await _prefsFuture;
      if (cache.isEmpty) {
        await prefs.remove(_kLockedAppIconCache);
      } else {
        await prefs.setString(_kLockedAppIconCache, jsonEncode(cache));
      }
    } catch (_) {
      // Icon cache is best-effort only.
    }
  }

  void _retainLockedAppIcons(Set<String> lockedPackages) {
    _iconsByPkg = {
      for (final entry in _iconsByPkg.entries)
        if (lockedPackages.contains(entry.key)) entry.key: entry.value,
    };
    _iconBase64ByPkg.removeWhere((pkg, _) => !lockedPackages.contains(pkg));
  }

  // =========================
  // Prefs
  // =========================
  Future<void> _loadPrefs() async {
    await _lockState.load();
    await _removeOwnPackageFromLockedAppsIfPresent();
    _restoreCachedLockedAppIconsInBackground();
    final prefs = await _prefsFuture;

    // Before levels moved on their own, Premium players picked one by hand.
    // Keep that pick.
    await _levelService.load(legacyDifficulty: prefs.getString(_kDifficulty));

    final solvedUntil = prefs.getInt(_kSolvedUnlockUntilMs) ?? 0;
    if (solvedUntil > DateTime.now().millisecondsSinceEpoch) {
      _unlockAvailable = true;
    } else if (solvedUntil != 0) {
      unawaited(prefs.remove(_kSolvedUnlockUntilMs));
    }

    final stats = await _statsRepository.load();
    _statSolved = stats.solved;
    _statBestRating = stats.bestRating;
    _statFirstTry = stats.firstTry;
    _statSkipped = stats.skipped;
    _puzzleResults = await _statsRepository.loadResults();

    if (mounted) setState(() {});
  }

  Future<void> _saveUnlockState() => _lockState.saveUnlockState();

  Future<void> _saveLockedPackages() => _lockState.saveLockedPackages();

  Future<void> _saveLockEnabledPersist() => _lockState.saveLockEnabled();

  Future<void> _saveStats() async {
    await _statsRepository.save(_statsSnapshot);
    await _statsRepository.saveResults(_puzzleResults);
  }

  // =========================
  // Puzzle queue
  // =========================
  Future<void> _loadQueuesFromPrefs() => _puzzleQueue.loadFromPrefs();

  // =========================
  // Get next puzzle (queue -> cached -> network)
  // =========================
  int _puzzleLoadGeneration = 0;

  Future<ChessPuzzle?> _nextPuzzleFor(String diff) async {
    if (diff != LevelService.beginner) return _puzzleQueue.nextPuzzle(diff);
    final minRating = _levelService.beginnerMinRating;
    final next = await _puzzleQueue.nextBeginnerPuzzle(minRating: minRating);
    if (next != null) return next;
    if (await _puzzleQueue.beginnerPuzzlesLeft(minRating: minRating) == 0) {
      // Used every Beginner puzzle at this rating: move up for good.
      await _levelService.beginnerPoolExhausted();
      AppAnalytics.puzzleLevelChanged(
        level: _levelService.level,
        reason: "beginner_list_used",
      );
      return _puzzleQueue.nextPuzzle("easiest");
    }
    if (!_puzzleQueue.lichessUnreachable) {
      // Lichess answered but had no usable Beginner puzzle right now.
      return _puzzleQueue.nextPuzzle("easiest");
    }
    // Lichess can't be reached and nothing is stored: use a built-in
    // Beginner puzzle so the user can still unlock their apps.
    final offline = await _puzzleQueue.offlinePuzzle(
      LevelService.beginner,
      minRating: minRating,
    );
    return offline ?? _puzzleQueue.nextPuzzle("easiest");
  }

  Future<void> _showNextPuzzleForCurrentDifficulty(
      {required String reason}) async {
    if (!mounted) return;
    final generation = ++_puzzleLoadGeneration;
    final diff = _effectiveDifficulty;
    final isExtraPuzzle = _extraPuzzleMode || reason == "extra";
    final hadPuzzleAlready = _puzzle != null;

    _clearHintHighlight(notify: false);
    setState(() {
      _loadingPuzzle = true;
      _loadError = null;
    });

    ChessPuzzle? next;
    try {
      next = await _nextPuzzleFor(diff);
    } catch (_) {
      // Follow the normal retry UI path, including clearing the loading state.
    }
    if (!mounted || generation != _puzzleLoadGeneration) return;
    if (diff != _effectiveDifficulty) {
      await _showNextPuzzleForCurrentDifficulty(reason: "difficulty_changed");
      return;
    }

    if (next != null) {
      _loadPuzzle(next, isNewPuzzle: true);
      if (isExtraPuzzle) {
        AppCrashlytics.logPuzzleStarted(
          puzzleType: "practice_puzzle",
          difficulty: diff,
        );
        AppAnalytics.practicePuzzleStarted(
          difficulty: diff,
        );
      } else {
        AppCrashlytics.logPuzzleStarted(
          puzzleType: "locked_app_puzzle",
          difficulty: diff,
        );
        AppAnalytics.lockedAppPuzzleStarted(
          difficulty: diff,
        );
      }
      setState(() {
        _loadingPuzzle = false;
        _loadError = null;
      });
      return;
    }

    setState(() {
      _loadingPuzzle = false;
      _loadError = "Couldn't load a new puzzle. Check your internet "
          "connection and try again. Need an app right now? Use emergency "
          "unlock on Home.";

      // Never leave an already-solved puzzle up as if it were a new one.
      if (!hadPuzzleAlready || _solved) {
        _puzzle = null;
        _engine = null;
        _solved = false;
        _progressIndex = 0;
        _positionFen = startingFen;
        _setBoardFen(_positionFen);
      }
    });

    _snack("Puzzle load failed.");
  }

  // =========================
  // Platform app locking
  // =========================
  Future<void> _syncAppLockStateToNative() async {
    await _appLock.syncLockState(
      AppLockStateSnapshot(
        lockedAppIds: await _sanitizeLockedPackages(_lockedPackages),
        lockEnabled: _lockEnabled,
        indefiniteUnlock: _indefiniteUnlock,
        unlockUntilMs: _unlockedUntil?.millisecondsSinceEpoch ?? 0,
        manualLockPause: _manualLockPause,
        premiumActive: _isPremium,
        premiumValidUntilMs: _premiumAccess.premiumValidUntilMs,
        emergencyUnlockDayKey: _emergencyUnlock.dayKey,
        emergencyUnlockCount: _emergencyUnlock.usedToday,
        emergencyUnlockDailyLimit: _emergencyUnlock.dailyLimit,
      ),
    );
  }

  void _queueAppLockReconciliation() {
    unawaited(
        _ensureAppLockReadyIfNeeded().catchError((Object _, StackTrace __) {
      _snack("Couldn't update app blocking. Check permissions and try again.");
    }));
  }

  int _lockStateRevision = 0;
  bool _watcherStartFailed = false;
  AppLockPermissionIssue? _blockingPausedIssue;
  Future<void> _nativeLockTail = Future<void>.value();

  Future<void> _startAppLockEnforcement() async {
    try {
      await _appLock.startEnforcement();
      _setBlockingPausedIssue(null);
      if (mounted && _watcherStartFailed) {
        setState(() => _watcherStartFailed = false);
      }
    } on PlatformException catch (error) {
      if (mounted && error.code == 'watcherUnavailable') {
        setState(() => _watcherStartFailed = true);
      }
      rethrow;
    }
  }

  Future<void> _stopAppLockEnforcement() async {
    await _appLock.stopEnforcement();
    if (mounted && _watcherStartFailed) {
      setState(() => _watcherStartFailed = false);
    }
  }

  void _setBlockingPausedIssue(AppLockPermissionIssue? issue) {
    if (!mounted || _blockingPausedIssue == issue) return;
    setState(() => _blockingPausedIssue = issue);
  }

  Future<void> _fixBlockingPausedIssue() async {
    switch (_blockingPausedIssue) {
      case AppLockPermissionIssue.usageAccessRequired:
        await _appLock.openUsageAccessSettings();
        break;
      case AppLockPermissionIssue.overlayPermissionRequired:
        await _appLock.openOverlaySettings();
        break;
      case AppLockPermissionIssue.screenTimeAuthorizationRequired:
        await _appLock.requestInitialPermissionSetup();
        _queueAppLockReconciliation();
        break;
      case AppLockPermissionIssue.none:
      case AppLockPermissionIssue.unsupported:
      case null:
        break;
    }
  }

  Future<void> _serializeNativeLock(Future<void> Function() operation) {
    final next = _nativeLockTail.then((_) async {
      if (mounted) await operation();
    });
    _nativeLockTail = next.catchError((Object _, StackTrace __) {});
    return next;
  }

  Future<void> _ensureAppLockReadyIfNeeded() =>
      _serializeNativeLock(_reconcileAppLockState);

  Future<void> _reconcileAppLockState() async {
    final revision = _lockStateRevision;
    bool isCurrent() => mounted && revision == _lockStateRevision;
    await _syncAppLockStateToNative();
    if (!isCurrent()) return;

    final selectionSummary = await _refreshAppLockSelectionSummary();
    if (!isCurrent()) return;
    if (_appLock.usesNativeAppPicker && selectionSummary == null) {
      // iOS couldn't read the Screen Time selection right now. That says
      // nothing about whether apps are chosen, so leave the shields as they
      // are instead of clearing them; the next check will try again.
      return;
    }
    final hasConfiguredLocks = selectionSummary?.hasSelection ??
        await _appLock.hasConfiguredLocks(_lockedPackages);

    if (!isCurrent()) return;
    if (!hasConfiguredLocks) {
      _setBlockingPausedIssue(null);
      await _stopAppLockEnforcement();
      return;
    }

    if (!_appLock.isSupported) {
      await _stopAppLockEnforcement();
      if (!_unsupportedAppLockMessageShown && mounted) {
        _unsupportedAppLockMessageShown = true;
        _snack(_appLock.unsupportedMessage);
      }
      return;
    }

    final permissionStatus = await _appLock.checkPermissions(
      requiresOverlay: _lockEnabled,
    );
    if (!mounted || !isCurrent()) return;

    _setBlockingPausedIssue(
      _lockEnabled && !permissionStatus.isReady ? permissionStatus.issue : null,
    );

    if (permissionStatus.issue == AppLockPermissionIssue.usageAccessRequired) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text("Enable Usage Access"),
          content: const Text(
            "ChessUnlock needs Usage Access to detect when a locked app is opened.\n\n"
            "Without it, app locking won’t work.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Not now"),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await _appLock.openUsageAccessSettings();
              },
              child: const Text("Open Settings"),
            ),
          ],
        ),
      );
      if (isCurrent()) await _stopAppLockEnforcement();
      return;
    }

    if (permissionStatus.issue ==
        AppLockPermissionIssue.overlayPermissionRequired) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text("Enable Display Over Other Apps"),
          content: const Text(
            "ChessUnlock needs permission to show the lock overlay above other apps.\n\n"
            "Open Settings → enable “Display over other apps” for ChessUnlock.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Not now"),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await _appLock.openOverlaySettings();
              },
              child: const Text("Open Settings"),
            ),
          ],
        ),
      );
      if (isCurrent()) await _stopAppLockEnforcement();
      return;
    }

    if (permissionStatus.issue ==
        AppLockPermissionIssue.screenTimeAuthorizationRequired) {
      _snack("Screen Time permission is required.");
      if (isCurrent()) await _stopAppLockEnforcement();
      return;
    }

    if (permissionStatus.issue == AppLockPermissionIssue.unsupported) {
      _snack(_appLock.unsupportedMessage);
      await _stopAppLockEnforcement();
      return;
    }

    final hasTimedUnlock = !_indefiniteUnlock && _unlockedUntil != null;
    final shouldRunWatcher =
        hasConfiguredLocks && (_lockEnabled || hasTimedUnlock);

    if (shouldRunWatcher) {
      await _appLock.requestNotificationPermissionIfNeeded();
      if (!isCurrent()) return;

      if (_lockEnabled) {
        await _startAppLockEnforcement();
      } else {
        if (!_appLock.usesNativeAppPicker) {
          await _startAppLockEnforcement();
        }
        if (isCurrent()) await _appLock.hideActiveBlocker();
      }
    } else {
      await _stopAppLockEnforcement();
    }
  }

  // =========================
  // Unlock state / expiry
  // =========================
  Future<bool> _syncLockStateToStorageAndWatcher({
    required bool includeUnlockState,
  }) async {
    try {
      if (includeUnlockState) {
        await _saveUnlockState();
      }
      await _saveLockEnabledPersist();
      if (!mounted) return false;
      await _ensureAppLockReadyIfNeeded();
      return true;
    } catch (_) {
      if (mounted) {
        _snack("Couldn't save lock state. Please try again.");
      }
      return false;
    }
  }

  void _queuePuzzleRefresh(String reason) {
    if (!mounted) return;
    unawaited(
      _showNextPuzzleForCurrentDifficulty(reason: reason).catchError(
        (Object error, StackTrace stackTrace) {
          if (mounted) _snack("Puzzle load failed.");
        },
      ),
    );
  }

  void _clearCurrentPuzzleForFreshLoad() {
    _autoCheckTimer?.cancel();
    _checkTimeout?.cancel();
    _clearHintHighlight(notify: false);
    _checkToken++;

    _puzzle = null;
    _engine = null;
    _progressIndex = 0;
    _solved = false;
    _isChecking = false;
    _pendingUserFen = null;
    _puzzleSolvedChoiceShown = false;
    _puzzleSolvedDialogShowing = false;
    _loadError = null;
    _resetPremiumPuzzleActionState(notify: false);

    _positionFen = startingFen;
    _setBoardFen(_positionFen);
  }

  /// After an unlock the user is leaving the puzzle, so don't use up a
  /// puzzle now; load one when they next open the Puzzle tab.
  void _loadPuzzleNowOrOnNextOpen(String reason) {
    if (_tab == 1) {
      _queuePuzzleRefresh(reason);
    } else {
      _prepareFreshPuzzleOnNextOpen();
    }
  }

  void _prepareFreshPuzzleOnNextOpen() {
    _needsFreshPuzzleOnNextOpen = true;
    if (_solved) {
      _clearCurrentPuzzleForFreshLoad();
      if (mounted) setState(() {});
    }
  }

  void _ensureFreshPuzzleWhenOpeningPuzzleTab() {
    if (!mounted || _loadingPuzzle || _puzzleSolvedDialogShowing) return;
    if (!_needsFreshPuzzleOnNextOpen && !_solved) return;

    if (_solved) {
      _clearCurrentPuzzleForFreshLoad();
      if (mounted) setState(() {});
    }

    _queuePuzzleRefresh(_extraPuzzleMode ? "extra" : "freshopen");
  }

  Future<void> _saveSolvedUnlockPending(bool pending) async {
    try {
      final prefs = await _prefsFuture;
      if (pending) {
        await prefs.setInt(
          _kSolvedUnlockUntilMs,
          DateTime.now().add(_solvedUnlockKeepFor).millisecondsSinceEpoch,
        );
      } else {
        await prefs.remove(_kSolvedUnlockUntilMs);
      }
    } catch (_) {
      // Best effort: losing this only means solving one more puzzle.
    }
  }

  void _resetSolvedUnlockFlow() {
    if (_unlockAvailable) unawaited(_saveSolvedUnlockPending(false));
    _unlockAvailable = false;
    _extraPuzzleMode = false;
    _puzzleSolvedChoiceShown = false;
    _puzzleSolvedDialogShowing = false;
  }

  Future<void> _syncExpiry() async {
    if (_indefiniteUnlock) {
      if (_lockEnabled) {
        _lockStateRevision++;
        _lockEnabled = false;
        if (mounted) setState(() {});
        await _syncLockStateToStorageAndWatcher(includeUnlockState: false);
      }
      return;
    }

    final until = _unlockedUntil;
    if (until != null && DateTime.now().isAfter(until)) {
      _debugUnlock(
        "real unlock expiry reached; expiryMs=${until.millisecondsSinceEpoch} "
        "nowMs=${DateTime.now().millisecondsSinceEpoch}",
      );
      final saved = await _relockNow(resetPuzzle: true);
      if (mounted && saved) {
        AppAnalytics.unlockExpired();
        _snack("Locked again. Solve to unlock apps.");
      }
      return;
    }

    final shouldBeLockOn = !_isUnlocked;
    if (_lockEnabled != shouldBeLockOn) {
      _lockStateRevision++;
      _lockEnabled = shouldBeLockOn;
      if (mounted) setState(() {});
      await _syncLockStateToStorageAndWatcher(includeUnlockState: false);
    }
  }

  Future<bool> _relockNow({required bool resetPuzzle}) async {
    final revision = ++_lockStateRevision;
    _manualLockPause = false;
    _indefiniteUnlock = false;
    _unlockedUntil = null;
    _lockEnabled = true;
    _resetSolvedUnlockFlow();
    if (mounted) setState(() {});

    final saved =
        await _syncLockStateToStorageAndWatcher(includeUnlockState: true);

    if (revision != _lockStateRevision) return false;
    if (saved) {
      try {
        await _serializeNativeLock(() async {
          if (revision == _lockStateRevision) await _appLock.relockNow();
        });
        if (revision != _lockStateRevision) return false;
        _debugUnlock("relock/apply shield completed from relockNow");
      } catch (error) {
        _debugUnlock(
          "relock/apply shield failed from relockNow; error=$error",
        );
        rethrow;
      }
    }

    if (resetPuzzle) {
      // Keep an unsolved puzzle that's already up; only fetch when needed.
      if (_puzzle == null || _solved) {
        if (_tab == 1) {
          _queuePuzzleRefresh("relock");
        } else {
          _prepareFreshPuzzleOnNextOpen();
        }
      }
    }
    if (mounted) setState(() {});
    return saved;
  }

  bool _unlockInFlight = false;
  bool _manualLockPause = false;

  Future<bool> _unlockForMinutes(int? minutes, {bool emergency = false}) async {
    if (_unlockInFlight) return false;
    _unlockInFlight = true;
    try {
      return await _performUnlockForMinutes(minutes, emergency: emergency);
    } finally {
      _emergencyUnlock.completeUse();
      _unlockInFlight = false;
    }
  }

  Future<bool> _performUnlockForMinutes(int? minutes,
      {required bool emergency}) async {
    await _premiumAccess.refreshPremiumStatus();
    if (!mounted) return false;
    if (minutes != null &&
        !(emergency
            ? minutes == _emergencyUnlock.unlockMinutes
            : _premiumAccess.canUnlockForMinutes(minutes))) {
      if (!emergency &&
          PremiumAccessService.unlockMinuteOptions.contains(minutes)) {
        await _openPremiumPaywall();
      } else {
        _snack("This unlock duration isn't available.");
      }
      return false;
    }
    if (emergency) {
      if (!await _syncLockStateToStorageAndWatcher(includeUnlockState: false)) {
        return false;
      }
      if (!await _emergencyUnlock.recordUseIfAvailable(refundable: true)) {
        _snack("Emergency unlock limit reached for today.");
        return false;
      }
    }
    final revision = ++_lockStateRevision;
    _manualLockPause = minutes == null;
    if (minutes == null) {
      _indefiniteUnlock = true;
      _unlockedUntil = null;
    } else {
      _indefiniteUnlock = false;
      _unlockedUntil = DateTime.now().add(Duration(minutes: minutes));
      _debugUnlock(
        "unlock duration selected; minutes=$minutes "
        "realExpiryMs=${_unlockedUntil!.millisecondsSinceEpoch}",
      );
    }

    _lockEnabled = false;
    if (mounted) setState(() {});

    final saved =
        await _syncLockStateToStorageAndWatcher(includeUnlockState: true);

    try {
      if (!saved) throw StateError("Couldn't save unlock state");
      await _serializeNativeLock(() async {
        if (revision != _lockStateRevision) {
          throw StateError("Unlock superseded");
        }
        await _appLock.unlockFor(
          minutes == null ? null : Duration(minutes: minutes),
          unlockUntilMs: _unlockedUntil?.millisecondsSinceEpoch,
        );
      });
      if (revision != _lockStateRevision) return false;
      if (minutes != null && !emergency) {
        await _premiumAccess.saveUnlockMinutes(minutes);
      }
    } catch (_) {
      if (revision == _lockStateRevision) {
        try {
          final relocked = await _relockNow(resetPuzzle: false);
          if (emergency && relocked) await _emergencyUnlock.refundFailedUse();
        } catch (_) {
          _snack("Couldn't restore app blocking. Check permissions.");
        }
      }
      _emergencyUnlock.completeUse();
      _snack("Couldn't start unlock. Please try again.");
      return false;
    }
    _emergencyUnlock.completeUse();

    _resetSolvedUnlockFlow();
    _loadPuzzleNowOrOnNextOpen("unlock");
    if (mounted) setState(() {});
    return saved;
  }

  /// Turns blocking off for [days] days. A notification stays up while it
  /// is off (Android: one that comes back if swiped; iPhone: reminders).
  Future<bool> _turnOffForDays(int days) async {
    if (_unlockInFlight) return false;
    _unlockInFlight = true;
    final revision = ++_lockStateRevision;
    final duration = Duration(days: days);
    try {
      _manualLockPause = true;
      _indefiniteUnlock = false;
      _unlockedUntil = DateTime.now().add(duration);
      _lockEnabled = false;
      if (mounted) setState(() {});

      if (!await _syncLockStateToStorageAndWatcher(includeUnlockState: true)) {
        throw StateError("Couldn't save unlock state");
      }
      await _serializeNativeLock(() async {
        if (revision != _lockStateRevision) {
          throw StateError("Unlock superseded");
        }
        await _appLock.unlockFor(duration,
            unlockUntilMs: _unlockedUntil?.millisecondsSinceEpoch);
      });
      if (revision != _lockStateRevision) return false;
      _resetSolvedUnlockFlow();
      _loadPuzzleNowOrOnNextOpen("turn_off_${days}d");
      if (mounted) setState(() {});
      return true;
    } catch (_) {
      if (revision == _lockStateRevision) {
        try {
          await _relockNow(resetPuzzle: false);
        } catch (_) {
          _snack("Couldn't restore app blocking. Check permissions.");
        }
      }
      _snack("Couldn't pause locking. Please try again.");
      return false;
    } finally {
      _unlockInFlight = false;
    }
  }

  // =========================
  // Board / logic
  // =========================
  void _loadPuzzle(ChessPuzzle puzzle, {required bool isNewPuzzle}) {
    _autoCheckTimer?.cancel();
    _checkTimeout?.cancel();
    _clearHintHighlight(notify: false);
    _checkToken++;

    final engine = ch.Chess.fromFEN(puzzle.fen);

    _puzzle = puzzle;
    _engine = engine;
    _progressIndex = 0;
    _solved = false;
    _isChecking = false;
    _waitingForOpponent = false;
    _lastMoveSquares = const [];
    _replyAnimation = null;
    _pendingUserFen = null;

    _positionFen = engine.fen;
    _setBoardFen(_positionFen);

    _userPlaysBlack = _isBlackToMoveFromFen(puzzle.fen);
    _resetPremiumPuzzleActionState(notify: false);

    if (isNewPuzzle) {
      _attemptsThisPuzzle = 0;
      _hintUsedThisPuzzle = false;
      _puzzleSolvedChoiceShown = false;
      _puzzleSolvedDialogShowing = false;
      _needsFreshPuzzleOnNextOpen = false;
    }

    if (!_adFree) _preloadRewardedAd();

    setState(() {});
  }

  static List<String> _uciSquares(String uci) =>
      uci.length >= 4 ? [uci.substring(0, 2), uci.substring(2, 4)] : const [];

  void _setBoardFen(String fen) {
    _suppressBoardListener = true;
    _boardController.loadGameFromFEN(fen);
    Future.microtask(() => _suppressBoardListener = false);
  }

  void _onBoardChanged() {
    if (!mounted) return;
    if (_suppressBoardListener) return;
    if (_puzzle == null || _solved || _isChecking) return;
    if (!_canUserMove) return;

    final currentFen = _boardController.fen;
    if (currentFen == _positionFen) return;

    _clearHintHighlight(notify: false);
    _pendingUserFen = currentFen;
    _startChecking();
    _scheduleAutoCheck();
  }

  bool get _canUserMove =>
      _puzzle != null && !_solved && !_isChecking && (_progressIndex % 2 == 0);

  void _startChecking() {
    _checkTimeout?.cancel();
    _checkToken++;
    final token = _checkToken;

    setState(() => _isChecking = true);

    _checkTimeout = Timer(const Duration(seconds: 2), () {
      if (!mounted || token != _checkToken) return;
      _isChecking = false;
      _pendingUserFen = null;
      _setBoardFen(_positionFen);
      setState(() {});
      _snack("Check timed out.");
    });
  }

  void _stopChecking() {
    _checkTimeout?.cancel();
    if (!mounted) return;
    setState(() => _isChecking = false);
  }

  void _scheduleAutoCheck() {
    _autoCheckTimer?.cancel();
    _autoCheckTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _confirmUserMoveAgainstSolution();
    });
  }

  void _confirmUserMoveAgainstSolution() {
    final puzzle = _puzzle;
    final engine = _engine;
    if (puzzle == null || engine == null || _solved) {
      _stopChecking();
      return;
    }

    final pendingFen = _pendingUserFen;
    if (pendingFen == null) {
      _stopChecking();
      return;
    }

    if (!(_progressIndex % 2 == 0)) {
      _stopChecking();
      _pendingUserFen = null;
      _setBoardFen(_positionFen);
      return;
    }

    if (_progressIndex >= puzzle.solutionUci.length) {
      _markPuzzleSolved(puzzle, recordStats: false);
      _stopChecking();
      setState(() {});
      _handlePuzzleSolved();
      return;
    }

    final test = ch.Chess.fromFEN(engine.fen);
    final expectedUci = puzzle.solutionUci[_progressIndex];

    if (!_applyUci(test, expectedUci)) {
      _stopChecking();
      _snack("Internal error. New puzzle.");
      _queuePuzzleRefresh("internalerror");
      return;
    }

    if (_fenKey4(pendingFen) != _fenKey4(test.fen)) {
      // Any move that delivers checkmate solves the puzzle, even if it isn't
      // the stored solution move.
      final mated = checkmatingMoveResult(engine.fen, pendingFen);
      if (mated != null) {
        _engine = mated;
        _progressIndex = puzzle.solutionUci.length;
        _positionFen = mated.fen;
        _pendingUserFen = null;
        final mate = mated.history.isEmpty ? null : mated.history.last.move;
        _lastMoveSquares = mate == null
            ? const []
            : [mate.fromAlgebraic, mate.toAlgebraic];
        _setBoardFen(_positionFen);
        _markPuzzleSolved(puzzle, recordStats: true);
        _stopChecking();
        setState(() {});
        _handlePuzzleSolved();
        return;
      }
      _stopChecking();
      _attemptsThisPuzzle += 1;
      _snack("Wrong ❌");
      _loadPuzzle(puzzle, isNewPuzzle: false);
      return;
    }

    if (!_applyUci(engine, expectedUci)) {
      _stopChecking();
      _snack("Internal error. New puzzle.");
      _queuePuzzleRefresh("internalerror2");
      return;
    }

    _progressIndex++;
    _positionFen = engine.fen;
    _pendingUserFen = null;
    _lastMoveSquares = _uciSquares(expectedUci);

    if (_progressIndex >= puzzle.solutionUci.length) {
      _setBoardFen(_positionFen);
      _markPuzzleSolved(puzzle, recordStats: true);
      _stopChecking();
      setState(() {});
      _handlePuzzleSolved();
      return;
    }

    final replyUci = puzzle.solutionUci[_progressIndex];
    final replyToken = _checkToken;
    final replyProgressIndex = _progressIndex;
    // Show the user's move on the board while the reply waits.
    _setBoardFen(_positionFen);
    setState(() => _waitingForOpponent = true);
    Future.delayed(_opponentReplyDelay, () {
      if (!mounted ||
          replyToken != _checkToken ||
          !identical(_puzzle, puzzle) ||
          !identical(_engine, engine) ||
          _progressIndex != replyProgressIndex) {
        return;
      }

      if (!_applyUci(engine, replyUci)) {
        _stopChecking();
        _snack("Internal error. New puzzle.");
        _queuePuzzleRefresh("internalerror3");
        return;
      }

      _progressIndex++;
      _positionFen = engine.fen;
      _waitingForOpponent = false;
      _lastMoveSquares = _uciSquares(replyUci);
      _replyAnimation = BoardMoveAnimation(
        from: replyUci.substring(0, 2),
        to: replyUci.substring(2, 4),
        id: ++_replyAnimationId,
      );
      _setBoardFen(_positionFen);

      if (_progressIndex >= puzzle.solutionUci.length) {
        _markPuzzleSolved(puzzle, recordStats: true);
      }

      _stopChecking();
      setState(() {});
      if (_solved) {
        _handlePuzzleSolved();
      }
    });
  }

  void _recordSolved(ChessPuzzle puzzle) {
    _recordPuzzleResult(
      PuzzleResult(
        puzzleId: puzzle.id,
        rating: puzzle.rating,
        firstTry: _attemptsThisPuzzle == 0 && !_hintUsedThisPuzzle,
        hintUsed: _hintUsedThisPuzzle,
        skipped: false,
        at: DateTime.now(),
      ),
    );
  }

  void _recordSkipped(ChessPuzzle puzzle) {
    _recordPuzzleResult(
      PuzzleResult(
        puzzleId: puzzle.id,
        rating: puzzle.rating,
        firstTry: false,
        hintUsed: _hintUsedThisPuzzle,
        skipped: true,
        at: DateTime.now(),
      ),
    );
  }

  void _recordPuzzleResult(PuzzleResult result) {
    final update =
        StatsRepository.applyResult(_statsSnapshot, _puzzleResults, result);
    if (!update.counted) return;
    unawaited(_recordLevelResult(result));
    _statSolved = update.stats.solved;
    _statBestRating = update.stats.bestRating;
    _statFirstTry = update.stats.firstTry;
    _statSkipped = update.stats.skipped;
    _puzzleResults = update.history;
    unawaited(
      _saveStats().catchError((Object error, StackTrace stackTrace) {
        if (mounted) _snack("Couldn't save stats.");
      }),
    );
  }

  Future<void> _recordLevelResult(PuzzleResult result) async {
    final wasPlacing = _levelService.placing;
    final changed = await _levelService.recordResult(
      rating: result.rating,
      clean: result.firstTry && !result.skipped,
    );
    if (wasPlacing && !_levelService.placing) {
      AppAnalytics.puzzleLevelChanged(
        level: _levelService.level,
        reason: "placement_done",
      );
    } else if (changed) {
      AppAnalytics.puzzleLevelChanged(
        level: _levelService.level,
        reason: wasPlacing ? "placement_step" : "auto",
      );
    }
    if (changed && mounted) setState(() {});
  }

  void _markPuzzleSolved(ChessPuzzle puzzle, {required bool recordStats}) {
    final wasSolved = _solved;
    _solved = true;
    _unlockAvailable = true;
    unawaited(_saveSolvedUnlockPending(true));
    _resetPremiumPuzzleActionState(notify: false);
    if (!wasSolved) {
      if (_extraPuzzleMode) {
        if (recordStats) {
          _practiceCompletion = _practiceInterstitial.recordCompletion();
        }
        AppCrashlytics.logPuzzleSolved(
          puzzleType: "practice_puzzle",
          difficulty: _effectiveDifficulty,
        );
        AppAnalytics.practicePuzzleSolved(
          difficulty: _effectiveDifficulty,
        );
      } else {
        AppCrashlytics.logPuzzleSolved(
          puzzleType: "locked_app_puzzle",
          difficulty: _effectiveDifficulty,
        );
        AppAnalytics.lockedAppPuzzleSolved(
          difficulty: _effectiveDifficulty,
        );
      }
    }
    if (recordStats) {
      _recordSolved(puzzle);
    }
  }

  void _handlePuzzleSolved() {
    if (!mounted) return;

    if (_extraPuzzleMode) {
      _snack("Solved. Loading next puzzle…");
      unawaited(_advanceCompletedPractice());
      return;
    }

    if (_returnHomeAfterEditPuzzleSolve) {
      _returnHomeAfterEditPuzzleSolve = false;
      _puzzleSolvedChoiceShown = true;
      _extraPuzzleMode = false;
      _goHome();
      _scheduleLaunchableAppsPrefetch(reason: "edit_puzzle_solved");
      _snack("Puzzle solved. You can edit locked apps now.");
      return;
    }

    if (_puzzleSolvedChoiceShown || _puzzleSolvedDialogShowing) {
      if (!_puzzleSolvedDialogShowing) {
        _snack("Puzzle solved");
      }
      return;
    }
    _puzzleSolvedChoiceShown = true;
    unawaited(_showPuzzleSolvedDialog());
  }

  Future<void> _advanceCompletedPractice() async {
    if (_practiceTransitionBusy) return;
    _practiceTransitionBusy = true;
    final completedPuzzle = _puzzle;
    bool sameTransition() =>
        mounted &&
        _tab == 1 &&
        _extraPuzzleMode &&
        _solved &&
        identical(_puzzle, completedPuzzle);
    try {
      try {
        await _practiceCompletion;
      } catch (_) {/* Storage failures must not block practice. */}
      _practiceCompletion = null;
      try {
        await _practiceInterstitial.atTransition(
            safe: () =>
                sameTransition() &&
                !_lockEnabled &&
                !_homeEmergencyUnlockBusy &&
                _homeEmergencyUnlockActiveRemaining <= Duration.zero &&
                !_rewardedAdShowing &&
                !_rewardedActionInProgress &&
                !_rewardedDialogShowing &&
                !_puzzleSolvedDialogShowing &&
                (ModalRoute.of(context)?.isCurrent ?? false));
      } catch (_) {/* Ads must never block the next puzzle. */}
      if (sameTransition()) await _loadExtraPuzzle();
    } finally {
      _practiceTransitionBusy = false;
    }
  }

  Future<void> _loadExtraPuzzle() async {
    try {
      await _showNextPuzzleForCurrentDifficulty(reason: "extra");
    } catch (_) {
      if (mounted) _snack("Puzzle load failed.");
    }
  }

  Future<void> _showPuzzleSolvedDialog() async {
    if (_puzzleSolvedDialogShowing || !mounted) return;
    _puzzleSolvedDialogShowing = true;
    AppAnalytics.puzzleSolvedPopupShown();

    final choice = await showDialog<_PuzzleSolvedChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text("Puzzle solved"),
        content: const Text(
          "You can now unlock your apps for some time but we encourage you "
          "to solve more puzzles to improve your chess faster.",
        ),
        actions: [
          TextButton(
            onPressed: () {
              AppAnalytics.puzzleSolvedUnlockAppsTapped();
              Navigator.pop(ctx, _PuzzleSolvedChoice.unlockApps);
            },
            child: const Text("Unlock apps"),
          ),
          FilledButton(
            onPressed: () {
              AppAnalytics.solveMorePuzzlesTapped();
              AppAnalytics.puzzleSolvedSolveMoreTapped();
              Navigator.pop(ctx, _PuzzleSolvedChoice.solveMore);
            },
            child: const Text("Solve more puzzles"),
          ),
        ],
      ),
    );

    if (!mounted) return;
    _puzzleSolvedDialogShowing = false;

    if (choice == _PuzzleSolvedChoice.solveMore) {
      setState(() => _extraPuzzleMode = true);
      await _loadExtraPuzzle();
    } else if (choice == _PuzzleSolvedChoice.unlockApps) {
      AppAnalytics.unlockAppsButtonTapped();
      _extraPuzzleMode = false;
      _prepareFreshPuzzleOnNextOpen();
      _goHome();
    }
  }

  // =========================
  // Hint/Skip ads
  // =========================
  String get _rewardedAdUnitId => AdUnits.rewarded;

  String get _rewardedAdUnitSource =>
      AdUnits.testAds ? "google-test-build-mode" : "production-build-mode";

  String get _rewardedPlatformLabel {
    if (defaultTargetPlatform == TargetPlatform.iOS) return "ios";
    if (defaultTargetPlatform == TargetPlatform.android) return "android";
    return defaultTargetPlatform.name;
  }

  bool get _hasUsableRewardedAdUnitId => _isValidAdUnitId(_rewardedAdUnitId);

  bool _isValidAdUnitId(String value) =>
      value.startsWith("ca-app-pub-") && value.contains("/");

  bool get _rewardedPlatformSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Duration _premiumPuzzleActionRemaining(_RewardedPuzzleAction action) {
    if (!_adFree || !_premiumPuzzleActionWaiting(action)) {
      return Duration.zero;
    }
    final readyAt = switch (action) {
      _RewardedPuzzleAction.hint => _premiumHintReadyAt,
      _RewardedPuzzleAction.skip => _premiumSkipReadyAt,
    };
    if (readyAt == null) return Duration.zero;
    final remaining = readyAt.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  bool _premiumPuzzleActionWaiting(_RewardedPuzzleAction action) {
    return switch (action) {
      _RewardedPuzzleAction.hint =>
        !_premiumHintReady && (_premiumHintWaitTimer?.isActive ?? false),
      _RewardedPuzzleAction.skip =>
        !_premiumSkipReady && (_premiumSkipWaitTimer?.isActive ?? false),
    };
  }

  bool _premiumPuzzleActionReady(_RewardedPuzzleAction action) {
    return switch (action) {
      _RewardedPuzzleAction.hint => _premiumHintReady,
      _RewardedPuzzleAction.skip => _premiumSkipReady,
    };
  }

  bool get _rewardedPuzzleActionAvailable =>
      _puzzle != null &&
      !_solved &&
      !_loadingPuzzle &&
      !_isChecking &&
      !_rewardedActionInProgress &&
      !_rewardedDialogShowing &&
      !_rewardedAdShowing;

  bool get _hintAvailable => _rewardedPuzzleActionAvailable;

  bool get _skipAvailable => _rewardedPuzzleActionAvailable;

  String _premiumPuzzleActionLabel(_RewardedPuzzleAction action) {
    return switch (action) {
      _RewardedPuzzleAction.hint => "Hint",
      _RewardedPuzzleAction.skip => "Skip",
    };
  }

  String _puzzleActionStatusLabel(_RewardedPuzzleAction action) {
    if (!_adFree) {
      return _rewardedPuzzleActionAvailable ? "(with ad)" : "Please wait";
    }
    if (!_rewardedPuzzleActionAvailable) return "Please wait";
    if (_premiumPuzzleActionReady(action)) return "Ready";
    if (_premiumPuzzleActionWaiting(action)) {
      final seconds = max(1, _premiumPuzzleActionRemaining(action).inSeconds);
      return "Wait ${seconds}s";
    }
    return "Start wait";
  }

  bool _usePremiumPuzzleActionIfReady(_RewardedPuzzleAction action) {
    if (_premiumPuzzleActionReady(action)) return true;

    final label = _premiumPuzzleActionLabel(action);
    if (_premiumPuzzleActionWaiting(action)) {
      final seconds = max(1, _premiumPuzzleActionRemaining(action).inSeconds);
      _snack("$label ready in $seconds seconds.");
      return false;
    }

    _startPremiumPuzzleActionWait(action);
    return false;
  }

  void _startPremiumPuzzleActionWait(_RewardedPuzzleAction action) {
    if (_premiumPuzzleActionWaiting(action) ||
        _premiumPuzzleActionReady(action)) {
      return;
    }

    final readyAt = DateTime.now().add(
      PremiumAccessService.premiumPuzzleActionDelay,
    );

    void markReady() {
      if (!mounted) return;
      if (_puzzle == null || _solved || _loadingPuzzle) {
        _resetPremiumPuzzleAction(action);
        return;
      }

      final label = _premiumPuzzleActionLabel(action);
      setState(() {
        switch (action) {
          case _RewardedPuzzleAction.hint:
            _premiumHintWaitTimer = null;
            _premiumHintReadyAt = null;
            _premiumHintReady = true;
          case _RewardedPuzzleAction.skip:
            _premiumSkipWaitTimer = null;
            _premiumSkipReadyAt = null;
            _premiumSkipReady = true;
        }
      });
      _snack("$label ready. Tap $label again.");
    }

    setState(() {
      switch (action) {
        case _RewardedPuzzleAction.hint:
          _premiumHintReadyAt = readyAt;
          _premiumHintReady = false;
          _premiumHintWaitTimer?.cancel();
          _premiumHintWaitTimer = Timer(
            PremiumAccessService.premiumPuzzleActionDelay,
            markReady,
          );
        case _RewardedPuzzleAction.skip:
          _premiumSkipReadyAt = readyAt;
          _premiumSkipReady = false;
          _premiumSkipWaitTimer?.cancel();
          _premiumSkipWaitTimer = Timer(
            PremiumAccessService.premiumPuzzleActionDelay,
            markReady,
          );
      }
    });

    _snack(
      "${_premiumPuzzleActionLabel(action)} ready in "
      "${PremiumAccessService.premiumPuzzleActionDelay.inSeconds} seconds.",
    );
  }

  bool _clearPremiumPuzzleAction(_RewardedPuzzleAction action) {
    switch (action) {
      case _RewardedPuzzleAction.hint:
        final changed = _premiumHintWaitTimer != null ||
            _premiumHintReadyAt != null ||
            _premiumHintReady;
        _premiumHintWaitTimer?.cancel();
        _premiumHintWaitTimer = null;
        _premiumHintReadyAt = null;
        _premiumHintReady = false;
        return changed;
      case _RewardedPuzzleAction.skip:
        final changed = _premiumSkipWaitTimer != null ||
            _premiumSkipReadyAt != null ||
            _premiumSkipReady;
        _premiumSkipWaitTimer?.cancel();
        _premiumSkipWaitTimer = null;
        _premiumSkipReadyAt = null;
        _premiumSkipReady = false;
        return changed;
    }
  }

  void _resetPremiumPuzzleAction(
    _RewardedPuzzleAction action, {
    bool notify = true,
  }) {
    final changed = _clearPremiumPuzzleAction(action);
    if (changed && notify && mounted) setState(() {});
  }

  void _resetPremiumPuzzleActionState({bool notify = true}) {
    final hintChanged = _clearPremiumPuzzleAction(_RewardedPuzzleAction.hint);
    final skipChanged = _clearPremiumPuzzleAction(_RewardedPuzzleAction.skip);
    if ((hintChanged || skipChanged) && notify && mounted) setState(() {});
  }

  Future<void> _onHintPressed() async {
    if (!_hintAvailable) return;
    AppAnalytics.hintButtonTapped();
    if (_adFree) {
      if (!_usePremiumPuzzleActionIfReady(_RewardedPuzzleAction.hint)) {
        return;
      }
      _grantHintReward();
      _resetPremiumPuzzleAction(_RewardedPuzzleAction.hint);
      return;
    }
    await _showRewardedActionDialog(
      action: _RewardedPuzzleAction.hint,
      title: "Get a hint",
      message: "Need a little help?\n\n"
          "Watching an ad will show which piece to move.\n\n"
          "We added this ad so you don’t take hints too quickly. Solving the puzzle yourself is what actually improves your chess.",
      onRewardEarned: _grantHintReward,
    );
  }

  Future<void> _onSkipPressed() async {
    if (!_skipAvailable) return;
    AppAnalytics.skipButtonTapped();
    if (_adFree) {
      if (!_usePremiumPuzzleActionIfReady(_RewardedPuzzleAction.skip)) {
        return;
      }
      _grantSkipReward();
      _resetPremiumPuzzleActionState();
      return;
    }
    await _showRewardedActionDialog(
      action: _RewardedPuzzleAction.skip,
      title: "Skip puzzle",
      message: "Want to skip this puzzle?\n\n"
          "Watching an ad will load a new puzzle.\n\n"
          "We added this ad to encourage you to try a little harder before skipping. That effort is what helps you get better at chess.",
      onRewardEarned: _grantSkipReward,
    );
  }

  Future<void> _showRewardedActionDialog({
    required _RewardedPuzzleAction action,
    required String title,
    required String message,
    required VoidCallback onRewardEarned,
  }) async {
    if (_rewardedDialogShowing) return;
    _rewardedDialogShowing = true;
    if (mounted) setState(() {});

    var watchBusy = false;
    String? errorText;

    try {
      _logRewardedDialogShown(action);
      final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setDialogState) => AlertDialog(
                title: Text(title),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(message),
                    if (errorText != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        errorText!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      _logRewardedDialogCancelTapped(action);
                      Navigator.pop(ctx, false);
                    },
                    child: const Text("Cancel"),
                  ),
                  FilledButton(
                    onPressed: watchBusy
                        ? null
                        : () async {
                            _logRewardedDialogWatchAdTapped(action);
                            setDialogState(() {
                              watchBusy = true;
                              errorText = null;
                            });

                            final ready = await _prepareRewardedAdForWatch();
                            if (!mounted || !ctx.mounted) return;

                            if (!ready) {
                              _logRewardedAdFailed(
                                action,
                                adResult: "not_available",
                              );
                              setDialogState(() {
                                watchBusy = false;
                                errorText = _rewardedAdUnavailableMessage(
                                  _lastRewardedAdLoadError,
                                  showError: _lastRewardedAdShowError,
                                );
                              });
                              return;
                            }

                            Navigator.pop(ctx, true);
                          },
                    child: watchBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text("Watch"),
                  ),
                ],
              ),
            ),
          ) ??
          false;

      if (!confirmed || !mounted) return;

      setState(() => _rewardedActionInProgress = true);
      final result = await _showRewardedAd(
        action: action,
        onRewardEarned: onRewardEarned,
      );
      if (!mounted) return;
      setState(() => _rewardedActionInProgress = false);

      switch (result) {
        case _RewardedAdResult.completed:
        case _RewardedAdResult.dismissedAfterReward:
          return;
        case _RewardedAdResult.dismissedBeforeReward:
          _logRewardedAdFailed(action, adResult: "cancelled");
          return;
        case _RewardedAdResult.unavailable:
          _logRewardedAdFailed(action, adResult: "not_available");
          _snack(
            _rewardedAdUnavailableMessage(
              _lastRewardedAdLoadError,
              showError: _lastRewardedAdShowError,
            ),
          );
        case _RewardedAdResult.failedToShow:
          _logRewardedAdFailed(action, adResult: "failed");
          _snack(
            _rewardedAdUnavailableMessage(
              _lastRewardedAdLoadError,
              showError: _lastRewardedAdShowError,
            ),
          );
      }
    } finally {
      _rewardedDialogShowing = false;
      if (mounted) setState(() {});
    }
  }

  void _grantHintReward() {
    AppAnalytics.hintRewardedAdCompleted();
    final puzzle = _puzzle;
    if (puzzle == null) return;
    if (_progressIndex >= puzzle.solutionUci.length) return;

    final uci = puzzle.solutionUci[_progressIndex];
    if (uci.length < 4) return;

    _hintUsedThisPuzzle = true;
    _blinkHintFromSquare(uci.substring(0, 2));
  }

  void _grantSkipReward() {
    AppAnalytics.skipRewardedAdCompleted();
    AppAnalytics.puzzleSkippedAfterAd();
    final skipped = _puzzle;
    if (skipped != null && !_solved) _recordSkipped(skipped);
    _snack("Skipped. New puzzle.");
    _queuePuzzleRefresh("skip");
  }

  void _logRewardedDialogShown(_RewardedPuzzleAction action) {
    switch (action) {
      case _RewardedPuzzleAction.hint:
        AppAnalytics.hintDialogShown();
      case _RewardedPuzzleAction.skip:
        AppAnalytics.skipDialogShown();
    }
  }

  void _logRewardedDialogWatchAdTapped(_RewardedPuzzleAction action) {
    switch (action) {
      case _RewardedPuzzleAction.hint:
        AppAnalytics.hintDialogWatchAdTapped();
      case _RewardedPuzzleAction.skip:
        AppAnalytics.skipDialogWatchAdTapped();
    }
  }

  void _logRewardedDialogCancelTapped(_RewardedPuzzleAction action) {
    switch (action) {
      case _RewardedPuzzleAction.hint:
        AppAnalytics.hintDialogCancelTapped();
      case _RewardedPuzzleAction.skip:
        AppAnalytics.skipDialogCancelTapped();
    }
  }

  void _logRewardedAdFailed(
    _RewardedPuzzleAction action, {
    required String adResult,
  }) {
    switch (action) {
      case _RewardedPuzzleAction.hint:
        AppAnalytics.hintRewardedAdFailed(adResult);
      case _RewardedPuzzleAction.skip:
        AppAnalytics.skipRewardedAdFailed(adResult);
    }
  }

  Future<bool> _prepareRewardedAdForWatch() async {
    // The user asked for an ad now, so try one load immediately even if an
    // earlier failure put background retries on hold.
    final ad = _rewardedAd ??
        await _loadRewardedAd(reason: "watch_button", ignoreRetryDelay: true);
    if (ad == null) {
      _debugRewarded(
        "rewarded watch unavailable; "
        "lastLoadError=${_describeRewardedLoadError(_lastRewardedAdLoadError)} "
        "lastShowError=${_describeRewardedAdError(_lastRewardedAdShowError)}",
      );
    }
    return ad != null;
  }

  Future<RewardedAd?> _loadRewardedAd({
    required String reason,
    bool ignoreRetryDelay = false,
  }) {
    if (!_premiumStatusReady || !AdConsentService.instance.canRequestAds) {
      return Future.value(null);
    }
    if (_adFree) {
      _debugRewarded("rewarded load skipped; premium mode active");
      return Future.value(null);
    }
    if (!_rewardedPlatformSupported) {
      _debugRewarded("rewarded load skipped; unsupported platform");
      _lastRewardedAdLoadError = null;
      return Future.value(null);
    }

    _debugRewardedConfigurationIfNeeded();

    if (!_hasUsableRewardedAdUnitId) {
      _debugInvalidRewardedAdUnitId();
      _lastRewardedAdLoadError = null;
      return Future.value(null);
    }

    final cachedAd = _rewardedAd;
    if (cachedAd != null) {
      _debugRewarded(
        "rewarded load skipped; ad already loaded "
        "reason=$reason adUnitId=$_rewardedAdUnitId",
      );
      return Future.value(cachedAd);
    }

    final inFlight = _rewardedAdLoadFuture;
    if (inFlight != null) {
      _debugRewarded(
        "rewarded load skipped; request already in flight "
        "reason=$reason adUnitId=$_rewardedAdUnitId",
      );
      return inFlight;
    }

    final nextRetryAt = _nextRewardedRetryAt;
    if (!ignoreRetryDelay && nextRetryAt != null) {
      final remaining = nextRetryAt.difference(DateTime.now());
      if (remaining > Duration.zero) {
        _scheduleRewardedRetry(remaining, reason: "retry_wait:$reason");
        _debugRewarded(
          "rewarded load skipped; retry backoff active for "
          "${remaining.inSeconds}s adUnitId=$_rewardedAdUnitId",
        );
        return Future.value(null);
      }
    }

    final completer = Completer<RewardedAd?>();
    _rewardedAdLoadFuture = completer.future;
    _cancelRewardedRetryTimer();
    _nextRewardedRetryAt = null;
    _lastRewardedAdShowError = null;

    _debugRewarded(
      "rewarded load started; platform=$_rewardedPlatformLabel "
      "source=$_rewardedAdUnitSource reason=$reason "
      "adUnitId=$_rewardedAdUnitId",
    );

    RewardedAd.load(
      adUnitId: _rewardedAdUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          if (!mounted ||
              _adFree ||
              !AdConsentService.instance.canRequestAds) {
            _rewardedAdLoadFuture = null;
            ad.dispose();
            if (!completer.isCompleted) completer.complete(null);
            return;
          }
          _rewardedAd = ad;
          _lastRewardedAdLoadError = null;
          _lastRewardedAdShowError = null;
          _rewardedAdLoadFuture = null;
          _nextRewardedRetryAt = null;
          _rewardedRetryDelay = _rewardedInitialRetryDelay;
          _debugRewarded(
            "rewarded loaded; adUnitId=$_rewardedAdUnitId "
            "responseInfo=${ad.responseInfo}",
          );
          if (!completer.isCompleted) completer.complete(ad);
          if (mounted) setState(() {});
        },
        onAdFailedToLoad: (error) {
          _lastRewardedAdLoadError = error;
          _rewardedAdLoadFuture = null;
          _debugRewardedLoadError("rewarded failed to load", error);
          if (!completer.isCompleted) completer.complete(null);
          if (mounted) setState(() {});
          final delayBeforeNextAttempt = _rewardedRetryDelay;
          _nextRewardedRetryAt = DateTime.now().add(delayBeforeNextAttempt);
          _scheduleRewardedRetry(
            delayBeforeNextAttempt,
            reason: "load_failed",
          );
          final nextRetrySeconds = _rewardedRetryDelay.inSeconds * 2;
          final cappedRetrySeconds =
              nextRetrySeconds > _rewardedMaxRetryDelay.inSeconds
                  ? _rewardedMaxRetryDelay.inSeconds
                  : nextRetrySeconds;
          _rewardedRetryDelay = Duration(seconds: cappedRetrySeconds);
        },
      ),
    );

    return completer.future;
  }

  void _preloadRewardedAd() {
    if (_adFree) {
      _disposeRewardedAd();
      return;
    }
    if (!_rewardedPlatformSupported) return;
    _debugRewardedConfigurationIfNeeded();
    if (!_hasUsableRewardedAdUnitId) {
      _debugInvalidRewardedAdUnitId();
      return;
    }
    if (_rewardedAd != null || _rewardedAdLoadFuture != null) {
      _debugRewarded(
        "rewarded preload skipped; ad already loaded/loading "
        "adUnitId=$_rewardedAdUnitId",
      );
      return;
    }
    if (_rewardedRetryTimer != null) {
      _debugRewarded(
        "rewarded preload skipped; retry already scheduled "
        "adUnitId=$_rewardedAdUnitId",
      );
      return;
    }
    unawaited(_loadRewardedAd(reason: "preload"));
  }

  Future<_RewardedAdResult> _showRewardedAd({
    required _RewardedPuzzleAction action,
    required VoidCallback onRewardEarned,
  }) async {
    if (_adFree || !AdConsentService.instance.canRequestAds) {
      return _RewardedAdResult.unavailable;
    }
    final ad = _rewardedAd ?? await _loadRewardedAd(reason: "show");
    if (_adFree || !AdConsentService.instance.canRequestAds) {
      ad?.dispose();
      _rewardedAd = null;
      return _RewardedAdResult.unavailable;
    }
    if (ad == null) {
      _debugRewarded(
        "rewarded show unavailable before presentation; "
        "action=${_rewardedActionLogName(action)} "
        "lastLoadError=${_describeRewardedLoadError(_lastRewardedAdLoadError)}",
      );
      _preloadRewardedAd();
      return _RewardedAdResult.unavailable;
    }

    _rewardedAd = null;
    _lastRewardedAdLoadError = null;
    _lastRewardedAdShowError = null;

    if (mounted) {
      setState(() => _rewardedAdShowing = true);
    } else {
      _rewardedAdShowing = true;
    }

    final completer = Completer<_RewardedAdResult>();
    var rewardEarned = false;

    void finish(_RewardedAdResult result) {
      if (!completer.isCompleted) {
        completer.complete(result);
      }
      _rewardedAdShowing = false;
      if (mounted) setState(() {});
      _preloadRewardedAd();
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (ad) {
        _debugRewarded(
          "rewarded showed; action=${_rewardedActionLogName(action)} "
          "adUnitId=$_rewardedAdUnitId responseInfo=${ad.responseInfo}",
        );
      },
      onAdDismissedFullScreenContent: (ad) {
        _debugRewarded(
          "rewarded dismissed; action=${_rewardedActionLogName(action)} "
          "rewardEarned=$rewardEarned adUnitId=$_rewardedAdUnitId "
          "responseInfo=${ad.responseInfo}",
        );
        ad.dispose();
        finish(
          rewardEarned
              ? _RewardedAdResult.dismissedAfterReward
              : _RewardedAdResult.dismissedBeforeReward,
        );
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        _lastRewardedAdShowError = error;
        _debugRewardedAdError(
          "rewarded failed to show; action=${_rewardedActionLogName(action)}",
          error,
          responseInfo: ad.responseInfo,
        );
        ad.dispose();
        finish(_RewardedAdResult.failedToShow);
      },
    );

    try {
      ad.show(
        onUserEarnedReward: (ad, reward) {
          if (rewardEarned) return;
          rewardEarned = true;
          _debugRewarded(
            "rewarded earned; action=${_rewardedActionLogName(action)} "
            "type=${reward.type} amount=${reward.amount} "
            "adUnitId=$_rewardedAdUnitId responseInfo=${ad.responseInfo}",
          );
          onRewardEarned();
          _preloadRewardedAd();
          if (!completer.isCompleted) {
            completer.complete(_RewardedAdResult.completed);
          }
        },
      );
    } catch (error) {
      _debugRewarded(
        "rewarded show threw; action=${_rewardedActionLogName(action)} "
        "adUnitId=$_rewardedAdUnitId error=$error",
      );
      ad.dispose();
      finish(_RewardedAdResult.failedToShow);
    }

    return completer.future;
  }

  void _disposeRewardedAd() {
    _rewardedAd?.dispose();
    _rewardedAd = null;
    _rewardedAdLoadFuture = null;
    _cancelRewardedRetryTimer();
    _nextRewardedRetryAt = null;
  }

  void _scheduleRewardedRetry(Duration delay, {required String reason}) {
    if (!mounted ||
        !_rewardedPlatformSupported ||
        !_hasUsableRewardedAdUnitId ||
        _rewardedAd != null ||
        _rewardedAdLoadFuture != null) {
      _debugRewarded(
        "rewarded retry skipped; reason=$reason adUnitId=$_rewardedAdUnitId",
      );
      return;
    }

    if (_rewardedRetryTimer != null) {
      _debugRewarded(
        "rewarded retry skipped; retry already scheduled "
        "reason=$reason adUnitId=$_rewardedAdUnitId",
      );
      return;
    }

    _debugRewarded(
      "rewarded retry scheduled in ${delay.inSeconds}s; "
      "reason=$reason adUnitId=$_rewardedAdUnitId",
    );
    _rewardedRetryTimer = Timer(delay, () {
      _rewardedRetryTimer = null;
      if (!mounted) return;
      unawaited(
        _loadRewardedAd(
          reason: "retry_timer",
          ignoreRetryDelay: true,
        ),
      );
    });
  }

  void _cancelRewardedRetryTimer() {
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = null;
  }

  void _debugInvalidRewardedAdUnitId() {
    if (_loggedInvalidRewardedAdUnitId) return;
    _loggedInvalidRewardedAdUnitId = true;
    _debugRewarded(
      "rewarded ad unit id is missing or invalid; use an ad unit id like "
      "ca-app-pub-.../... and not the app id ca-app-pub-...~...",
    );
  }

  void _debugRewardedConfigurationIfNeeded() {
    if (_loggedRewardedConfiguration) return;
    _loggedRewardedConfiguration = true;

    _debugRewarded(
      "rewarded configuration; platform=$_rewardedPlatformLabel "
      "source=$_rewardedAdUnitSource release=$kReleaseMode "
      "adUnitId=$_rewardedAdUnitId",
    );
  }

  String _rewardedActionLogName(_RewardedPuzzleAction action) {
    switch (action) {
      case _RewardedPuzzleAction.hint:
        return "hint";
      case _RewardedPuzzleAction.skip:
        return "skip";
    }
  }

  void _debugRewarded(String message) {
    if (kDebugMode) debugPrint("[ads][rewarded] $message");
  }

  void _debugRewardedLoadError(String prefix, LoadAdError error) {
    _debugRewarded(
      "$prefix; adUnitId=$_rewardedAdUnitId "
      "error.code=${error.code} "
      "error.domain=${error.domain} "
      "error.message=${error.message} "
      "error.responseInfo=${error.responseInfo}",
    );
  }

  void _debugRewardedAdError(
    String prefix,
    AdError error, {
    ResponseInfo? responseInfo,
  }) {
    _debugRewarded(
      "$prefix; adUnitId=$_rewardedAdUnitId "
      "error.code=${error.code} "
      "error.domain=${error.domain} "
      "error.message=${error.message} "
      "error.responseInfo=$responseInfo",
    );
  }

  String _describeRewardedLoadError(LoadAdError? error) {
    if (error == null) return "none";
    return "code=${error.code}, domain=${error.domain}, "
        "message=${error.message}, responseInfo=${error.responseInfo}";
  }

  String _describeRewardedAdError(AdError? error) {
    if (error == null) return "none";
    return "code=${error.code}, domain=${error.domain}, "
        "message=${error.message}";
  }

  String _rewardedAdUnavailableMessage(
    LoadAdError? loadError, {
    AdError? showError,
  }) {
    final AdError? error = loadError ?? showError;
    if (error == null) {
      return "Ad is not ready yet. Please try again in a moment.";
    }

    final message = error.message.toLowerCase();
    final domain = error.domain.toLowerCase();

    if (error.code == 2 ||
        message.contains("network") ||
        domain.contains("network")) {
      return "Ad could not load because of a network issue. Please try again.";
    }

    if (error.code == 3 ||
        message.contains("no fill") ||
        message.contains("no ad")) {
      return "No ad is available right now. Please try again later.";
    }

    if (error.code == 1 ||
        message.contains("invalid") ||
        message.contains("ad unit") ||
        message.contains("application identifier") ||
        message.contains("consent")) {
      return defaultTargetPlatform == TargetPlatform.iOS
          ? "Ad setup is incomplete for iOS."
          : "Ad setup needs attention.";
    }

    return "Ad could not load right now. Please try again later.";
  }

  void _blinkHintFromSquare(String fromSquare) {
    _hintBlinkTimer?.cancel();
    _hintBlinkTimer = null;
    _hintFromSquare = fromSquare;
    _hintBlinkOn = true;
    if (mounted) setState(() {});
  }

  void _clearHintHighlight({required bool notify}) {
    _hintBlinkTimer?.cancel();
    _hintBlinkTimer = null;

    final hadHint = _hintFromSquare != null || _hintBlinkOn;
    _hintFromSquare = null;
    _hintBlinkOn = false;

    if (notify && hadHint && mounted) {
      setState(() {});
    }
  }

  // =========================
  // Chess helpers
  // =========================
  bool _applyUci(ch.Chess game, String uci) {
    if (uci.length < 4) return false;
    final from = uci.substring(0, 2);
    final to = uci.substring(2, 4);
    final promo = (uci.length >= 5) ? uci[4].toLowerCase() : null;

    try {
      final dynamic result = game.move({
        'from': from,
        'to': to,
        if (promo != null) 'promotion': promo,
      });
      return result == true;
    } catch (_) {
      return false;
    }
  }

  // =========================
  // UI actions (break picker etc.)
  // =========================
  Future<void> _openUnlockAppsFlow() async {
    AppAnalytics.unlockAppsButtonTapped();
    _extraPuzzleMode = false;
    _goHome();
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    await _showBreakTimePicker();
  }

  Duration get _homeEmergencyUnlockActiveRemaining {
    final activeUntil = _homeEmergencyUnlockActiveUntil;
    if (activeUntil == null) return Duration.zero;
    final remaining = activeUntil.difference(DateTime.now());
    if (remaining.isNegative) {
      _homeEmergencyUnlockActiveUntil = null;
      return Duration.zero;
    }
    return remaining;
  }

  Future<void> _onEmergencyUnlockFromHome() async {
    if (_homeEmergencyUnlockBusy) return;
    if (_lockState.isUnlocked) {
      _snack("Apps are already unlocked.");
      return;
    }

    if (_homeEmergencyUnlockActiveRemaining > Duration.zero) {
      _snack("Emergency unlock is already active.");
      return;
    }

    setState(() => _homeEmergencyUnlockBusy = true);
    try {
      await _refreshPremiumAndEmergencyState();
      await _syncLockStateToStorageAndWatcher(includeUnlockState: false);
      final minutes = _emergencyUnlock.unlockMinutes;
      final saved = await _unlockForMinutes(minutes, emergency: true);
      if (!mounted) return;
      if (saved) {
        _homeEmergencyUnlockActiveUntil =
            DateTime.now().add(Duration(minutes: minutes));
        _snack("Emergency unlock started for "
            "${minutes == 1 ? "1 minute" : "$minutes minutes"}.");
      }
    } finally {
      if (mounted) {
        setState(() => _homeEmergencyUnlockBusy = false);
      } else {
        _homeEmergencyUnlockBusy = false;
      }
    }
  }

  void _openPracticePuzzleFromHome() {
    AppAnalytics.solveMorePuzzlesTapped();
    _extraPuzzleMode = true;
    _goPuzzle();
  }

  Widget _bottomSheetBody(BuildContext ctx, Widget child) {
    final padding = MediaQuery.of(ctx).padding;
    final insets = MediaQuery.of(ctx).viewInsets;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 8,
          bottom: max(16, padding.bottom) + insets.bottom,
        ),
        child: SingleChildScrollView(child: child),
      ),
    );
  }

  Future<void> _showBreakTimePicker() async {
    if (!_canUnlockApps) {
      _snack("Solve the puzzle first.");
      _goPuzzle();
      return;
    }

    if (_lockEnabled == false && _indefiniteUnlock) {
      _snack("Lock is off indefinitely. Turn it ON in Settings.");
      _goSettings();
      return;
    }

    const options = PremiumAccessService.unlockMinuteOptions;
    const freeUnlockMinutes = PremiumAccessService.freeUnlockMinutes;
    var selected = await _premiumAccess.loadUnlockMinutes();
    if (!mounted) return;
    var lastValidFreeSelection = min(selected, freeUnlockMinutes);
    var openingDurationPaywall = false;
    final wheelController = FixedExtentScrollController(
      initialItem: options.indexOf(selected),
    );

    try {
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (ctx) {
          final cs = Theme.of(ctx).colorScheme;

          return StatefulBuilder(
            builder: (ctx, setSheetState) => _bottomSheetBody(
              ctx,
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    overflowSpacing: 8,
                    children: [
                      Text(
                        "Choose unlock time",
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text("Cancel"),
                      ),
                      FilledButton(
                        onPressed: () async {
                          if (!_isPremium && selected > freeUnlockMinutes) {
                            final clamped = lastValidFreeSelection;
                            setSheetState(() => selected = clamped);
                            await wheelController.animateToItem(
                              options.indexOf(clamped),
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                            );
                            if (!ctx.mounted) return;
                            await _openPremiumPaywall();
                            if (ctx.mounted) setSheetState(() {});
                            return;
                          }

                          AppAnalytics.unlockDurationSelected(selected);
                          Navigator.pop(ctx);
                          final saved = await _unlockForMinutes(selected);
                          if (!mounted) return;
                          if (saved) {
                            AppAnalytics.unlockStarted(selected);
                            _snack("Apps unlocked for $selected minutes.");
                          }
                        },
                        child: const Text("Start"),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
                    height: 180,
                    child: _UnlockDurationWheelPicker(
                      freeLimitMinutes: freeUnlockMinutes,
                      isPremium: _isPremium,
                      scrollController: wheelController,
                      onLockedTap: () async {
                        if (openingDurationPaywall) return;
                        openingDurationPaywall = true;
                        try {
                          await _openPremiumPaywall();
                        } finally {
                          openingDurationPaywall = false;
                          if (ctx.mounted) setSheetState(() {});
                        }
                      },
                      onChanged: (minutes) {
                        selected = minutes;
                        if (minutes <= freeUnlockMinutes) {
                          lastValidFreeSelection = minutes;
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "Premium unlocks up to 3 hours.",
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      wheelController.dispose();
    }
  }

  Future<bool> _confirmRelock() async {
    return (await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text("Turn lock on?"),
            content: const Text("You’ll need to solve again to unlock apps."),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Cancel"),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text("Turn on"),
              ),
            ],
          ),
        )) ??
        false;
  }

  Future<void> _onLockToggleFromSettings(bool nextValue) async {
    if (nextValue == true) {
      if (_isUnlocked) {
        final ok = await _confirmRelock();
        if (!ok) return;
      }
      final saved = await _relockNow(resetPuzzle: true);
      if (!mounted) return;
      if (saved) {
        AppAnalytics.lockStatusChanged(true);
        AppAnalytics.appLockResumed();
        _snack("Lock ON");
      }
      return;
    }

    if (!_canUnlockApps) {
      _snack("Solve the puzzle first.");
      _goPuzzle();
      return;
    }

    await _showDisableOptionsSheet();
  }

  // Sawan's choice (Dec 14): 1 day, 3 days, or until turned back on.
  static const _turnOffDayOptions = [1, 3];

  static String _daysLabel(int days) => days == 1 ? "1 day" : "$days days";

  Future<void> _showDisableOptionsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;

        return _bottomSheetBody(
          ctx,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      "Turn lock off",
                      style: Theme.of(ctx).textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(Icons.warning_amber_rounded, color: cs.error),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                "A ChessUnlock notification stays up while blocking is off.",
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 12),
              for (final days in _turnOffDayOptions) ...[
                ActionTile(
                  title: "Turn off for ${_daysLabel(days)}",
                  subtitle: "Blocking comes back on by itself",
                  icon: Icons.schedule_rounded,
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _appLock.requestNotificationPermissionIfNeeded();
                    final saved = await _turnOffForDays(days);
                    if (!mounted) return;
                    if (saved) {
                      AppAnalytics.lockStatusChanged(false);
                      AppAnalytics.appLockPaused(
                          unlockDurationMinutes: days * 24 * 60);
                      _snack("Blocking is off for ${_daysLabel(days)}.");
                    }
                  },
                ),
                const SizedBox(height: 8),
              ],
              ActionTile(
                title: "Turn off until I turn it back on",
                subtitle: "Stays off until you turn Lock on in Settings",
                icon: Icons.power_settings_new_rounded,
                onTap: () async {
                  Navigator.pop(ctx);
                  final ok = await showDialog<bool>(
                        context: context,
                        builder: (d) => AlertDialog(
                          title: const Text("Turn off indefinitely?"),
                          content: const Text(
                            "Apps won’t be locked until you turn Lock ON again "
                            "in Settings. A ChessUnlock notification stays up "
                            "until you do.",
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(d, false),
                              child: const Text("Cancel"),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(d, true),
                              child: const Text("Turn off"),
                            ),
                          ],
                        ),
                      ) ??
                      false;
                  if (!mounted || !ok) return;
                  await _appLock.requestNotificationPermissionIfNeeded();
                  final saved = await _unlockForMinutes(null);
                  if (!mounted) return;
                  if (saved) {
                    AppAnalytics.lockStatusChanged(false);
                    AppAnalytics.appLockPaused();
                    _snack("Lock turned off.");
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  static const _autoDifficultyChoice = "auto";

  Future<void> _openDifficultyPicker() async {
    if (!_isPremium) {
      _openPremiumPaywall();
      return;
    }

    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        return _bottomSheetBody(
          ctx,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: [
                  Text(
                    "Puzzle difficulty",
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text("Close"),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text("Auto"),
                subtitle: Text(
                  "Adjusts to how you solve. Now: "
                  "${getDifficultyDisplayName(_levelService.level)}",
                ),
                trailing: _levelService.manualLevel == null
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(ctx, _autoDifficultyChoice),
              ),
              ..._difficultyOptions.map((d) {
                final isSel = d == _levelService.manualLevel;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(getDifficultyDisplayName(d)),
                  trailing: isSel ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.pop(ctx, d),
                );
              }),
            ],
          ),
        );
      },
    );

    if (!mounted || selected == null) return;
    // The entitlement can expire while the difficulty sheet is open.
    if (!_isPremium) {
      await _openPremiumPaywall();
      return;
    }
    final previousDifficulty = _effectiveDifficulty;
    final manual = selected == _autoDifficultyChoice ? null : selected;
    await _levelService.setManualLevel(manual);
    if (manual == null) {
      // Auto no longer uses the old hand-picked setting.
      final prefs = await _prefsFuture;
      await prefs.remove(_kDifficulty);
    } else {
      final prefs = await _prefsFuture;
      await prefs.setString(_kDifficulty, manual);
    }
    if (!mounted) return;
    setState(() {});
    if (_effectiveDifficulty != previousDifficulty) {
      AppAnalytics.puzzleDifficultyChanged(manual ?? "auto");
    }
    await _showNextPuzzleForCurrentDifficulty(reason: "difficulty");
  }

  Future<void> _openAppPicker({bool requireSolved = true}) async {
    if (!_appLock.isSupported) {
      _snack(_appLock.unsupportedMessage);
      return;
    }

    final selectionSummary = await _refreshAppLockSelectionSummary(
      notify: false,
    );
    final editingExistingLocks = selectionSummary?.hasSelection ??
        await _appLock.hasConfiguredLocks(_lockedPackages);
    if (requireSolved && editingExistingLocks && !_canUnlockApps) {
      _returnHomeAfterEditPuzzleSolve = true;
      _snack("Solve a puzzle to edit locked apps.");
      _goPuzzle();
      return;
    }

    if (_appLock.usesNativeAppPicker) {
      await _openNativeAppPicker();
      return;
    }

    _scheduleLaunchableAppsPrefetch(reason: "before_picker");

    final selected = await _sanitizeLockedPackages(_lockedPackages);
    if (!mounted) return;

    final updated = await Navigator.push<Set<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => AppSelectionPage(
          selected: selected,
          editingDisabled: false,
          fetchApps: _getLaunchableAppsRaw,
          fetchIcons: _getLockedAppIconsRaw,
        ),
      ),
    );

    if (!mounted || updated == null) return;

    final sanitized = await _sanitizeLockedPackages(updated);
    if (!mounted) return;

    setState(() {
      _lockedPackages = sanitized;
      _retainLockedAppIcons(sanitized);
    });
    unawaited(_persistLockedAppIconCache(sanitized));
    await _saveLockedPackages();
    AppAnalytics.lockedAppsSelectionSaved(sanitized.length);
    await _completeOnboarding();
    await _ensureAppLockReadyIfNeeded();
    _scheduleDeferredLockedIconPrefetch();
    _snack("Apps locked.");
  }

  Future<void> _openNativeAppPicker() async {
    final result = await _appLock.openNativeAppPicker();
    if (!mounted || result == null) return;

    final errorMessage = result.errorMessage;
    if (!result.completed) {
      if (errorMessage != null && errorMessage.isNotEmpty) {
        _snack(errorMessage);
      }
      return;
    }

    setState(() {
      _appLockSelectionSummary = result;
      _appLockSelectionPreviewRevision++;
    });

    AppAnalytics.lockedAppsSelectionSaved(result.totalCount);
    await _completeOnboarding();
    await _ensureAppLockReadyIfNeeded();
    if (!mounted) return;

    if (result.totalCount == 0) {
      _snack("No apps selected.");
    } else {
      _snack("Apps locked.");
    }
  }

  static const String _feedbackEmail = "aimlessoul.apps@gmail.com";

  Future<void> _onPrivacyPolicy() async {
    AppAnalytics.privacyPolicyTapped();
    await LegalLinks.openPrivacyPolicy(context);
  }

  Future<void> _onTermsOfUse() async {
    await LegalLinks.openTermsOfUse(context);
  }

  Future<void> _onFeedback() async {
    AppAnalytics.feedbackOpened();

    final uri = Uri(
      scheme: "mailto",
      path: _feedbackEmail,
      queryParameters: const {
        "subject": "ChessUnlock Feedback",
        "body": "We value your feedback.\n"
            "Please let us know what we can improve.",
      },
    );

    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        _snack("Couldn't open email app. Please email $_feedbackEmail.");
      }
    } catch (_) {
      _snack("Couldn't open email app. Please email $_feedbackEmail.");
    }
  }

  Future<void> _openPremiumPaywall() async {
    unawaited(_premiumAccess.loadOffering());
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
          builder: (_) => PaywallScreen(access: _premiumAccess)),
    );
  }

  Future<void> _onThemeModeChangedFromSettings(AppThemeMode mode) async {
    final changed = mode != widget.themeMode;
    await widget.onThemeModeChanged(mode);
    if (changed) {
      AppAnalytics.themeChanged(
        switch (mode) {
          AppThemeMode.dark => "dark",
          AppThemeMode.light => "light",
          AppThemeMode.system => "system",
        },
      );
    }
  }

  void _selectTab(int index) {
    final previousTab = _tab;
    if (_tab == 1 && index != 1) {
      _extraPuzzleMode = false;
      _resetPremiumPuzzleActionState(notify: false);
    }
    setState(() => _tab = index);
    if (index != previousTab) {
      _logScreenViewedForTab(index);
    }
    if (index == 1 && previousTab != 1) {
      _ensureFreshPuzzleWhenOpeningPuzzleTab();
    }
  }

  void _goHome() => _selectTab(0);
  void _goPuzzle() => _selectTab(1);
  void _goSettings() => _selectTab(2);

  void _logScreenViewedForTab(int index) {
    switch (index) {
      case 0:
        AppAnalytics.homeScreenViewed();
      case 1:
        AppAnalytics.puzzleScreenViewed();
      case 2:
        AppAnalytics.settingsScreenViewed();
    }
  }

  // =========================
  // UI
  // =========================
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final timedUnlockActive =
        !_lockEnabled && !_indefiniteUnlock && _unlockRemaining > Duration.zero;

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
          child: NativeAdScope(
        enabled: _premiumStatusReady && !_adFree,
        child: IndexedStack(
          index: _tab,
          children: [
            HomeTab(
              active: _tab == 0,
              prewarmBanner: false,
              adsDisabled: !_premiumStatusReady || _adFree,
              lockEnabled: _lockEnabled,
              indefiniteUnlock: _indefiniteUnlock,
              unlockRemaining: _unlockRemaining,
              lockedPackages: _lockedPackages,
              lockedSelectionCount: _lockedSelectionCount,
              lockedSelectionSummaryLines: _lockedSelectionSummaryLines,
              lockedSelectionPreviewRevision: _appLockSelectionPreviewRevision,
              difficulty: _effectiveDifficulty,
              solved: _canUnlockApps,
              timedUnlockActive: timedUnlockActive,
              statSolved: _statSolved,
              statBestRating: _statBestRating,
              accuracyPct: _accuracyPct,
              iconsByPkg: _iconsByPkg,
              emergencyUnlockRemaining: _emergencyUnlock.remainingToday,
              emergencyUnlockMinutes: _emergencyUnlock.unlockMinutes,
              emergencyUnlockActiveRemaining:
                  _homeEmergencyUnlockActiveRemaining,
              emergencyUnlockBusy: _homeEmergencyUnlockBusy,
              onEmergencyUnlock: () {
                unawaited(_onEmergencyUnlockFromHome());
              },
              onEditLockedApps: () {
                AppAnalytics.editLockedAppsTapped();
                unawaited(_openAppPicker());
              },
              showNativeSelectionPreview: _appLock.usesNativeAppPicker,
              onBreakTime: () {
                if (!_canUnlockApps) {
                  AppAnalytics.solvePuzzleToUnlockTapped();
                }
                unawaited(_showBreakTimePicker());
              },
              onSolveMorePuzzles: _openPracticePuzzleFromHome,
              onOpenDifficulty: () {
                _goSettings();
                _snack("Change difficulty in Settings.");
              },
            ),
            PuzzleTab(
              active: _tab == 1,
              prewarmBanner: false,
              adsDisabled: !_premiumStatusReady || _adFree,
              puzzle: _puzzle,
              loading: _loadingPuzzle,
              loadError: _loadError,
              onRetry: () => _queuePuzzleRefresh(
                  _extraPuzzleMode ? "extra" : "retry"),
              sideToMoveLabel: _sideToMoveLabel,
              solved: _solved,
              canUnlockApps: _canUnlockApps,
              canUserMove: _canUserMove,
              userPlaysBlack: _userPlaysBlack,
              isChecking: _isChecking,
              waitingForOpponent: _waitingForOpponent,
              lastMoveSquares: _lastMoveSquares,
              replyAnimation: _replyAnimation,
              premium: _premiumStatusReady && _adFree,
              hintEnabled: _hintAvailable,
              hintStatusLabel:
                  _puzzleActionStatusLabel(_RewardedPuzzleAction.hint),
              onHint: _onHintPressed,
              skipEnabled: _skipAvailable,
              skipStatusLabel:
                  _puzzleActionStatusLabel(_RewardedPuzzleAction.skip),
              onSkip: _onSkipPressed,
              onUnlockApps: () {
                unawaited(_openUnlockAppsFlow());
              },
              hintFromSquare: _hintFromSquare,
              hintBlinkOn: _hintBlinkOn,
              boardController: _boardController,
            ),
            SettingsTab(
              active: _tab == 2,
              prewarmBanner: false,
              adsDisabled: !_premiumStatusReady || _adFree,
              lockEnabled: _lockEnabled,
              indefiniteUnlock: _indefiniteUnlock,
              unlockRemaining: _unlockRemaining,
              isPremium: _isPremium,
              isLite: _premiumAccess.hasLite,
              difficulty: _effectiveDifficulty,
              themeMode: widget.themeMode,
              onThemeModeChanged: _onThemeModeChangedFromSettings,
              onLockToggle: _onLockToggleFromSettings,
              onOpenDifficulty: _openDifficultyPicker,
              onOpenPremium: _openPremiumPaywall,
              onPrivacyPolicy: _onPrivacyPolicy,
              onTermsOfUse: _onTermsOfUse,
              onAdPrivacyChoices:
                  AdConsentService.instance.privacyOptionsRequired
                      ? _onAdPrivacyChoices
                      : null,
              onFeedback: _onFeedback,
            ),
          ],
        ),
      )),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (blockingPausedMessage(_blockingPausedIssue) != null)
            MaterialBanner(
              key: const ValueKey('blockingPausedBanner'),
              content: Text(blockingPausedMessage(_blockingPausedIssue)!),
              actions: [
                TextButton(
                  onPressed: _fixBlockingPausedIssue,
                  child: const Text('Fix'),
                ),
              ],
            )
          else if (_watcherStartFailed)
            MaterialBanner(
              content: const Text(
                'App locking is not running. Keep ChessUnlock open and tap Retry.',
              ),
              actions: [
                TextButton(
                  onPressed: _queueAppLockReconciliation,
                  child: const Text('Retry'),
                ),
              ],
            ),
          PremiumNavBar(
            index: _tab,
            onChanged: _selectTab,
          ),
        ],
      ),
    );
  }
}

class _UnlockDurationWheelPicker extends StatelessWidget {
  const _UnlockDurationWheelPicker({
    required this.freeLimitMinutes,
    required this.isPremium,
    required this.scrollController,
    required this.onChanged,
    required this.onLockedTap,
  });

  final int freeLimitMinutes;
  final bool isPremium;
  final FixedExtentScrollController scrollController;
  final ValueChanged<int> onChanged;
  final VoidCallback onLockedTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return CupertinoTheme(
      data: CupertinoThemeData(
        brightness: Theme.of(context).brightness,
        textTheme: CupertinoTextThemeData(
          pickerTextStyle: TextStyle(
            color: cs.onSurface,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      child: CupertinoPicker(
        itemExtent: 42,
        magnification: 1.08,
        squeeze: 1.15,
        useMagnifier: true,
        scrollController: scrollController,
        onSelectedItemChanged: (i) =>
            onChanged(PremiumAccessService.unlockMinuteOptions[i]),
        children: List.generate(
          PremiumAccessService.unlockMinuteOptions.length,
          (i) {
            final minutes = PremiumAccessService.unlockMinuteOptions[i];
            final locked = !isPremium && minutes > freeLimitMinutes;
            final textStyle = TextStyle(
              color: locked
                  ? cs.onSurfaceVariant.withValues(alpha: 0.55)
                  : cs.onSurface,
              fontSize: 20,
              fontWeight: FontWeight.w600,
            );

            return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: locked ? onLockedTap : null,
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        PremiumAccessService.formatUnlockMinutes(minutes),
                        style: textStyle,
                      ),
                      if (locked) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.lock_rounded,
                          size: 16,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          "Premium",
                          style: Theme.of(context)
                              .textTheme
                              .labelMedium
                              ?.copyWith(
                                color:
                                    cs.onSurfaceVariant.withValues(alpha: 0.62),
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ],
                    ],
                  ),
                ));
          },
        ),
      ),
    );
  }
}

enum _RewardedAdResult {
  completed,
  dismissedAfterReward,
  dismissedBeforeReward,
  unavailable,
  failedToShow,
}

enum _RewardedPuzzleAction {
  hint,
  skip,
}

enum _PuzzleSolvedChoice {
  solveMore,
  unlockApps,
}
