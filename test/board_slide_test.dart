import 'package:advanced_chess_board/advanced_chess_board.dart';
import 'package:advanced_chess_board/chess_board_controller.dart';
import 'package:advanced_chess_board/widgets/chess_piece_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a move slides from its start square to its end square',
      (tester) async {
    final controller = ChessBoardController()
      ..loadGameFromFEN(
          'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1');
    Widget board(BoardMoveAnimation? move) => MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 400,
              child: AdvancedChessBoard(
                controller: controller,
                animatedMove: move,
              ),
            ),
          ),
        );
    Finder sliding() => find.ancestor(
          of: find.byType(ChessPieceWidget),
          matching: find.byType(Positioned),
        );

    await tester.pumpWidget(board(null));
    expect(sliding(), findsNothing);

    await tester.pumpWidget(
        board(const BoardMoveAnimation(from: 'e2', to: 'e4', id: 1)));
    await tester.pump(const Duration(milliseconds: 200));
    final halfway = tester.widget<Positioned>(sliding());
    expect(halfway.left, 200); // The e file.
    expect(halfway.top, closeTo(250, 1)); // Halfway from e2 to e4.
    // The piece isn't also drawn on its end square while it slides.
    expect(find.byType(ChessPieceWidget), findsNWidgets(32));

    await tester.pump(const Duration(milliseconds: 300));
    expect(sliding(), findsNothing);
    expect(find.byType(ChessPieceWidget), findsNWidgets(32));
  });
}
