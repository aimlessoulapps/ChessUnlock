import 'dart:convert';

import 'package:chess/chess.dart' as chess;
import 'package:chessUnlock/services/beginner_puzzles.dart';
import 'package:chessUnlock/services/puzzle_queue_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('corrupt FEN and illegal solution moves are discarded from saved queues',
      () async {
    Map<String, Object> puzzle(String id, String fen, List<String> moves) => {
          'id': id,
          'fen': fen,
          'solutionUci': moves,
        };
    SharedPreferences.setMockInitialValues({
      'queue.normal': jsonEncode([
        puzzle('bad-fen', 'invalid', ['e2e4']),
        puzzle('illegal-first', startingFen, ['e2e5']),
        puzzle('illegal-reply', startingFen, ['e2e4', 'e7e4']),
        puzzle('valid', startingFen, ['e2e4', 'e7e5', 'g1f3']),
      ]),
    });
    final service = PuzzleQueueService(SharedPreferences.getInstance(),
        difficultyOptions: ['normal'], queueRefillWhenBelow: 0);
    await service.loadFromPrefs();
    expect((await service.nextPuzzle('normal'))?.id, 'valid');
  });

  test('network puzzle selects the position where the solution is legal',
      () async {
    SharedPreferences.setMockInitialValues({});
    final service = PuzzleQueueService(SharedPreferences.getInstance(),
        difficultyOptions: ['normal'], queueRefillWhenBelow: 0);
    final result = await http.runWithClient(
        () => service.nextPuzzle('normal'),
        () => MockClient((_) async => http.Response(
            jsonEncode({
              'puzzle': {
                'id': 'ply',
                'initialPly': 1,
                'solution': ['e7e5']
              },
              'game': {'pgn': 'e4 e5'},
            }),
            200)));
    final expected = chess.Chess()..move('e4');
    expect(result?.fen, expected.fen);
    expect(result?.solutionUci, ['e7e5']);
  });

  test('non-retryable network failure serves a built-in puzzle', () async {
    SharedPreferences.setMockInitialValues({});
    final service = PuzzleQueueService(SharedPreferences.getInstance(),
        difficultyOptions: ['normal'], queueRefillWhenBelow: 0);
    var requests = 0;
    final result = await http.runWithClient(
        () => service.nextPuzzle('normal'),
        () => MockClient((_) async {
              requests++;
              return http.Response('unavailable', 403);
            }));
    expect(result, isNotNull);
    expect(result!.rating, inInclusiveRange(1350, 1649));
    expect(requests, 1);
  });

  group('never re-serves a used puzzle', () {
    Map<String, Object> savedPuzzle(String id) => {
          'id': id,
          'fen': startingFen,
          'solutionUci': ['e2e4', 'e7e5', 'g1f3'],
        };

    test('solved puzzle is not served again when offline', () async {
      SharedPreferences.setMockInitialValues({
        'queue.normal': jsonEncode([savedPuzzle('only')]),
      });
      final prefs = SharedPreferences.getInstance();
      final service = PuzzleQueueService(prefs,
          difficultyOptions: ['normal'], queueRefillWhenBelow: 0);
      await service.loadFromPrefs();
      final offline = MockClient((_) async => http.Response('down', 403));
      final first = await http.runWithClient(
          () => service.nextPuzzle('normal'), () => offline);
      expect(first?.id, 'only');
      final second = await http.runWithClient(
          () => service.nextPuzzle('normal'), () => offline);
      expect(second, isNotNull, reason: 'a built-in puzzle is served');
      expect(second!.id, isNot('only'));

      // Also after the app restarts.
      final restarted = PuzzleQueueService(prefs,
          difficultyOptions: ['normal'], queueRefillWhenBelow: 0);
      await restarted.loadFromPrefs();
      final afterRestart = await http.runWithClient(
          () => restarted.nextPuzzle('normal'), () => offline);
      expect(afterRestart, isNotNull);
      expect(afterRestart!.id, isNot('only'));
      expect(afterRestart.id, isNot(second.id));
    });

    test('a puzzle id already served is not served from the network',
        () async {
      SharedPreferences.setMockInitialValues({
        'seen.normal': ['ply'],
      });
      final service = PuzzleQueueService(SharedPreferences.getInstance(),
          difficultyOptions: ['normal'], queueRefillWhenBelow: 0);
      await service.loadFromPrefs();
      final result = await http.runWithClient(
          () => service.nextPuzzle('normal'),
          () => MockClient((_) async => http.Response(
              jsonEncode({
                'puzzle': {
                  'id': 'ply',
                  'initialPly': 1,
                  'solution': ['e7e5']
                },
                'game': {'pgn': 'e4 e5'},
              }),
              200)));
      expect(result, isNotNull);
      expect(result!.id, isNot('ply'));
    });
  });

  group('first interactive load fails fast', () {
    Future<int> requestsFor(http.Response response) async {
      SharedPreferences.setMockInitialValues({});
      final service = PuzzleQueueService(SharedPreferences.getInstance(),
          difficultyOptions: ['normal'], queueRefillWhenBelow: 0);
      var requests = 0;
      final result = await http.runWithClient(
          () => service.nextPuzzle('normal'),
          () => MockClient((_) async {
                requests++;
                return response;
              }));
      expect(result?.id, isNot('ply'), reason: 'a built-in puzzle is served');
      return requests;
    }

    test('rate limit does not wait 60 seconds', () async {
      expect(await requestsFor(http.Response('slow down', 429)), 1);
    });

    test('malformed JSON asks Lichess for another puzzle, 3 tries at most',
        () async {
      expect(await requestsFor(http.Response('{not json', 200)), 3);
    });

    test('missing fields ask Lichess for another puzzle, 3 tries at most',
        () async {
      expect(await requestsFor(http.Response(jsonEncode({}), 200)), 3);
    });
  });

  group('Beginner puzzles', () {
    http.Response lichessPuzzle(String id) => http.Response(
        jsonEncode({
          'puzzle': {
            'id': id,
            'rating': 9999,
            'initialPly': 1,
            'solution': ['e7e5'],
          },
          'game': {'pgn': 'e4 e5'},
        }),
        200);

    test('serves the easiest unused one at or above the floor, by id',
        () async {
      SharedPreferences.setMockInitialValues({});
      final service = PuzzleQueueService(SharedPreferences.getInstance(),
          difficultyOptions: ['normal']);
      final requested = <String>[];
      final client = MockClient((req) async {
        requested.add(req.url.path);
        return lichessPuzzle(req.url.pathSegments.last);
      });
      final first = await http.runWithClient(
          () => service.nextBeginnerPuzzle(), () => client);
      expect(first?.id, beginnerPuzzlePool.first.id);
      // The list's rating is used, not the payload's.
      expect(first?.rating, beginnerPuzzlePool.first.rating);
      expect(requested.first, '/api/puzzle/${beginnerPuzzlePool.first.id}');

      final second = await http.runWithClient(
          () => service.nextBeginnerPuzzle(minRating: 700), () => client);
      final expected =
          beginnerPuzzlePool.firstWhere((p) => p.rating >= 700);
      expect(second?.id, expected.id);
    });

    test('never repeats one and reports how many are left', () async {
      SharedPreferences.setMockInitialValues({});
      final service = PuzzleQueueService(SharedPreferences.getInstance(),
          difficultyOptions: ['normal']);
      final client =
          MockClient((req) async => lichessPuzzle(req.url.pathSegments.last));
      final top = beginnerPuzzlePool.last.rating;
      final atTop =
          beginnerPuzzlePool.where((p) => p.rating >= top).length;
      expect(await service.beginnerPuzzlesLeft(minRating: top), atTop);
      for (var i = 0; i < atTop; i++) {
        expect(
            await http.runWithClient(
                () => service.nextBeginnerPuzzle(minRating: top),
                () => client),
            isNotNull);
      }
      expect(await service.beginnerPuzzlesLeft(minRating: top), 0);
      expect(
          await http.runWithClient(
              () => service.nextBeginnerPuzzle(minRating: top), () => client),
          isNull);
    });

    test('a puzzle Lichess no longer has is skipped', () async {
      SharedPreferences.setMockInitialValues({});
      final service = PuzzleQueueService(SharedPreferences.getInstance(),
          difficultyOptions: ['normal']);
      final missing = beginnerPuzzlePool.first.id;
      final served = await http.runWithClient(
          () => service.nextBeginnerPuzzle(),
          () => MockClient((req) async => req.url.pathSegments.last == missing
              ? http.Response('', 404)
              : lichessPuzzle(req.url.pathSegments.last)));
      expect(served?.id, beginnerPuzzlePool[1].id);
    });

    test('offline, a stored one is served instead', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = SharedPreferences.getInstance();
      final service =
          PuzzleQueueService(prefs, difficultyOptions: ['normal']);
      await http.runWithClient(
          () => service.prefetchBeginner(),
          () => MockClient(
              (req) async => lichessPuzzle(req.url.pathSegments.last)));
      final offline = PuzzleQueueService(prefs, difficultyOptions: ['normal']);
      final served = await http.runWithClient(
          () => offline.nextBeginnerPuzzle(),
          () => MockClient((_) async => http.Response('', 503)));
      expect(served?.id, beginnerPuzzlePool.first.id);
    });
  });
}

