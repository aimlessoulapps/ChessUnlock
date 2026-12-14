import 'package:chess/chess.dart' as ch;
import 'package:chessUnlock/services/puzzle_moves.dart';
import 'package:flutter_test/flutter_test.dart';

String fenAfter(String fen, String san) {
  final game = ch.Chess.fromFEN(fen);
  expect(game.move(san), isTrue);
  return game.fen;
}

void main() {
  // Back-rank position where both Ra8# and Rb8# mate.
  const twoMates = '7k/6pp/8/8/8/8/8/RR4K1 w - - 0 1';

  test('an alternative checkmating move is accepted', () {
    final result = checkmatingMoveResult(twoMates, fenAfter(twoMates, 'Rb8#'));
    expect(result, isNotNull);
    expect(result!.in_checkmate, isTrue);
  });

  test('the stored mating move is also recognised', () {
    expect(
      checkmatingMoveResult(twoMates, fenAfter(twoMates, 'Ra8#')),
      isNotNull,
    );
  });

  test('a legal move that does not mate is not accepted', () {
    expect(checkmatingMoveResult(twoMates, fenAfter(twoMates, 'Ra7')), isNull);
  });

  test('a position not reachable in one move is not accepted', () {
    expect(
      checkmatingMoveResult(twoMates, '7k/6pp/8/8/8/8/8/6K1 w - - 0 1'),
      isNull,
    );
  });

  test('fenKey4 ignores move counters', () {
    expect(
      fenKey4('8/8/8/8/8/8/8/K6k w - - 3 40'),
      fenKey4('8/8/8/8/8/8/8/K6k w - - 0 1'),
    );
  });
}
