import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:advanced_chess_board/advanced_chess_board.dart';
import 'package:advanced_chess_board/chess_board_controller.dart';
import 'package:advanced_chess_board/models/enums.dart';
import 'package:flutter/foundation.dart' hide Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'services/premium_access_service.dart';
import 'services/ad_units.dart';
import 'widgets/native_ad_slot.dart';
export 'widgets/native_ad_slot.dart';
import 'legal_links.dart';

class ChessPuzzle {
  final String id;
  final int rating;
  final String type;
  final String fen;
  final List<String> solutionUci;

  const ChessPuzzle({
    required this.id,
    required this.rating,
    required this.type,
    required this.fen,
    required this.solutionUci,
  });
}

/// Theme modes shared with main.dart
enum AppThemeMode { system, dark, light }

String titleCase(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// A Lichess puzzle theme as people read it: "mateIn2" -> "Mate in 2",
/// "advancedPawn" -> "Advanced pawn".
String puzzleThemeLabel(String theme) {
  if (theme.isEmpty) return theme;
  if (theme.toLowerCase() == "xrayattack") return "X-ray attack";
  final words = theme
      .replaceAllMapped(RegExp(r"(?<=[a-z])(?=[A-Z0-9])"), (_) => " ")
      .toLowerCase();
  return titleCase(words);
}

String getDifficultyDisplayName(String difficulty) {
  return switch (difficulty.toLowerCase()) {
    // Internal level below Easiest; never offered in the difficulty list.
    "beginner" => "Easiest",
    "easiest" => "Easiest (900)",
    "easier" => "Easier (1200)",
    "normal" => "Normal (1500)",
    "harder" => "Harder (1800)",
    "hardest" => "Hardest (2100)",
    _ => titleCase(difficulty),
  };
}

const int _maxIconPngBytes = 512 * 1024;

Uint8List? decodeIconPngBase64(String b64) {
  final normalized = b64.trim();
  if (normalized.isEmpty) return null;

  final padding = normalized.endsWith("==")
      ? 2
      : normalized.endsWith("=")
          ? 1
          : 0;
  final estimatedBytes = max(0, ((normalized.length * 3) ~/ 4) - padding);
  if (estimatedBytes > _maxIconPngBytes) return null;

  try {
    final bytes = base64Decode(normalized);
    if (bytes.length > _maxIconPngBytes) return null;
    return bytes;
  } catch (_) {
    return null;
  }
}

String formatRemaining(Duration d) {
  var secs = d.inSeconds;
  if (secs < 0) secs = 0;

  if (secs >= 3600) {
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    return "${h}h ${m}m";
  } else {
    final m = secs ~/ 60;
    final s = secs % 60;
    return "${m}m ${s.toString().padLeft(2, '0')}s";
  }
}

// =========================
// Bottom nav
// =========================
class PremiumNavBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;

  const PremiumNavBar({
    super.key,
    required this.index,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(22),
            border:
                Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
            boxShadow: [
              BoxShadow(
                blurRadius: 18,
                spreadRadius: 0,
                color: Colors.black.withValues(
                    alpha: Theme.of(context).brightness == Brightness.dark
                        ? 0.35
                        : 0.10),
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: NavigationBar(
            height: 64,
            selectedIndex: index,
            onDestinationSelected: onChanged,
            backgroundColor: Colors.transparent,
            elevation: 0,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.grid_view_rounded),
                selectedIcon: Icon(Icons.grid_view_rounded),
                label: "Home",
              ),
              NavigationDestination(
                icon: Icon(Icons.extension_rounded),
                selectedIcon: Icon(Icons.extension_rounded),
                label: "Puzzle",
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_rounded),
                selectedIcon: Icon(Icons.settings_rounded),
                label: "Settings",
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ScreenAdHeader extends StatelessWidget {
  final String title;
  final bool active;
  final bool prewarmBanner;
  final bool adsDisabled;
  final String screenName;

  /// Keep the puzzle ad's space even with no ad. Off for Premium users,
  /// who never see ads.
  final bool reserveAdSpace;

  const ScreenAdHeader({
    super.key,
    required this.title,
    required this.active,
    this.prewarmBanner = false,
    this.adsDisabled = false,
    required this.screenName,
    this.reserveAdSpace = true,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 2),
        Text(
          title,
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 8),
        if (screenName == 'puzzle' && (reserveAdSpace || !adsDisabled))
          // Keep the ad's space even when no ad loads, so the puzzle stays
          // in the same place and never jumps. Premium users have no space.
          SizedBox(
            key: const ValueKey('puzzle-ad-space'),
            height: NativeAdSlot.compactHeight,
            width: double.infinity,
            child: adsDisabled
                ? null
                : NativeAdSlot(
                    key: ValueKey('native-ad-slot-$screenName'),
                    placement: NativePlacement.puzzle,
                    active: active,
                  ),
          )
        else if (!adsDisabled &&
            screenName != 'home' &&
            screenName != 'settings')
          NativeAdSlot(
            key: ValueKey('native-ad-slot-$screenName'),
            placement: NativePlacement.settings,
            active: active,
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}

// =========================
// HOME TAB
// =========================
typedef OnboardingAnswerSelected = Future<void> Function(
  String key,
  String answer,
);

class OnboardingFlow extends StatefulWidget {
  final OnboardingAnswerSelected onAnswerSelected;

  /// Called with the page's index and name each time a page is shown.
  final void Function(int index, String name)? onPageViewed;
  final Future<void> Function() onPermissionContinue;

  const OnboardingFlow({
    super.key,
    required this.onAnswerSelected,
    this.onPageViewed,
    required this.onPermissionContinue,
  });

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  final PageController _pageController = PageController();
  final Map<String, String> _answers = {};
  int _page = 0;
  bool _busy = false;

  static const _pages = 4;
  static const _permissionPage = 2;

  /// Answer values saved for the level question. The app maps them to the
  /// first puzzle's difficulty.
  static const levelOptions = ["Beginner", "Intermediate", "Advanced"];
  static const _levelDescriptions = {
    "Beginner": "I'm new to chess or still learning tactics",
    "Intermediate": "I play sometimes and know the basic tricks",
    "Advanced": "I play a lot and like harder puzzles",
  };

  static const _pageNames = [
    "welcome",
    "level",
    "permission",
    "ready",
  ];

  bool get _isQuestionPage => _questionKeyForPage(_page) != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onPageViewed?.call(0, _pageNames[0]);
    });
  }

  bool get _canContinue {
    final key = _questionKeyForPage(_page);
    return key == null || _answers.containsKey(key);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_busy || !_canContinue) return;

    if (_page == _permissionPage) {
      setState(() => _busy = true);
      await widget.onPermissionContinue();
      if (!mounted) return;
      setState(() => _busy = false);
    }

    if (_page == _pages - 1) {
      Navigator.pop(context, true);
      return;
    }

    await _pageController.animateToPage(
      _page + 1,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _back() async {
    if (_busy || _page == 0) return;
    await _pageController.animateToPage(
      _page - 1,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _selectAnswer(String key, String answer) async {
    setState(() => _answers[key] = answer);
    await widget.onAnswerSelected(key, answer);
  }

  String? _questionKeyForPage(int page) {
    return switch (page) {
      1 => "level",
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0B0F0D);
    const card = Color(0xFF151A17);
    const secondaryCard = Color(0xFF1E2420);
    const green = Color(0xFF43D66E);
    const text = Color(0xFFF4F7F5);
    const muted = Color(0xFF8F9B94);

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            child: Column(
              children: [
                Row(
                  children: [
                    if (_page > 0)
                      IconButton(
                        onPressed: _busy ? null : _back,
                        icon: const Icon(Icons.arrow_back_rounded),
                        color: text,
                        tooltip: "Back",
                      )
                    else
                      const SizedBox(width: 48, height: 48),
                    Expanded(
                      child: _OnboardingProgress(
                        page: _page,
                        pages: _pages,
                        color: green,
                        trackColor: secondaryCard,
                      ),
                    ),
                    const SizedBox(width: 48, height: 48),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    physics: const NeverScrollableScrollPhysics(),
                    onPageChanged: (page) {
                      setState(() => _page = page);
                      widget.onPageViewed?.call(page, _pageNames[page]);
                    },
                    children: [
                      const _OnboardingCopyPage(
                        icon: Icons.lock_open_rounded,
                        title: "Welcome to ChessUnlock",
                        subtitle: "Small puzzles, real progress",
                        body:
                            "Lock the apps that distract you and unlock them by solving a quick chess puzzle. Each time you reach for your phone becomes a small chess rep that builds pattern recognition and calculation over time.",
                        textColor: text,
                        mutedColor: muted,
                        accentColor: green,
                      ),
                      _QuestionPage(
                        question: "How well do you play chess?",
                        hint:
                            "Your first puzzles start here and get harder as you solve them.",
                        options: levelOptions,
                        descriptions: _levelDescriptions,
                        selected: _answers["level"],
                        onSelected: (answer) => _selectAnswer("level", answer),
                        textColor: text,
                        mutedColor: muted,
                        cardColor: card,
                        selectedColor: green,
                      ),
                      _OnboardingCopyPage(
                        icon: defaultTargetPlatform == TargetPlatform.iOS
                            ? Icons.ios_share_rounded
                            : Icons.security_rounded,
                        title: defaultTargetPlatform == TargetPlatform.iOS
                            ? "Enable Screen Time Permission"
                            : "Enable Usage Access",
                        body: defaultTargetPlatform == TargetPlatform.iOS
                            ? "Why we need this: ChessUnlock uses Screen Time permission to let you choose distracting apps and lock them until you solve a puzzle.\n\nYour selected apps are used for the locking feature, not to spy on your personal content."
                            : "Why we need this: ChessUnlock uses Usage Access to recognize when a protected app is opened so it can guide you back to a chess puzzle.\n\nUsage Access only tells ChessUnlock which app is in the foreground. It does not let ChessUnlock read messages, photos, or in-app content.",
                        textColor: text,
                        mutedColor: muted,
                        accentColor: green,
                      ),
                      const _OnboardingCopyPage(
                        icon: Icons.check_circle_rounded,
                        title: "You're ready.",
                        body:
                            "Now choose the apps you want ChessUnlock to protect. First-time setup does not require solving a puzzle.",
                        textColor: text,
                        mutedColor: muted,
                        accentColor: green,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy || (_isQuestionPage && !_canContinue)
                      ? null
                      : _next,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 56),
                    backgroundColor: green,
                    foregroundColor: const Color(0xFF06110A),
                    disabledBackgroundColor: secondaryCard,
                    disabledForegroundColor: muted,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Color(0xFF06110A),
                          ),
                        )
                      : Text(
                          switch (_page) {
                            0 => "Get started",
                            3 => "Choose apps",
                            _ => "Continue",
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OnboardingProgress extends StatelessWidget {
  final int page;
  final int pages;
  final Color color;
  final Color trackColor;

  const _OnboardingProgress({
    required this.page,
    required this.pages,
    required this.color,
    required this.trackColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < pages; i++)
          Expanded(
            child: Container(
              height: 4,
              margin: EdgeInsets.only(right: i == pages - 1 ? 0 : 6),
              decoration: BoxDecoration(
                color: i <= page ? color : trackColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
      ],
    );
  }
}

class _OnboardingCopyPage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String body;
  final Color textColor;
  final Color mutedColor;
  final Color accentColor;

  const _OnboardingCopyPage({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.body,
    required this.textColor,
    required this.mutedColor,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: max(0.0, constraints.maxHeight - 48),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 74,
                    height: 74,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(
                        color: accentColor.withValues(alpha: 0.28),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accentColor.withValues(alpha: 0.16),
                          blurRadius: 34,
                          offset: const Offset(0, 18),
                        ),
                      ],
                    ),
                    child: Icon(icon, color: accentColor, size: 34),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          color: textColor,
                          fontWeight: FontWeight.w900,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: accentColor,
                            fontWeight: FontWeight.w800,
                          ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 14),
                  Text(
                    body,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: mutedColor,
                          height: 1.45,
                          fontWeight: FontWeight.w600,
                        ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuestionPage extends StatelessWidget {
  final String question;
  final String? hint;
  final List<String> options;
  final Map<String, String> descriptions;
  final String? selected;
  final ValueChanged<String> onSelected;
  final Color textColor;
  final Color mutedColor;
  final Color cardColor;
  final Color selectedColor;

  const _QuestionPage({
    required this.question,
    this.hint,
    required this.options,
    this.descriptions = const {},
    required this.selected,
    required this.onSelected,
    required this.textColor,
    required this.mutedColor,
    required this.cardColor,
    required this.selectedColor,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                question,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w900,
                    ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 8),
                Text(
                  hint!,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: mutedColor,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                ),
              ],
              const SizedBox(height: 22),
              ...options.map((option) {
                final isSelected = selected == option;
                final description = descriptions[option];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    onTap: () => onSelected(option),
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 15,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? selectedColor.withValues(alpha: 0.14)
                            : cardColor,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isSelected
                              ? selectedColor.withValues(alpha: 0.8)
                              : Colors.white.withValues(alpha: 0.08),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.22),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  option,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(
                                        color: textColor,
                                        fontWeight: FontWeight.w800,
                                      ),
                                ),
                                if (description != null) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    description,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: mutedColor,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Icon(
                            isSelected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            color: isSelected ? selectedColor : mutedColor,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}

// Keep Home and Settings compact without changing padding inside controls.
const _mainScreenCardPadding =
    EdgeInsets.symmetric(horizontal: 16, vertical: 12);
const _mainScreenCardGap = 6.0;
const _mainScreenSectionGap = 10.0;

class HomeTab extends StatelessWidget {
  final bool active;
  final bool prewarmBanner;
  final bool adsDisabled;
  final bool lockEnabled;
  final bool indefiniteUnlock;
  final Duration unlockRemaining;
  final Set<String> lockedPackages;
  final int lockedSelectionCount;
  final List<String> lockedSelectionSummaryLines;
  final int lockedSelectionPreviewRevision;

  final String difficulty;
  final bool solved;
  final bool timedUnlockActive;

  final int statSolved;
  final int statBestRating;
  final double accuracyPct;

  final Map<String, Uint8List> iconsByPkg;

  final int emergencyUnlockRemaining;
  final int emergencyUnlockMinutes;
  final Duration emergencyUnlockActiveRemaining;
  final bool emergencyUnlockBusy;
  final VoidCallback onEmergencyUnlock;
  final VoidCallback onEditLockedApps;
  final bool showNativeSelectionPreview;
  final VoidCallback onBreakTime;
  final VoidCallback onSolveMorePuzzles;
  final VoidCallback onOpenDifficulty;

  const HomeTab({
    super.key,
    required this.active,
    required this.prewarmBanner,
    required this.adsDisabled,
    required this.lockEnabled,
    required this.indefiniteUnlock,
    required this.unlockRemaining,
    required this.lockedPackages,
    required this.lockedSelectionCount,
    required this.lockedSelectionSummaryLines,
    required this.lockedSelectionPreviewRevision,
    required this.difficulty,
    required this.solved,
    required this.timedUnlockActive,
    required this.statSolved,
    required this.statBestRating,
    required this.accuracyPct,
    required this.iconsByPkg,
    required this.emergencyUnlockRemaining,
    this.emergencyUnlockMinutes = 1,
    required this.emergencyUnlockActiveRemaining,
    required this.emergencyUnlockBusy,
    required this.onEmergencyUnlock,
    required this.onEditLockedApps,
    required this.showNativeSelectionPreview,
    required this.onBreakTime,
    required this.onSolveMorePuzzles,
    required this.onOpenDifficulty,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isActive = lockEnabled;

    final statusText = isActive ? "Active" : "Inactive";

    final countdownText = isActive
        ? null
        : (indefiniteUnlock
            ? "Turn Lock ON in Settings"
            : "Apps will be locked in: ${formatRemaining(unlockRemaining)}");
    final primaryAction = timedUnlockActive ? onSolveMorePuzzles : onBreakTime;
    final primaryActionLabel = timedUnlockActive
        ? "Solve more puzzles"
        : solved
            ? "Choose unlock time"
            : "Solve puzzle to unlock apps";

    final lockedList = lockedPackages.toList()..sort();
    final hasAndroidLockedApps = lockedPackages.isNotEmpty;
    final showNativeLockedPreview = showNativeSelectionPreview &&
        !hasAndroidLockedApps &&
        lockedSelectionCount > 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ScreenAdHeader(
            title: "Home",
            active: active,
            prewarmBanner: prewarmBanner,
            adsDisabled: adsDisabled,
            screenName: "home",
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatusDot(active: isActive),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  "Status",
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelLarge
                                      ?.copyWith(
                                        color: cs.onSurfaceVariant,
                                      ),
                                ),
                                const Spacer(),
                                Pill(text: statusText, active: isActive),
                              ],
                            ),
                            if (countdownText != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                countdownText,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(
                                      color: cs.onSurface,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            InkWell(
                              onTap: onOpenDifficulty,
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Icon(Icons.tune_rounded,
                                        size: 18, color: cs.onSurfaceVariant),
                                    const SizedBox(width: 8),
                                    Text(
                                      "Difficulty",
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                              color: cs.onSurfaceVariant),
                                    ),
                                    const Spacer(),
                                    Flexible(
                                      child: Text(
                                        getDifficultyDisplayName(difficulty),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                                fontWeight: FontWeight.w700),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(Icons.chevron_right_rounded,
                                        color: cs.onSurfaceVariant),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: _mainScreenCardGap),
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Your stats",
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: StatChip(
                              label: "Solved",
                              value: "$statSolved",
                              icon: Icons.check_circle_rounded,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: StatChip(
                              label: "Best",
                              value:
                                  statBestRating > 0 ? "$statBestRating" : "—",
                              icon: Icons.star_rounded,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: StatChip(
                              label: "Accuracy",
                              value:
                                  "${accuracyPct.isFinite ? accuracyPct.round() : 0}%",
                              icon: Icons.insights_rounded,
                              warning: statSolved > 0 &&
                                  accuracyPct.isFinite &&
                                  accuracyPct < 80,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: _mainScreenCardGap),
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                              child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Locked apps',
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelLarge
                                      ?.copyWith(color: cs.onSurfaceVariant)),
                              Text('$lockedSelectionCount selected',
                                  style:
                                      Theme.of(context).textTheme.labelSmall),
                            ],
                          )),
                          Flexible(
                              flex: 2,
                              child: Center(
                                  child: EmergencyUnlockButton(
                                compact: true,
                                remaining: emergencyUnlockRemaining,
                                minutes: emergencyUnlockMinutes,
                                activeRemaining: emergencyUnlockActiveRemaining,
                                busy: emergencyUnlockBusy,
                                onTap: onEmergencyUnlock,
                              ))),
                          Expanded(
                              child: Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4)),
                              onPressed: onEditLockedApps,
                              child: const Text('Edit'),
                            ),
                          )),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (lockedSelectionCount == 0)
                        Text(
                          "No apps selected yet.",
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                        )
                      else if (showNativeLockedPreview)
                        IosLockedSelectionPreview(
                          selectionCount: lockedSelectionCount,
                          summaryLines: lockedSelectionSummaryLines,
                          revision: lockedSelectionPreviewRevision,
                        )
                      else
                        LayoutBuilder(
                          builder: (context, constraints) {
                            const pill = 38.0;
                            const gap = 7.0;

                            final maxPills =
                                ((constraints.maxWidth + gap) / (pill + gap))
                                    .floor()
                                    .clamp(1, 50);

                            final total = lockedList.length;

                            List<String> showPkgs;
                            int overflow;

                            if (total <= maxPills) {
                              showPkgs = lockedList;
                              overflow = 0;
                            } else {
                              final take = max(0, maxPills - 1);
                              showPkgs = lockedList.take(take).toList();
                              overflow = total - take;
                            }

                            return Row(
                              children: [
                                for (int i = 0; i < showPkgs.length; i++)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      right: (i == showPkgs.length - 1 &&
                                              overflow == 0)
                                          ? 0
                                          : gap,
                                    ),
                                    child: AppIconPill(
                                      iconBytes: iconsByPkg[showPkgs[i]],
                                      fallbackText:
                                          _initialsFromPackage(showPkgs[i]),
                                    ),
                                  ),
                                if (overflow > 0)
                                  AppIconPill(
                                    iconBytes: null,
                                    fallbackText: "+$overflow",
                                  ),
                              ],
                            );
                          },
                        ),
                    ],
                  ),
                ),
                if (!adsDisabled)
                  NativeAdSlot(placement: NativePlacement.home, active: active),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: primaryAction,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.timer_rounded),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      primaryActionLabel,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  String _initialsFromPackage(String pkg) {
    final short = pkg.split('.').last;
    if (short.isEmpty) return "?";
    return short.length <= 2
        ? short.toUpperCase()
        : short.substring(0, 2).toUpperCase();
  }
}

class EmergencyUnlockButton extends StatelessWidget {
  final bool compact;
  final int remaining;
  final int minutes;
  final Duration activeRemaining;
  final bool busy;
  final VoidCallback onTap;

  const EmergencyUnlockButton({
    super.key,
    this.compact = false,
    required this.remaining,
    this.minutes = 1,
    required this.activeRemaining,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final safeRemaining = max(0, remaining);
    final isActive = activeRemaining > Duration.zero;
    final activeSeconds = isActive ? max(1, activeRemaining.inSeconds) : 0;
    final canUse = safeRemaining > 0 && !isActive && !busy;
    final badgeText = isActive
        ? _formatActiveRemaining(activeSeconds)
        : busy
            ? "..."
            : "$safeRemaining left";

    return Semantics(
      button: true,
      enabled: canUse,
      label: isActive
          ? "Emergency unlock active, $badgeText remaining"
          : "Emergency unlock, ${minutes == 1 ? "1 minute" : "$minutes minutes"}, "
              "$safeRemaining remaining",
      child: OutlinedButton(
        onPressed: canUse ? onTap : null,
        style: OutlinedButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: Size(0, compact ? 44 : 34),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          visualDensity: VisualDensity.compact,
          foregroundColor: cs.primary,
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.8)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        child: compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Emergency Unlock',
                      textAlign: TextAlign.center,
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(fontWeight: FontWeight.w900)),
                  Text(isActive ? badgeText : '$badgeText / $minutes min',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelSmall),
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.bolt_rounded, size: 16, color: cs.primary),
                  const SizedBox(width: 5),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Emergency",
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: canUse || isActive
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                      Text(
                        "$minutes min",
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w700,
                              height: 1.0,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 7),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: isActive
                          ? cs.primary.withValues(alpha: 0.16)
                          : cs.surfaceContainerHighest.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badgeText,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: isActive ? cs.primary : cs.onSurfaceVariant,
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  static String _formatActiveRemaining(int seconds) {
    final minutes = seconds ~/ 60;
    final secs = seconds % 60;
    return "$minutes:${secs.toString().padLeft(2, '0')}";
  }
}

class IosLockedSelectionPreview extends StatelessWidget {
  static const String _viewType = "chesslock/screen_time_selection_preview";

  final int selectionCount;
  final List<String> summaryLines;
  final int revision;

  const IosLockedSelectionPreview({
    super.key,
    required this.selectionCount,
    required this.summaryLines,
    required this.revision,
  });

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return NativeSelectionFallbackSummary(summaryLines: summaryLines);
    }

    return SizedBox(
      height: 46,
      width: double.infinity,
      child: UiKitView(
        key: ValueKey("$_viewType-$selectionCount-$revision"),
        viewType: _viewType,
        creationParams: <String, Object?>{
          "expectedCount": selectionCount,
          "revision": revision,
        },
        creationParamsCodec: const StandardMessageCodec(),
      ),
    );
  }
}

class NativeSelectionFallbackSummary extends StatelessWidget {
  final List<String> summaryLines;

  const NativeSelectionFallbackSummary({
    super.key,
    required this.summaryLines,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = summaryLines.isEmpty
        ? const <String>["Screen Time selections saved"]
        : summaryLines;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final line in lines)
              Container(
                constraints: const BoxConstraints(minHeight: 34),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: cs.secondaryContainer.withValues(alpha: 0.55),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.verified_user_rounded,
                      size: 16,
                      color: cs.onSecondaryContainer,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      line,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSecondaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// =========================
// PUZZLE TAB
// =========================
class PuzzleTab extends StatelessWidget {
  final bool active;
  final bool prewarmBanner;
  final bool adsDisabled;
  final ChessPuzzle? puzzle;
  final bool loading;
  final String? loadError;
  final VoidCallback? onRetry;

  final String sideToMoveLabel;
  final bool solved;
  final bool canUnlockApps;
  final bool canUserMove;
  final bool userPlaysBlack;
  final bool isChecking;

  /// The user's move was right and the opponent's reply is coming.
  final bool waitingForOpponent;

  /// From and to squares of the last move played, highlighted on the board.
  final List<String> lastMoveSquares;

  /// The opponent's reply, slid across the board.
  final BoardMoveAnimation? replyAnimation;

  /// Premium users never see ads, so the ad space is removed.
  final bool premium;

  // Hint/Skip
  final bool hintEnabled;
  final String hintStatusLabel;
  final VoidCallback onHint;

  final bool skipEnabled;
  final String skipStatusLabel;
  final VoidCallback onSkip;
  final VoidCallback onUnlockApps;

  final String? hintFromSquare;
  final bool hintBlinkOn;

  final ChessBoardController boardController;

  const PuzzleTab({
    super.key,
    required this.active,
    required this.prewarmBanner,
    required this.adsDisabled,
    required this.puzzle,
    required this.loading,
    required this.loadError,
    this.onRetry,
    required this.sideToMoveLabel,
    required this.solved,
    required this.canUnlockApps,
    required this.canUserMove,
    required this.userPlaysBlack,
    required this.isChecking,
    this.waitingForOpponent = false,
    this.lastMoveSquares = const [],
    this.replyAnimation,
    this.premium = false,
    required this.hintEnabled,
    required this.hintStatusLabel,
    required this.onHint,
    required this.skipEnabled,
    required this.skipStatusLabel,
    required this.onSkip,
    required this.onUnlockApps,
    required this.hintFromSquare,
    required this.hintBlinkOn,
    required this.boardController,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ScreenAdHeader(
            title: "Puzzle",
            active: active,
            prewarmBanner: prewarmBanner,
            adsDisabled: adsDisabled,
            screenName: "puzzle",
            reserveAdSpace: !premium,
          ),
          if (loadError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(loadError!, style: TextStyle(color: cs.error)),
                  ),
                  if (onRetry != null && !loading)
                    TextButton(
                      key: const ValueKey("puzzleRetryButton"),
                      onPressed: onRetry,
                      child: const Text("Retry"),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxBoardWidth = min(constraints.maxWidth, 460.0);
                final minBoard = min(maxBoardWidth, 160.0);
                final statusExtra =
                    puzzle != null && !canUserMove && !solved ? 22.0 : 0.0;
                final reservedHeight = 126.0 +
                    (puzzle != null ? 48.0 : 0.0) +
                    (canUnlockApps ? 42.0 : 0.0) +
                    statusExtra;
                final availableForBoard =
                    constraints.maxHeight - reservedHeight;
                final boardSize = min(
                  maxBoardWidth,
                  max(minBoard, availableForBoard),
                ).clamp(minBoard, maxBoardWidth).toDouble();

                return SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ConstrainedBox(
                    constraints:
                        BoxConstraints(minHeight: constraints.maxHeight),
                    child: Align(
                      // Centre the puzzle in the space below the ad, a
                      // little above the middle so it looks centred.
                      alignment: const Alignment(0, -0.3),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (puzzle != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHighest
                                      .withValues(alpha: 0.38),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: cs.outlineVariant
                                        .withValues(alpha: 0.42),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        puzzleThemeLabel(puzzle!.type),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              color: cs.onSurfaceVariant,
                                              fontWeight: FontWeight.w700,
                                            ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: cs.primary
                                              .withValues(alpha: 0.22),
                                        ),
                                        color:
                                            cs.primary.withValues(alpha: 0.10),
                                      ),
                                      child: Text(
                                        "Rating ${puzzle!.rating}",
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium
                                            ?.copyWith(
                                              color: cs.primary,
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          SizedBox.square(
                            dimension: boardSize,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: BoardWithHintOverlay(
                                    userPlaysBlack: userPlaysBlack,
                                    hintFromSquare: hintFromSquare,
                                    hintBlinkOn: hintBlinkOn,
                                    child: AdvancedChessBoard(
                                      controller: boardController,
                                      boardOrientation: userPlaysBlack
                                          ? PlayerColor.black
                                          : PlayerColor.white,
                                      enableMoves: canUserMove,
                                      highlightLastMove: false,
                                      highlightedSquares: lastMoveSquares,
                                      animatedMove: replyAnimation,
                                      moveAnimationDuration:
                                          const Duration(milliseconds: 400),
                                      lightSquareColor:
                                          const Color(0xFFE9E9E9),
                                      darkSquareColor:
                                          const Color(0xFF2D6B55),
                                    ),
                                  ),
                                ),
                                if (loading)
                                  // Over the board, so the board never moves.
                                  const Center(
                                    child: SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 3),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            sideToMoveLabel,
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (puzzle != null && !canUserMove && !solved) ...[
                            const SizedBox(height: 3),
                            Text(
                              isChecking && !waitingForOpponent
                                  ? "Checking…"
                                  : "Opponent's move…",
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: HintSkipButton(
                                  title: "Hint",
                                  enabled: hintEnabled,
                                  statusLabel: hintStatusLabel,
                                  onTap: onHint,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: HintSkipButton(
                                  title: "Skip",
                                  enabled: skipEnabled,
                                  statusLabel: skipStatusLabel,
                                  onTap: onSkip,
                                ),
                              ),
                            ],
                          ),
                          if (canUnlockApps) ...[
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              onPressed: onUnlockApps,
                              style: FilledButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: const Size(0, 38),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                              ),
                              icon:
                                  const Icon(Icons.lock_open_rounded, size: 18),
                              label: const Text("Unlock apps"),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class BoardWithHintOverlay extends StatelessWidget {
  final Widget child;
  final bool userPlaysBlack;
  final String? hintFromSquare;
  final bool hintBlinkOn;

  const BoardWithHintOverlay({
    super.key,
    required this.child,
    required this.userPlaysBlack,
    required this.hintFromSquare,
    required this.hintBlinkOn,
  });

  @override
  Widget build(BuildContext context) {
    if (hintFromSquare == null || !hintBlinkOn) return child;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = min(constraints.maxWidth, constraints.maxHeight);
        final sq = size / 8.0;

        final pos = _squareToOffset(hintFromSquare!, sq, userPlaysBlack);
        if (pos == null) return child;

        return Stack(
          children: [
            Positioned.fill(child: child),
            Positioned(
              left: pos.dx,
              top: pos.dy,
              width: sq,
              height: sq,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.45),
                    border: Border.all(
                      color: Colors.amber.withValues(alpha: 0.9),
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Offset? _squareToOffset(String sqName, double sqSize, bool flip) {
    if (sqName.length != 2) return null;
    final fileChar = sqName[0].toLowerCase();
    final rankChar = sqName[1];

    final file = "abcdefgh".indexOf(fileChar);
    final rank = int.tryParse(rankChar);
    if (file < 0 || rank == null || rank < 1 || rank > 8) return null;

    final x0 = file;
    final y0 = rank - 1;

    final x = flip ? (7 - x0) : x0;
    final y = flip ? y0 : (7 - y0);

    return Offset(x * sqSize, y * sqSize);
  }
}

class HintSkipButton extends StatelessWidget {
  final String title;
  final bool enabled;
  final String? statusLabel;
  final VoidCallback onTap;

  const HintSkipButton({
    super.key,
    required this.title,
    required this.enabled,
    this.statusLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final opacity = enabled ? 1.0 : 0.55;

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
        ),
        child: Opacity(
          opacity: opacity,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                title,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  statusLabel ?? (enabled ? "Tap to use" : "Please wait"),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsTab extends StatelessWidget {
  final bool active;
  final bool prewarmBanner;
  final bool adsDisabled;
  final bool lockEnabled;
  final bool indefiniteUnlock;
  final Duration unlockRemaining;
  final bool isPremium;

  /// Lite is active: Premium features, ads stay.
  final bool isLite;

  final String difficulty;

  final AppThemeMode themeMode;
  final Future<void> Function(AppThemeMode mode) onThemeModeChanged;
  final Future<void> Function(bool value) onLockToggle;
  final Future<void> Function() onOpenDifficulty;
  final VoidCallback onOpenPremium;

  final Future<void> Function() onPrivacyPolicy;
  final Future<void> Function() onTermsOfUse;
  final Future<void> Function()? onAdPrivacyChoices;
  final Future<void> Function() onFeedback;

  const SettingsTab({
    super.key,
    required this.active,
    required this.prewarmBanner,
    required this.adsDisabled,
    required this.lockEnabled,
    required this.indefiniteUnlock,
    required this.unlockRemaining,
    required this.isPremium,
    this.isLite = false,
    required this.difficulty,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.onLockToggle,
    required this.onOpenDifficulty,
    required this.onOpenPremium,
    required this.onPrivacyPolicy,
    required this.onTermsOfUse,
    this.onAdPrivacyChoices,
    required this.onFeedback,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final statusLine = lockEnabled
        ? "Active"
        : (indefiniteUnlock
            ? "Off (manual)"
            : "Off (${formatRemaining(unlockRemaining)} left)");

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ScreenAdHeader(
            title: "Settings",
            active: active,
            prewarmBanner: prewarmBanner,
            adsDisabled: adsDisabled,
            screenName: "settings",
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 28),
              children: [
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: SettingsRow(
                    icon: isPremium
                        ? Icons.verified_rounded
                        : Icons.workspace_premium_rounded,
                    title: isLite
                        ? "ChessUnlock Lite active"
                        : isPremium
                            ? "ChessUnlock Premium active"
                            : "Get ChessUnlock Premium",
                    subtitle: isLite
                        ? "Premium features with ads. Upgrade to remove ads"
                        : isPremium
                            ? "Premium features are unlocked"
                            : "Unlock premium features",
                    trailing: Icon(
                      isPremium
                          ? Icons.check_circle_rounded
                          : Icons.chevron_right_rounded,
                      color: isPremium ? cs.primary : cs.onSurfaceVariant,
                    ),
                    onTap: onOpenPremium,
                  ),
                ),
                const SizedBox(height: _mainScreenSectionGap),
                Text("Lock controls",
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: _mainScreenCardGap),
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: SettingsRow(
                    icon: Icons.lock_rounded,
                    title: "Lock",
                    subtitle: "Status: $statusLine",
                    trailing: Switch(
                      value: lockEnabled,
                      onChanged: (v) => onLockToggle(v),
                    ),
                    onTap: () => onLockToggle(!lockEnabled),
                  ),
                ),
                const SizedBox(height: _mainScreenSectionGap),
                Text("Puzzle settings",
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: _mainScreenCardGap),
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: SettingsRow(
                    icon: Icons.extension_rounded,
                    title: "Difficulty",
                    subtitle: isPremium
                        ? "Auto adjusts as you solve, or pick a level"
                        : "Adjusts as you solve. Premium can pick a level",
                    trailing: ConstrainedBox(
                        constraints: BoxConstraints(
                            maxWidth: min(
                                180, MediaQuery.sizeOf(context).width * 0.4)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!isPremium) ...[
                              Icon(Icons.lock_rounded,
                                  size: 18, color: cs.onSurfaceVariant),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                                child: Text(
                              getDifficultyDisplayName(difficulty),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )),
                            const SizedBox(width: 4),
                            Icon(Icons.chevron_right_rounded,
                                color: cs.onSurfaceVariant),
                          ],
                        )),
                    onTap: onOpenDifficulty,
                  ),
                ),
                if (!adsDisabled)
                  NativeAdSlot(
                    key: const ValueKey('native-ad-slot-settings'),
                    placement: NativePlacement.settings,
                    active: active,
                  ),
                const SizedBox(height: _mainScreenSectionGap),
                Text("Appearance",
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: _mainScreenCardGap),
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: SettingsRow(
                    icon: Icons.brightness_6_rounded,
                    title: "Theme",
                    subtitle: "Dark / Light / System",
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          switch (themeMode) {
                            AppThemeMode.dark => "Dark",
                            AppThemeMode.light => "Light",
                            AppThemeMode.system => "System",
                          },
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 4),
                        Icon(Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant),
                      ],
                    ),
                    onTap: () async {
                      final selected = await showModalBottomSheet<AppThemeMode>(
                        context: context,
                        showDragHandle: true,
                        isScrollControlled: true,
                        builder: (ctx) {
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
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    OverflowBar(
                                      alignment: MainAxisAlignment.spaceBetween,
                                      overflowAlignment:
                                          OverflowBarAlignment.end,
                                      spacing: 8,
                                      overflowSpacing: 8,
                                      children: [
                                        Text("Theme",
                                            style: Theme.of(ctx)
                                                .textTheme
                                                .titleMedium),
                                        TextButton(
                                            onPressed: () => Navigator.pop(ctx),
                                            child: const Text("Close")),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    ...AppThemeMode.values.map((m) {
                                      final isSel = m == themeMode;
                                      final label = switch (m) {
                                        AppThemeMode.system => "System",
                                        AppThemeMode.dark => "Dark",
                                        AppThemeMode.light => "Light",
                                      };
                                      return ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(label),
                                        trailing: isSel
                                            ? const Icon(Icons.check_rounded)
                                            : null,
                                        onTap: () => Navigator.pop(ctx, m),
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      );
                      if (selected != null) {
                        await onThemeModeChanged(selected);
                      }
                    },
                  ),
                ),
                const SizedBox(height: _mainScreenSectionGap),
                Text("Support",
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: _mainScreenCardGap),
                GlassCard(
                  padding: _mainScreenCardPadding,
                  child: Column(
                    children: [
                      SettingsRow(
                        icon: Icons.privacy_tip_rounded,
                        title: "Privacy Policy",
                        subtitle: "View our privacy policy",
                        trailing: Icon(Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant),
                        onTap: onPrivacyPolicy,
                      ),
                      Divider(
                          height: 8,
                          color: cs.outlineVariant.withValues(alpha: 0.35)),
                      SettingsRow(
                        icon: Icons.description_rounded,
                        title: "Terms of Use",
                        subtitle: "View our terms of use",
                        trailing: Icon(Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant),
                        onTap: onTermsOfUse,
                      ),
                      Divider(
                          height: 8,
                          color: cs.outlineVariant.withValues(alpha: 0.35)),
                      if (onAdPrivacyChoices != null) ...[
                        SettingsRow(
                          icon: Icons.tune_rounded,
                          title: "Ad privacy choices",
                          subtitle: "Manage your consent preferences",
                          trailing: Icon(Icons.chevron_right_rounded,
                              color: cs.onSurfaceVariant),
                          onTap: onAdPrivacyChoices!,
                        ),
                        Divider(
                            height: 8,
                            color: cs.outlineVariant.withValues(alpha: 0.35)),
                      ],
                      SettingsRow(
                        icon: Icons.feedback_rounded,
                        title: "Feedback",
                        subtitle: "Send feedback by email",
                        trailing: Icon(Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant),
                        onTap: onFeedback,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =========================
// App picker
// =========================
typedef FetchLaunchableApps = Future<List<Map<String, dynamic>>> Function();
typedef FetchLaunchableAppIcons = Future<List<Map<String, dynamic>>> Function(
  Set<String> packageNames,
);

class LaunchableApp {
  final String packageName;
  final String appName;
  final Uint8List? iconBytes;

  const LaunchableApp({
    required this.packageName,
    required this.appName,
    required this.iconBytes,
  });

  LaunchableApp copyWith({
    Uint8List? iconBytes,
  }) {
    return LaunchableApp(
      packageName: packageName,
      appName: appName,
      iconBytes: iconBytes ?? this.iconBytes,
    );
  }
}

class AppSelectionPage extends StatefulWidget {
  final Set<String> selected;
  final bool editingDisabled;
  final FetchLaunchableApps fetchApps;
  final FetchLaunchableAppIcons? fetchIcons;

  const AppSelectionPage({
    super.key,
    required this.selected,
    required this.editingDisabled,
    required this.fetchApps,
    this.fetchIcons,
  });

  @override
  State<AppSelectionPage> createState() => _AppSelectionPageState();
}

class _AppSelectionPageState extends State<AppSelectionPage> {
  late Set<String> _selected;

  bool _loading = true;
  String? _error;

  final TextEditingController _searchCtrl = TextEditingController();
  List<LaunchableApp> _apps = [];
  List<LaunchableApp> _filtered = [];
  int _iconDecodeGeneration = 0;

  @override
  void initState() {
    super.initState();
    _selected = {...widget.selected};
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_loadApps());
    });

    _searchCtrl.addListener(() {
      setState(() {
        _applyCurrentFilter();
      });
    });
  }

  @override
  void dispose() {
    _iconDecodeGeneration++;
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadApps() async {
    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    final totalStopwatch = Stopwatch()..start();
    final fetchStopwatch = Stopwatch()..start();
    _debugAppPicker("load start");

    try {
      final raw = await widget.fetchApps();
      fetchStopwatch.stop();
      if (!mounted) return;

      final iconBase64ByPkg = <String, String>{};
      final list = raw
          .map((m) {
            final pkg = (m["packageName"] ?? "").toString();
            final name = (m["appName"] ?? "").toString();
            final b64 = (m["iconPngBase64"] ?? "").toString();
            if (pkg.isNotEmpty && b64.isNotEmpty) {
              iconBase64ByPkg[pkg] = b64;
            }
            return LaunchableApp(
              packageName: pkg,
              appName: name,
              iconBytes: null,
            );
          })
          .where((a) => a.packageName.isNotEmpty)
          .toList();

      _iconDecodeGeneration++;
      final generation = _iconDecodeGeneration;
      setState(() {
        _apps = list;
        _applyCurrentFilter();
        _loading = false;
      });
      _debugAppPicker(
        "rows visible; count=${list.length} "
        "fetchMs=${fetchStopwatch.elapsedMilliseconds} "
        "totalMs=${totalStopwatch.elapsedMilliseconds}",
      );

      unawaited(
        _loadIconsAfterRowsVisible(
          packages: [for (final app in list) app.packageName],
          fallbackIconBase64ByPkg: iconBase64ByPkg,
          generation: generation,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = "Failed to load apps: $e";
        _loading = false;
      });
      _debugAppPicker(
        "load failed; fetchMs=${fetchStopwatch.elapsedMilliseconds} error=$e",
      );
    }
  }

  void _applyCurrentFilter() {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) {
      _filtered = _apps;
      return;
    }

    _filtered = _apps
        .where((a) =>
            a.appName.toLowerCase().contains(q) ||
            a.packageName.toLowerCase().contains(q))
        .toList();
  }

  Future<void> _decodeIconsProgressively(
    Map<String, String> iconBase64ByPkg, {
    required int generation,
  }) async {
    if (iconBase64ByPkg.isEmpty) return;

    final stopwatch = Stopwatch()..start();
    const batchSize = 10;
    var decodedInBatch = <String, Uint8List>{};
    var processed = 0;

    for (final entry in iconBase64ByPkg.entries) {
      if (!mounted || generation != _iconDecodeGeneration) return;

      final bytes = decodeIconPngBase64(entry.value);
      if (bytes != null) {
        decodedInBatch[entry.key] = bytes;
      }
      processed++;

      if (processed % batchSize == 0) {
        _applyDecodedIcons(decodedInBatch, generation: generation);
        decodedInBatch = <String, Uint8List>{};
        await Future<void>.delayed(Duration.zero);
      }
    }

    _applyDecodedIcons(decodedInBatch, generation: generation);
    _debugAppPicker(
      "icons decoded; requested=${iconBase64ByPkg.length} "
      "durationMs=${stopwatch.elapsedMilliseconds}",
    );
  }

  Future<void> _loadIconsAfterRowsVisible({
    required List<String> packages,
    required Map<String, String> fallbackIconBase64ByPkg,
    required int generation,
  }) async {
    final fetchIcons = widget.fetchIcons;
    if (fetchIcons == null) {
      await _decodeIconsProgressively(
        fallbackIconBase64ByPkg,
        generation: generation,
      );
      return;
    }

    if (packages.isEmpty) return;

    final stopwatch = Stopwatch()..start();
    const batchSize = 30;
    var loaded = 0;
    _debugAppPicker("icon fetch start; packages=${packages.length}");

    for (var start = 0; start < packages.length; start += batchSize) {
      if (!mounted || generation != _iconDecodeGeneration) return;

      final end = min(start + batchSize, packages.length);
      final batch = packages.sublist(start, end).toSet();
      try {
        final rawIcons = await fetchIcons(batch);
        if (!mounted || generation != _iconDecodeGeneration) return;

        final iconBase64ByPkg = <String, String>{};
        for (final rawIcon in rawIcons) {
          final pkg = (rawIcon["packageName"] ?? "").toString();
          final b64 = (rawIcon["iconPngBase64"] ?? "").toString();
          if (pkg.isNotEmpty && b64.isNotEmpty) {
            iconBase64ByPkg[pkg] = b64;
          }
        }

        loaded += iconBase64ByPkg.length;
        await _decodeIconsProgressively(
          iconBase64ByPkg,
          generation: generation,
        );
      } catch (error) {
        _debugAppPicker(
          "icon fetch batch failed; start=$start count=${batch.length} "
          "error=$error",
        );
      }

      await Future<void>.delayed(Duration.zero);
    }

    _debugAppPicker(
      "icon fetch end; decoded=$loaded packages=${packages.length} "
      "durationMs=${stopwatch.elapsedMilliseconds}",
    );
  }

  void _applyDecodedIcons(
    Map<String, Uint8List> decodedIcons, {
    required int generation,
  }) {
    if (!mounted ||
        decodedIcons.isEmpty ||
        generation != _iconDecodeGeneration) {
      return;
    }

    setState(() {
      _apps = [
        for (final app in _apps)
          decodedIcons.containsKey(app.packageName)
              ? app.copyWith(iconBytes: decodedIcons[app.packageName])
              : app,
      ];
      _applyCurrentFilter();
    });
  }

  void _debugAppPicker(String message) {
    if (!kDebugMode) return;
    debugPrint("[app-list][picker] $message");
  }

  String _initials(String name) {
    final t = name.trim();
    if (t.isEmpty) return "?";
    final parts = t.split(RegExp(r"\s+")).where((x) => x.isNotEmpty).toList();
    if (parts.length == 1) {
      final s = parts.first;
      return s.length <= 2 ? s.toUpperCase() : s.substring(0, 2).toUpperCase();
    }
    final a = parts[0];
    final b = parts[1];
    return (a.isNotEmpty ? a[0] : "") + (b.isNotEmpty ? b[0] : "");
  }

  Future<void> _saveSelectedApps() async {
    if (widget.editingDisabled) {
      Navigator.pop(context);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Lock selected apps?"),
        content: const Text(
          "Opening these apps will require you to solve one chess puzzle.\n"
          "You can change this anytime by solving a puzzle.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Lock Apps"),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true) return;
    Navigator.pop(context, _selected);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text("Locked apps (${_selected.length})"),
        actions: [
          TextButton(
            onPressed: _saveSelectedApps,
            child: const Text("Save"),
          )
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : Column(
                  children: [
                    if (widget.editingDisabled)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest
                                .withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                                color:
                                    cs.outlineVariant.withValues(alpha: 0.45)),
                          ),
                          child: const Text("Editing disabled."),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: "Search apps…",
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: _filtered.length,
                        itemBuilder: (context, i) {
                          final app = _filtered[i];
                          final pkg = app.packageName;
                          final checked = _selected.contains(pkg);

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Material(
                              color:
                                  cs.surfaceContainer.withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(20),
                              clipBehavior: Clip.antiAlias,
                              child: CheckboxListTile(
                                value: checked,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                checkboxShape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                onChanged: widget.editingDisabled
                                    ? null
                                    : (v) {
                                        setState(() {
                                          if (v == true) {
                                            _selected.add(pkg);
                                          } else {
                                            _selected.remove(pkg);
                                          }
                                        });
                                      },
                                title: Text(
                                  app.appName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                subtitle: Text(pkg,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                secondary: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerHighest
                                        .withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: cs.outlineVariant
                                          .withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Center(
                                    child: (app.iconBytes != null &&
                                            app.iconBytes!.isNotEmpty)
                                        ? ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            child: Image.memory(
                                              app.iconBytes!,
                                              width: 28,
                                              height: 28,
                                              fit: BoxFit.contain,
                                            ),
                                          )
                                        : Text(
                                            _initials(app.appName),
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w900),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
    );
  }
}

// =========================
// Reusable UI pieces
// =========================
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: cs.surfaceContainer.withValues(alpha: dark ? 0.92 : 0.98),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: 0.07)
              : cs.outlineVariant.withValues(alpha: 0.8),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.26 : 0.07),
            blurRadius: 26,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: child,
    );
  }
}

class StatusDot extends StatelessWidget {
  final bool active;
  const StatusDot({super.key, required this.active});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = active ? cs.primary : cs.onSurfaceVariant.withValues(alpha: 0.55);
    return Container(
      width: 12,
      height: 12,
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: c,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            blurRadius: 10,
            color: c.withValues(alpha: 0.35),
          ),
        ],
      ),
    );
  }
}

class Pill extends StatelessWidget {
  final String text;
  final bool active;

  const Pill({super.key, required this.text, required this.active});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = active
        ? cs.primary.withValues(alpha: 0.14)
        : cs.surfaceContainerHighest.withValues(alpha: 0.35);
    final fg = active ? cs.primary : cs.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.22)),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: fg,
              fontWeight: FontWeight.w800,
            ),
      ),
    );
  }
}

class AppIconPill extends StatelessWidget {
  final Uint8List? iconBytes;
  final String fallbackText;

  const AppIconPill({
    super.key,
    required this.iconBytes,
    required this.fallbackText,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
        border: Border.all(color: cs.primary.withValues(alpha: 0.12)),
      ),
      child: Center(
        child: (iconBytes != null && iconBytes!.isNotEmpty)
            ? ClipOval(
                child: Image.memory(
                  iconBytes!,
                  width: 24,
                  height: 24,
                  fit: BoxFit.contain,
                ),
              )
            : Text(
                fallbackText.isEmpty ? "?" : fallbackText,
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontWeight: FontWeight.w800),
                textAlign: TextAlign.center,
              ),
      ),
    );
  }
}

class StatChip extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final bool warning;

  const StatChip({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.warning = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.36)),
      ),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(icon, size: 18, color: cs.primary),
              if (warning)
                Positioned(
                  top: -3,
                  right: -3,
                  child: Container(
                    key: const ValueKey("accuracyWarningDot"),
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 1),
                Text(value,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: warning ? Colors.red : null,
                        )),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback onTap;

  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.primary.withValues(alpha: 0.16)),
              ),
              child: Icon(icon, color: cs.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

class ActionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  const ActionTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.40),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Icon(icon, color: cs.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

Future<void> openSubscriptionManagement(
    BuildContext context, PremiumAccessService access) async {
  final opened = await access.manageSubscription();
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Could not open subscriptions. Please try again or manage '
          'your subscription in the Play Store or App Store.'),
    ));
  }
}

class PaywallScreen extends StatelessWidget {
  final PremiumAccessService access;

  const PaywallScreen({super.key, required this.access});

  Future<void> _redeemCode(BuildContext context) async {
    var enteredCode = '';
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Redeem Code'),
        content: TextField(
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Access code'),
          onChanged: (value) => enteredCode = value,
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, enteredCode),
            child: const Text('Redeem'),
          ),
        ],
      ),
    );
    if (code != null && context.mounted) {
      await _perform(context, () => access.redeemCode(code));
    }
  }

  Future<void> _perform(
      BuildContext context, Future<String> Function() operation) async {
    final message = await operation();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: access,
        builder: (context, _) => _build(context),
      );

  Widget _build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text("Premium"),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                "ChessUnlock Premium",
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                "More control. No ads. Longer unlocks.",
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 16),
              GlassCard(
                child: Column(
                  children: [
                    const _PremiumFeatureRow(
                      icon: Icons.timer_rounded,
                      title:
                          "Unlock apps for up to ${PremiumAccessService.premiumUnlockMinutes} minutes",
                    ),
                    const SizedBox(height: 10),
                    const _PremiumFeatureRow(
                      icon: Icons.bolt_rounded,
                      title: "5 emergency 3-minute unlocks per day",
                    ),
                    const SizedBox(height: 10),
                    const _PremiumFeatureRow(
                      icon: Icons.block_rounded,
                      title: "No ads",
                    ),
                    const SizedBox(height: 10),
                    const _PremiumFeatureRow(
                      icon: Icons.tune_rounded,
                      title: "Choose puzzle difficulty",
                    ),
                    const SizedBox(height: 10),
                    _PremiumFeatureRow(
                      icon: Icons.lightbulb_rounded,
                      title:
                          "Hint and skip without ads, with a short ${PremiumAccessService.premiumPuzzleActionDelay.inSeconds}-second wait",
                    ),
                    const SizedBox(height: 10),
                    const _PremiumFeatureRow(
                      icon: Icons.favorite_rounded,
                      title: "Support ChessUnlock development",
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              GlassCard(
                child: Text(access.hasLite
                    ? 'Lite active. Premium removes ads'
                        '${access.monthlyPrice == null ? '' : ' for ${access.monthlyPrice} / month'}.'
                    : access.isPremium
                        ? 'Premium active'
                        : (access.monthlyPrice == null
                            ? 'Monthly subscription unavailable'
                            : '${access.monthlyPrice} / month')),
              ),
              const SizedBox(height: 16),
              Text(
                "Monthly subscription. Renews automatically until cancelled. "
                "Manage or cancel in your store subscription settings.",
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: access.busy
                    ? null
                    : access.hasLite
                        ? (access.monthlyPackage == null
                            ? null
                            : () => _perform(context, access.subscribe))
                        : access.hasSubscriptionPremium
                            ? () => openSubscriptionManagement(context, access)
                            : access.hasLocalOverride
                                ? null
                                : access.monthlyPackage == null
                                    ? null
                                    : () => _perform(context, access.subscribe),
                child: Text(access.hasLite
                    ? 'Upgrade to Premium'
                    : access.hasSubscriptionPremium
                        ? 'Manage Subscription'
                        : access.hasLocalOverride
                            ? 'Premium active (code)'
                            : 'Continue / Subscribe Monthly'),
              ),
              if (access.hasLite)
                TextButton(
                  onPressed: access.busy
                      ? null
                      : () => openSubscriptionManagement(context, access),
                  child: const Text('Manage Lite subscription'),
                ),
              if (access.liteForSale) ...[
                const SizedBox(height: 12),
                GlassCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'ChessUnlock Lite',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'All Premium features, but ads stay. '
                        '${access.litePrice} / month.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: access.busy
                            ? null
                            : () => _perform(context, access.subscribeLite),
                        child: const Text('Subscribe to Lite'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    style: TextButton.styleFrom(
                      textStyle: Theme.of(context).textTheme.bodySmall,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: () => LegalLinks.openTermsOfUse(context),
                    child: const Text('Terms of Use'),
                  ),
                  Text('·', style: TextStyle(color: cs.onSurfaceVariant)),
                  TextButton(
                    style: TextButton.styleFrom(
                      textStyle: Theme.of(context).textTheme.bodySmall,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: () => LegalLinks.openPrivacyPolicy(context),
                    child: const Text('Privacy Policy'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: access.busy
                    ? null
                    : () => _perform(context, access.restorePurchases),
                child: const Text("Restore Purchases"),
              ),
              if (access.supportsRedeemCode)
                TextButton(
                  onPressed: access.busy
                      ? null
                      : access.hasLocalOverride
                          ? () => _perform(context, access.disableLocalOverride)
                          : () => _redeemCode(context),
                  child: Text(access.hasLocalOverride
                      ? 'Disable code access'
                      : 'Redeem Code'),
                ),
              if (access.storeMessage != null) ...[
                Text(access.storeMessage!, textAlign: TextAlign.center),
                TextButton(
                    onPressed: access.busy ? null : access.loadOffering,
                    child: const Text('Retry')),
              ],
              TextButton(
                onPressed: () => Navigator.maybePop(context),
                child: const Text("Not now"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PremiumFeatureRow extends StatelessWidget {
  final IconData icon;
  final String title;

  const _PremiumFeatureRow({
    required this.icon,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, color: cs.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ],
    );
  }
}
