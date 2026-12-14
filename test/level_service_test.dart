import 'dart:convert';

import 'package:chessUnlock/services/beginner_puzzles.dart';
import 'package:chessUnlock/services/level_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<LevelService> fresh([Map<String, Object> prefs = const {}]) async {
    SharedPreferences.setMockInitialValues(prefs);
    final s = LevelService(SharedPreferences.getInstance());
    await s.load();
    return s;
  }

  test('existing users stay at Normal and are not placing', () async {
    final s = await fresh();
    expect(s.level, 'normal');
    expect(s.placing, isFalse);
    expect(s.difficultyFor(premium: false), 'normal');
  });

  test('a Premium pick from before is kept as the hand-picked level',
      () async {
    SharedPreferences.setMockInitialValues({});
    final s = LevelService(SharedPreferences.getInstance());
    await s.load(legacyDifficulty: 'harder');
    expect(s.difficultyFor(premium: true), 'harder');
    expect(s.difficultyFor(premium: false), 'normal');
  });

  test('onboarding answers set the first level', () async {
    final s = await fresh();
    await s.startPlacement('Beginner');
    expect(s.level, LevelService.beginner);
    expect(s.beginnerMinRating, 0);
    await s.startPlacement('Intermediate');
    expect(s.level, 'easier');
    await s.startPlacement('Advanced');
    expect(s.level, 'normal');
    expect(s.placing, isTrue);
  });

  test('each clean solve moves at least 200 points up', () async {
    final s = await fresh();
    await s.startPlacement('Beginner');
    await s.recordResult(rating: 412, clean: true);
    expect(s.level, LevelService.beginner);
    expect(s.beginnerMinRating, 612);
    await s.recordResult(rating: 616, clean: true);
    expect(s.beginnerMinRating, 816);
    // 820 + 200 is past the Beginner list, so move to Lichess.
    await s.recordResult(rating: 820, clean: true);
    expect(s.level, 'easier');
    await s.recordResult(rating: 1180, clean: true);
    expect(s.level, 'normal');
    expect(s.placing, isTrue);
  });

  test('a lower-rated puzzle still moves placement up one level', () async {
    final s = await fresh();
    await s.startPlacement('Advanced');
    await s.recordResult(rating: 1250, clean: true);
    expect(s.level, 'harder');
  });

  test('first mistake settles at or below the last solved rating', () async {
    final s = await fresh();
    await s.startPlacement('Intermediate');
    await s.recordResult(rating: 1230, clean: true);
    expect(s.level, 'normal');
    await s.recordResult(rating: 1520, clean: false);
    expect(s.placing, isFalse);
    expect(s.level, 'easier');
  });

  test('a mistake on the first puzzle drops one level', () async {
    final s = await fresh();
    await s.startPlacement('Advanced');
    await s.recordResult(rating: 1500, clean: false);
    expect(s.level, 'easier');
    expect(s.placing, isFalse);

    await s.startPlacement('Beginner');
    await s.recordResult(rating: 412, clean: false);
    expect(s.level, LevelService.beginner);
  });

  test('settling below 900 stays on the hidden Beginner level', () async {
    final s = await fresh();
    await s.startPlacement('Beginner');
    await s.recordResult(rating: 560, clean: true);
    await s.recordResult(rating: 790, clean: false);
    expect(s.level, LevelService.beginner);
    expect(s.beginnerMinRating, 410);
  });

  test('solving the hardest level cleanly ends placement there', () async {
    final s = await fresh();
    await s.startPlacement('Advanced');
    await s.recordResult(rating: 1500, clean: true); // -> harder
    await s.recordResult(rating: 1800, clean: true); // -> hardest
    await s.recordResult(rating: 2100, clean: true);
    expect(s.level, 'hardest');
    expect(s.placing, isFalse);
  });

  test('after placement, 5 clean solves move up and 2 misses move down',
      () async {
    final s = await fresh();
    for (var i = 0; i < LevelService.promoteAfter - 1; i++) {
      expect(await s.recordResult(rating: 1500, clean: true), isFalse);
    }
    expect(await s.recordResult(rating: 1500, clean: true), isTrue);
    expect(s.level, 'harder');
    await s.recordResult(rating: 1800, clean: false);
    expect(s.level, 'harder');
    await s.recordResult(rating: 1800, clean: false);
    expect(s.level, 'normal');
  });

  test('a hand-picked level does not move', () async {
    final s = await fresh();
    await s.setManualLevel('easiest');
    await s.recordResult(rating: 900, clean: false);
    await s.recordResult(rating: 900, clean: false);
    expect(s.level, 'normal');
    expect(s.difficultyFor(premium: true), 'easiest');
    await s.setManualLevel(null);
    expect(s.difficultyFor(premium: true), 'normal');
  });

  test('state survives a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = SharedPreferences.getInstance();
    final a = LevelService(prefs);
    await a.load();
    await a.startPlacement('Beginner');
    await a.recordResult(rating: 503, clean: true);
    final b = LevelService(prefs);
    await b.load();
    expect(b.level, LevelService.beginner);
    expect(b.placing, isTrue);
    expect(b.beginnerMinRating, 703);
    final saved = jsonDecode(
        (await prefs).getString(LevelService.prefsKey)!) as Map;
    expect(saved['lastSolved'], 503);
  });

  test('beginner list ends just under Lichess easiest', () {
    expect(beginnerPoolMaxRating, lessThan(900));
    expect(beginnerPuzzlePool.length, greaterThanOrEqualTo(100));
    final ids = beginnerPuzzlePool.map((p) => p.id).toSet();
    expect(ids.length, beginnerPuzzlePool.length);
    for (var i = 1; i < beginnerPuzzlePool.length; i++) {
      expect(beginnerPuzzlePool[i].rating,
          greaterThanOrEqualTo(beginnerPuzzlePool[i - 1].rating));
    }
  });
}
