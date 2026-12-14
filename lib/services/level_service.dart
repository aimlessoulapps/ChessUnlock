import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'beginner_puzzles.dart';

/// Picks the puzzle level: placement after onboarding, then automatic
/// up and down moves.
///
/// Placement (Sawan's plan, Dec 14):
/// * Beginner starts below Easiest, on the hidden Beginner level.
/// * Intermediate starts at Easier (~1200).
/// * Advanced starts at Normal (1500).
/// * Each clean solve (first try, no hint) makes the next puzzle at least
///   200 rating points harder.
/// * The first mistake (a wrong move, a hint or a skip) ends placement. The
///   level becomes the nearest level at or below the last puzzle they solved,
///   or one level below the start if they solved none.
///
/// After placement the level moves on its own: up one level after
/// [promoteAfter] clean solves in a row, down one after [demoteAfter]
/// misses in a row. A Premium player who picks a level by hand keeps it
/// until they choose Auto again.
class LevelService {
  LevelService(this._prefsFuture);

  final Future<SharedPreferences> _prefsFuture;

  static const prefsKey = "puzzleLevel.v1";
  static const beginner = "beginner";

  /// Levels from easiest to hardest. Beginner is internal only and never
  /// shown in the difficulty list.
  static const ladder = [
    beginner,
    "easiest",
    "easier",
    "normal",
    "harder",
    "hardest",
  ];

  /// Levels a Premium player can pick by hand.
  static const pickable = ["easiest", "easier", "normal", "harder", "hardest"];

  /// Rough rating of each Lichess level for an anonymous request.
  static const nominalRating = {
    beginner: beginnerPoolMinRating,
    "easiest": 900,
    "easier": 1200,
    "normal": 1500,
    "harder": 1800,
    "hardest": 2100,
  };

  static const placementStep = 200;
  static const promoteAfter = 5;
  static const demoteAfter = 2;
  static const defaultLevel = "normal";

  /// Onboarding answers and where each starts.
  static const startLevelForAnswer = {
    "Beginner": beginner,
    "Intermediate": "easier",
    "Advanced": "normal",
  };

  String _level = defaultLevel;
  bool _placing = false;
  int? _lastSolvedRating;
  int _beginnerMinRating = 0;
  int _cleanStreak = 0;
  int _missStreak = 0;
  String? _manual;

  String get level => _level;
  bool get placing => _placing;
  String? get manualLevel => _manual;
  int get beginnerMinRating => _beginnerMinRating;
  int? get lastSolvedRating => _lastSolvedRating;
  int get cleanStreak => _cleanStreak;
  int get missStreak => _missStreak;

  /// The level the next puzzle comes from. A hand-picked level counts only
  /// while the player has Premium.
  String difficultyFor({required bool premium}) =>
      premium && _manual != null ? _manual! : _level;

  /// Loads saved state. [legacyDifficulty] is the level a Premium player
  /// picked before this version; it is kept as their hand-picked level.
  Future<void> load({String? legacyDifficulty}) async {
    final prefs = await _prefsFuture;
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) {
      _reset();
      if (legacyDifficulty != null && pickable.contains(legacyDifficulty)) {
        _manual = legacyDifficulty;
      }
      return;
    }
    try {
      final m = jsonDecode(raw);
      if (m is! Map) throw const FormatException();
      final level = m["level"]?.toString();
      _level = ladder.contains(level) ? level! : defaultLevel;
      _placing = m["placing"] == true;
      _lastSolvedRating = (m["lastSolved"] as num?)?.toInt();
      _beginnerMinRating = (m["beginnerMin"] as num?)?.toInt() ?? 0;
      _cleanStreak = (m["clean"] as num?)?.toInt() ?? 0;
      _missStreak = (m["miss"] as num?)?.toInt() ?? 0;
      final manual = m["manual"]?.toString();
      _manual = pickable.contains(manual) ? manual : null;
    } catch (_) {
      _reset();
    }
  }

  void _reset() {
    _level = defaultLevel;
    _placing = false;
    _lastSolvedRating = null;
    _beginnerMinRating = 0;
    _cleanStreak = 0;
    _missStreak = 0;
    _manual = null;
  }

  Future<void> _save() async {
    final prefs = await _prefsFuture;
    await prefs.setString(
      prefsKey,
      jsonEncode({
        "level": _level,
        "placing": _placing,
        if (_lastSolvedRating != null) "lastSolved": _lastSolvedRating,
        "beginnerMin": _beginnerMinRating,
        "clean": _cleanStreak,
        "miss": _missStreak,
        if (_manual != null) "manual": _manual,
      }),
    );
  }

  /// Starts placement from the onboarding answer. Picking again (going back
  /// in onboarding) starts over.
  Future<void> startPlacement(String answer) async {
    final start = startLevelForAnswer[answer];
    if (start == null) return;
    _level = start;
    _placing = true;
    _lastSolvedRating = null;
    _beginnerMinRating = 0;
    _cleanStreak = 0;
    _missStreak = 0;
    await _save();
  }

  /// Hand-picks a level ([level] null means Auto).
  Future<void> setManualLevel(String? level) async {
    _manual = (level != null && pickable.contains(level)) ? level : null;
    await _save();
  }

  /// Records one puzzle. [clean] is a first-try solve without a hint; a
  /// wrong move, a hint or a skip is not clean. Returns true when the level
  /// the next puzzle comes from has changed.
  Future<bool> recordResult({required int rating, required bool clean}) async {
    final before = (_level, _beginnerMinRating);
    if (_placing) {
      if (clean) {
        _placementSolved(rating);
      } else {
        _settle();
      }
    } else if (_manual == null) {
      _autoAdjust(rating: rating, clean: clean);
    }
    await _save();
    return before != (_level, _beginnerMinRating);
  }

  void _placementSolved(int rating) {
    _lastSolvedRating = rating;
    final target = rating + placementStep;
    if (_level == beginner && target <= beginnerPoolMaxRating) {
      _beginnerMinRating = target;
      return;
    }
    final current = ladder.indexOf(_level);
    var next = ladder.length;
    for (var i = 1; i < ladder.length; i++) {
      if (nominalRating[ladder[i]]! >= target) {
        next = i;
        break;
      }
    }
    if (next <= current) next = current + 1;
    if (next >= ladder.length) {
      // Solved the hardest level cleanly: placement is done.
      _level = ladder.last;
      _placing = false;
      return;
    }
    _level = ladder[next];
  }

  void _settle() {
    _placing = false;
    _cleanStreak = 0;
    _missStreak = 0;
    final solved = _lastSolvedRating;
    if (solved == null) {
      final i = ladder.indexOf(_level);
      _level = ladder[i > 0 ? i - 1 : 0];
      _beginnerMinRating = 0;
      return;
    }
    var settled = beginner;
    for (final l in ladder.skip(1)) {
      if (nominalRating[l]! <= solved) settled = l;
    }
    _level = settled;
    if (settled == beginner) {
      _beginnerMinRating = _beginnerFloor(solved);
    }
  }

  int _beginnerFloor(int rating) {
    final floor = rating - 150;
    return floor < 0 ? 0 : floor;
  }

  void _autoAdjust({required int rating, required bool clean}) {
    final i = ladder.indexOf(_level);
    if (clean) {
      _cleanStreak++;
      _missStreak = 0;
      if (_level == beginner && rating > _beginnerMinRating) {
        // Keep Beginner puzzles climbing as they solve them.
        _beginnerMinRating =
            rating > beginnerPoolMaxRating ? beginnerPoolMaxRating : rating;
      }
      if (_cleanStreak >= promoteAfter && i < ladder.length - 1) {
        _level = ladder[i + 1];
        _cleanStreak = 0;
      }
    } else {
      _missStreak++;
      _cleanStreak = 0;
      if (_level == beginner) {
        _beginnerMinRating = _beginnerFloor(rating);
      }
      if (_missStreak >= demoteAfter && i > 0) {
        _level = ladder[i - 1];
        _missStreak = 0;
        if (_level == beginner) {
          _beginnerMinRating = _beginnerFloor(beginnerPoolMaxRating);
        }
      }
    }
  }

  /// Called when no Beginner puzzle is left at or above the current floor:
  /// the player moves up to Lichess's easiest level.
  Future<void> beginnerPoolExhausted() async {
    if (_level != beginner) return;
    _level = "easiest";
    await _save();
  }
}
