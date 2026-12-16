import 'package:chess/chess.dart' as chess;
import 'package:chessUnlock/services/offline_puzzles.dart';
import 'package:chessUnlock/services/puzzle_queue_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const levels = ['beginner', 'easiest', 'easier', 'normal', 'harder', 'hardest'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every built-in puzzle is legal and has a solution', () {
    final ids = <String>{};
    for (final row in offlinePuzzleRows) {
      final ref = OfflinePuzzleRef.tryParse(row);
      expect(ref, isNotNull, reason: row);
      expect(ids.add(ref!.id), isTrue, reason: 'duplicate ${ref.id}');
      final puzzle = ref.toPuzzle();
      expect(puzzle, isNotNull, reason: 'illegal move in ${ref.id}');
      expect(puzzle!.solutionUci, isNotEmpty);
      expect(
        chess.Chess.validate_fen(puzzle.fen)['valid'],
        isTrue,
        reason: ref.id,
      );
      // The user plays first and last.
      expect(puzzle.solutionUci.length.isOdd, isTrue, reason: ref.id);
      if (puzzle.type.startsWith('MateIn')) {
        final game = chess.Chess.fromFEN(puzzle.fen);
        for (final m in puzzle.solutionUci) {
          game.move({
            'from': m.substring(0, 2),
            'to': m.substring(2, 4),
            if (m.length > 4) 'promotion': m[4],
          });
        }
        expect(game.in_checkmate, isTrue, reason: 'mate puzzle ${ref.id}');
      }
    }
    expect(offlinePuzzleRows.length, greaterThanOrEqualTo(400));
  });

  test('every level has plenty of built-in puzzles', () {
    for (final level in levels) {
      final (low, high) = PuzzleQueueService.offlineRatingBand(level);
      final count = offlinePuzzleRows
          .map(OfflinePuzzleRef.tryParse)
          .where((r) => r!.rating >= low && r.rating <= high)
          .length;
      expect(count, greaterThanOrEqualTo(45), reason: level);
    }
  });

  group('offline', () {
    final noInternet = MockClient(
      (_) async => throw http.ClientException('Failed host lookup'),
    );

    PuzzleQueueService service(Future<SharedPreferences> prefs) =>
        PuzzleQueueService(
          prefs,
          difficultyOptions: levels.skip(1).toList(),
          queueRefillWhenBelow: 0,
        );

    test(
      'a fresh install with no internet still gets a puzzle at every level',
      () async {
        SharedPreferences.setMockInitialValues({});
        final queue = service(SharedPreferences.getInstance());
        await queue.loadFromPrefs();
        for (final level in levels.skip(1)) {
          final p = await http.runWithClient(
            () => queue.nextPuzzle(level),
            () => noInternet,
          );
          expect(p, isNotNull, reason: level);
          final (low, high) = PuzzleQueueService.offlineRatingBand(level);
          expect(p!.rating, inInclusiveRange(low, high));
        }
      },
    );

    test(
      'serves unseen ones first, then repeats the oldest, never the last',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = SharedPreferences.getInstance();
        var queue = service(prefs);
        await queue.loadFromPrefs();
        final (low, high) = PuzzleQueueService.offlineRatingBand('hardest');
        final total = offlinePuzzleRows
            .map(OfflinePuzzleRef.tryParse)
            .where((r) => r!.rating >= low && r.rating <= high)
            .length;

        final served = <String>[];
        for (var i = 0; i < total; i++) {
          final p = await http.runWithClient(
            () => queue.nextPuzzle('hardest'),
            () => noInternet,
          );
          served.add(p!.id);
        }
        expect(
          served.toSet().length,
          total,
          reason: 'no repeats until all used',
        );

        // After an app restart, repeats start with the oldest one.
        queue = service(prefs);
        await queue.loadFromPrefs();
        final again = await http.runWithClient(
          () => queue.nextPuzzle('hardest'),
          () => noInternet,
        );
        expect(again!.id, served.first);
        final next = await http.runWithClient(
          () => queue.nextPuzzle('hardest'),
          () => noInternet,
        );
        expect(next!.id, isNot(again.id));
      },
    );

    test('skips the network for a while after it fails', () async {
      SharedPreferences.setMockInitialValues({});
      final queue = service(SharedPreferences.getInstance());
      await queue.loadFromPrefs();
      var requests = 0;
      final counting = MockClient((_) async {
        requests++;
        throw http.ClientException('Failed host lookup');
      });
      await http.runWithClient(
        () => queue.nextPuzzle('normal'),
        () => counting,
      );
      final afterFirst = requests;
      final second = await http.runWithClient(
        () => queue.nextPuzzle('normal'),
        () => counting,
      );
      expect(second, isNotNull);
      expect(
        requests,
        afterFirst,
        reason: 'second load did not wait on Lichess',
      );
    });

    test(
      'beginner placement gets a built-in puzzle at or above its rating',
      () async {
        SharedPreferences.setMockInitialValues({});
        final queue = service(SharedPreferences.getInstance());
        final p = await queue.offlinePuzzle('beginner', minRating: 700);
        expect(p, isNotNull);
        expect(p!.rating, inInclusiveRange(700, 849));
      },
    );
  });
}
