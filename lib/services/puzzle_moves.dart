import 'package:chess/chess.dart' as ch;

/// Compares only the first four FEN fields (board, side, castling, en passant).
String fenKey4(String fen) {
  final parts = fen.trim().split(' ');
  if (parts.length < 4) return fen.trim();
  return parts.take(4).join(' ');
}

/// Returns the position after the user's move when that move is legal from
/// [beforeFen], reaches [afterFen] and checkmates the opponent. Returns null
/// otherwise.
///
/// Puzzles have one stored solution, but any move that delivers mate solves
/// the puzzle, so this lets an alternative mating move count as correct.
ch.Chess? checkmatingMoveResult(String beforeFen, String afterFen) {
  final ch.Chess start;
  try {
    start = ch.Chess.fromFEN(beforeFen);
  } catch (_) {
    return null;
  }
  final target = fenKey4(afterFen);
  for (final san in start.moves()) {
    final candidate = ch.Chess.fromFEN(start.fen);
    try {
      if (candidate.move(san) != true) continue;
    } catch (_) {
      continue;
    }
    if (fenKey4(candidate.fen) == target && candidate.in_checkmate) {
      return candidate;
    }
  }
  return null;
}
