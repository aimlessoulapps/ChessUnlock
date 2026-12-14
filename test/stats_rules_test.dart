import 'package:chessUnlock/services/stats_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PuzzleResult result(
  String id, {
  int rating = 1500,
  bool firstTry = true,
  bool hint = false,
  bool skipped = false,
}) =>
    PuzzleResult(
      puzzleId: id,
      rating: rating,
      firstTry: firstTry,
      hintUsed: hint,
      skipped: skipped,
      at: DateTime(2026, 12, 14),
    );

void main() {
  const empty = StatsSnapshot(solved: 0, bestRating: 0, firstTry: 0);

  test('clean solve counts as first try and raises best rating', () {
    final u = StatsRepository.applyResult(empty, [], result('a'));
    expect(u.stats.solved, 1);
    expect(u.stats.firstTry, 1);
    expect(u.stats.bestRating, 1500);
    expect(u.stats.accuracyPct, 100);
  });

  test('hint-assisted solve is not first try and not best rating', () {
    final u = StatsRepository.applyResult(
        empty, [], result('a', rating: 2200, firstTry: false, hint: true));
    expect(u.stats.solved, 1);
    expect(u.stats.firstTry, 0);
    expect(u.stats.bestRating, 0);
  });

  test('skipped puzzle counts as a miss without counting as solved', () {
    var u = StatsRepository.applyResult(empty, [], result('a'));
    u = StatsRepository.applyResult(
        u.stats, u.history, result('b', firstTry: false, skipped: true));
    expect(u.stats.solved, 1);
    expect(u.stats.skipped, 1);
    expect(u.stats.accuracyPct, 50);
  });

  test('same puzzle id is not counted twice', () {
    final first = StatsRepository.applyResult(empty, [], result('a'));
    final again = StatsRepository.applyResult(
        first.stats, first.history, result('a', rating: 2500));
    expect(again.counted, isFalse);
    expect(again.stats.solved, 1);
    expect(again.stats.bestRating, 1500);
    expect(again.history, hasLength(1));
  });

  test('existing totals are kept and new rules apply on top', () {
    const old = StatsSnapshot(solved: 40, bestRating: 1800, firstTry: 38);
    final u = StatsRepository.applyResult(
        old, [], result('x', firstTry: false, skipped: true));
    expect(u.stats.solved, 40);
    expect(u.stats.firstTry, 38);
    expect(u.stats.skipped, 1);
  });

  test('history is capped and recent() returns the newest results', () {
    var stats = empty;
    var history = <PuzzleResult>[];
    for (var i = 0; i < StatsRepository.resultHistoryCap + 20; i++) {
      final u = StatsRepository.applyResult(stats, history, result('p$i'));
      stats = u.stats;
      history = u.history;
    }
    expect(history, hasLength(StatsRepository.resultHistoryCap));
    final last = StatsRepository.recent(history, 15);
    expect(last, hasLength(15));
    expect(last.last.puzzleId, 'p${StatsRepository.resultHistoryCap + 19}');
  });

  test('results round-trip through preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = StatsRepository(SharedPreferences.getInstance());
    await repo.saveResults([result('a', hint: true, firstTry: false)]);
    await repo.save(const StatsSnapshot(
        solved: 3, bestRating: 1200, firstTry: 2, skipped: 1));
    final loaded = await repo.loadResults();
    expect(loaded.single.puzzleId, 'a');
    expect(loaded.single.hintUsed, isTrue);
    expect((await repo.load()).skipped, 1);
  });

  test('old installs without the new keys load with zero skips', () async {
    SharedPreferences.setMockInitialValues({
      'stats.solved': 10,
      'stats.firstTrySolved': 9,
      'stats.bestRating': 1700,
    });
    final repo = StatsRepository(SharedPreferences.getInstance());
    final stats = await repo.load();
    expect(stats.skipped, 0);
    expect(stats.accuracyPct, 90);
    expect(await repo.loadResults(), isEmpty);
  });
}
