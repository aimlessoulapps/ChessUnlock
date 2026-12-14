import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class StatsSnapshot {
  final int solved;
  final int bestRating;
  final int firstTry;

  /// Puzzles skipped since the accuracy rules changed. Each counts as a miss.
  final int skipped;

  const StatsSnapshot({
    required this.solved,
    required this.bestRating,
    required this.firstTry,
    this.skipped = 0,
  });

  /// First-try solves out of every counted puzzle (solved or skipped).
  double get accuracyPct {
    final attempts = solved + skipped;
    if (attempts <= 0) return 0;
    return (firstTry / attempts) * 100.0;
  }

  StatsSnapshot copyWith({
    int? solved,
    int? bestRating,
    int? firstTry,
    int? skipped,
  }) =>
      StatsSnapshot(
        solved: solved ?? this.solved,
        bestRating: bestRating ?? this.bestRating,
        firstTry: firstTry ?? this.firstTry,
        skipped: skipped ?? this.skipped,
      );
}

/// One finished puzzle: solved (first try or not) or skipped.
class PuzzleResult {
  final String puzzleId;
  final int rating;
  final bool firstTry;
  final bool hintUsed;
  final bool skipped;
  final DateTime at;

  const PuzzleResult({
    required this.puzzleId,
    required this.rating,
    required this.firstTry,
    required this.hintUsed,
    required this.skipped,
    required this.at,
  });

  Map<String, dynamic> toJson() => {
        "id": puzzleId,
        "rating": rating,
        "firstTry": firstTry,
        "hint": hintUsed,
        "skipped": skipped,
        "at": at.millisecondsSinceEpoch,
      };

  static PuzzleResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw["id"];
    final at = raw["at"];
    if (id is! String || at is! int) return null;
    return PuzzleResult(
      puzzleId: id,
      rating: raw["rating"] is int ? raw["rating"] as int : 0,
      firstTry: raw["firstTry"] == true,
      hintUsed: raw["hint"] == true,
      skipped: raw["skipped"] == true,
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}

class StatsUpdate {
  final StatsSnapshot stats;
  final List<PuzzleResult> history;
  final bool counted;

  const StatsUpdate(this.stats, this.history, {required this.counted});
}

class StatsRepository {
  StatsRepository(this._prefsFuture);

  final Future<SharedPreferences> _prefsFuture;

  static const _kStatSolved = "stats.solved";
  static const _kStatBestRating = "stats.bestRating";
  static const _kStatFirstTry = "stats.firstTrySolved";
  static const _kStatSkipped = "stats.skippedMisses";
  static const _kPuzzleResults = "stats.puzzleResults.v1";

  /// How many per-puzzle results are kept. Enough for "last N" queries and
  /// for not counting a repeated puzzle twice.
  static const resultHistoryCap = 500;

  /// Applies the accuracy rules to one finished puzzle:
  /// - a puzzle ID already in [history] is not counted again;
  /// - a skipped puzzle counts as a miss;
  /// - a solve is first-try only with no wrong move and no hint;
  /// - Best rating ignores hint-assisted solves.
  static StatsUpdate applyResult(
    StatsSnapshot stats,
    List<PuzzleResult> history,
    PuzzleResult result,
  ) {
    if (history.any((r) => r.puzzleId == result.puzzleId)) {
      return StatsUpdate(stats, history, counted: false);
    }
    final next = result.skipped
        ? stats.copyWith(skipped: stats.skipped + 1)
        : stats.copyWith(
            solved: stats.solved + 1,
            firstTry: stats.firstTry + (result.firstTry ? 1 : 0),
            bestRating: result.hintUsed || result.rating <= stats.bestRating
                ? stats.bestRating
                : result.rating,
          );
    final nextHistory = [...history, result];
    if (nextHistory.length > resultHistoryCap) {
      nextHistory.removeRange(0, nextHistory.length - resultHistoryCap);
    }
    return StatsUpdate(next, nextHistory, counted: true);
  }

  /// The most recent [count] results, newest last.
  static List<PuzzleResult> recent(List<PuzzleResult> history, int count) =>
      history.length <= count
          ? List.unmodifiable(history)
          : List.unmodifiable(history.sublist(history.length - count));

  Future<StatsSnapshot> load() async {
    final prefs = await _prefsFuture;
    return StatsSnapshot(
      solved: prefs.getInt(_kStatSolved) ?? 0,
      bestRating: prefs.getInt(_kStatBestRating) ?? 0,
      firstTry: prefs.getInt(_kStatFirstTry) ?? 0,
      skipped: prefs.getInt(_kStatSkipped) ?? 0,
    );
  }

  Future<void> save(StatsSnapshot stats) async {
    final prefs = await _prefsFuture;
    await prefs.setInt(_kStatSolved, stats.solved);
    await prefs.setInt(_kStatBestRating, stats.bestRating);
    await prefs.setInt(_kStatFirstTry, stats.firstTry);
    await prefs.setInt(_kStatSkipped, stats.skipped);
  }

  Future<List<PuzzleResult>> loadResults() async {
    final prefs = await _prefsFuture;
    final raw = prefs.getString(_kPuzzleResults);
    if (raw == null || raw.isEmpty) return <PuzzleResult>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <PuzzleResult>[];
      return decoded
          .map(PuzzleResult.fromJson)
          .whereType<PuzzleResult>()
          .toList();
    } catch (_) {
      return <PuzzleResult>[];
    }
  }

  Future<void> saveResults(List<PuzzleResult> results) async {
    final prefs = await _prefsFuture;
    await prefs.setString(
      _kPuzzleResults,
      jsonEncode(results.map((r) => r.toJson()).toList()),
    );
  }
}
