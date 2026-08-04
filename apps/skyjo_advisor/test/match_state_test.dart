import 'package:flutter_test/flutter_test.dart';
import 'package:skyjo_advisor/models/match_state.dart';
import 'package:skyjo_advisor/models/seat.dart';
import 'package:skyjo_advisor/models/turn_entry.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

MatchState newMatch({int players = 3}) => MatchState(
  seats: [
    const Seat(name: 'Me'),
    for (var i = 1; i < players; i++) Seat(name: 'P$i'),
  ],
);

/// Reads a cell's face-up value, or `null` if it isn't face-up.
int? revealedValue(MatchState match, int player, int cell) {
  final gridCell = match.gridOf(player).cells[cell];
  return gridCell is RevealedGridCell ? gridCell.value : null;
}

/// Turns two cards face up for each seat named in [cards], which is what a
/// real deal ends with.
void dealTwoEach(MatchState match, Map<int, List<int>> cards) {
  for (final entry in cards.entries) {
    match.editCell(entry.key, 0, RevealedGridCell(entry.value[0]));
    match.editCell(entry.key, 1, RevealedGridCell(entry.value[1]));
  }
}

void main() {
  group('taking the discard', () {
    test('moves the taken card out of the pile and the old card in', () {
      final match = newMatch();
      match.pushDiscard(7);
      match.editCell(0, 0, const RevealedGridCell(9));

      match.applyTurn(
        const TurnEntry(
          shape: TurnShape.tookDiscard,
          playerIndex: 0,
          cellIndex: 0,
        ),
      );

      expect(revealedValue(match, 0, 0), 7);
      expect(match.discardTop, 9);
      // The taken 7 must leave the pile: the belief tracker subtracts the
      // whole discard history, so leaving it would double-count it against
      // the now face-up 7.
      expect(match.discardPile, [9]);
    });

    test('uses the supplied outflow when the target was face-down', () {
      final match = newMatch();
      match.pushDiscard(7);

      match.applyTurn(
        const TurnEntry(
          shape: TurnShape.tookDiscard,
          playerIndex: 0,
          cellIndex: 5,
          outflowValue: 12,
        ),
      );

      expect(revealedValue(match, 0, 5), 7);
      expect(match.discardPile, [12]);
    });

    test('a face-down target asks for the outflow, a face-up one does not', () {
      final match = newMatch();
      match.pushDiscard(7);
      match.editCell(0, 0, const RevealedGridCell(9));

      const entry = TurnEntry(
        shape: TurnShape.tookDiscard,
        playerIndex: 0,
        cellIndex: 0,
      );
      expect(entry.nextPrompt(match.gridOf(0)), isNull);

      const hiddenTarget = TurnEntry(
        shape: TurnShape.tookDiscard,
        playerIndex: 0,
        cellIndex: 4,
      );
      final prompt = hiddenTarget.nextPrompt(match.gridOf(0));
      expect(prompt, isA<ValuePrompt>());
      expect((prompt! as ValuePrompt).field, TurnField.outflow);
    });
  });

  group('drawing from the deck', () {
    test('keeping the card discards whatever it replaced', () {
      final match = newMatch();
      match.editCell(0, 2, const RevealedGridCell(11));

      match.applyTurn(
        const TurnEntry(
          shape: TurnShape.drewAndKept,
          playerIndex: 0,
          cellIndex: 2,
          keptValue: -2,
        ),
      );

      expect(revealedValue(match, 0, 2), -2);
      expect(match.discardPile, [11]);
    });

    test('throwing it away discards it and flips the chosen cell', () {
      final match = newMatch();

      match.applyTurn(
        const TurnEntry(
          shape: TurnShape.drewAndDiscarded,
          playerIndex: 0,
          cellIndex: 3,
          revealedValue: 4,
          discardedValue: 8,
        ),
      );

      expect(revealedValue(match, 0, 3), 4);
      expect(match.discardPile, [8]);
    });

    test('only a face-down cell is a legal flip target', () {
      final match = newMatch();
      match.editCell(0, 0, const RevealedGridCell(3));

      const entry = TurnEntry(
        shape: TurnShape.drewAndDiscarded,
        playerIndex: 0,
      );
      expect(entry.isLegalTarget(match.gridOf(0), 0), isFalse);
      expect(entry.isLegalTarget(match.gridOf(0), 1), isTrue);
    });
  });

  group('three in a column', () {
    test('removes the column and sends all three cards to the discard', () {
      final match = newMatch();
      match.editCell(1, 0, const RevealedGridCell(5));
      match.editCell(1, 4, const RevealedGridCell(5));
      expect(match.gridOf(1).cells[0], isA<RevealedGridCell>());

      match.editCell(1, 8, const RevealedGridCell(5));

      for (final index in columnCellIndices(0)) {
        expect(match.gridOf(1).cells[index], isA<RemovedGridCell>());
      }
      expect(match.discardPile, [5, 5, 5]);
    });

    test('leaves a column of three different values alone', () {
      final match = newMatch();
      match.editCell(1, 0, const RevealedGridCell(5));
      match.editCell(1, 4, const RevealedGridCell(5));
      match.editCell(1, 8, const RevealedGridCell(6));

      expect(match.gridOf(1).cells[0], isA<RevealedGridCell>());
      expect(match.discardPile, isEmpty);
    });

    test('removed cards stay consistent with the deck', () {
      final match = newMatch();
      match.editCell(1, 0, const RevealedGridCell(5));
      match.editCell(1, 4, const RevealedGridCell(5));
      match.editCell(1, 8, const RevealedGridCell(5));

      // Counted once (via the discard pile) rather than twice, so the
      // belief state still builds.
      expect(match.consistencyError, isNull);
      final belief = BeliefState.fromPublicGameState(match.publicState);
      expect(belief.remainingCards.countOf(5), kReferenceDeckComposition[5]! - 3);
    });
  });

  group('the deal', () {
    test('a fresh table owes two cards per seat', () {
      final match = newMatch(players: 3);

      expect(match.isOpeningPhase, isTrue);
      expect(match.awaitingMyOpeningFlips, isTrue);
      expect(match.openingFlipsRemainingFor(0), 2);
      expect(match.openingFlipsRemainingFor(2), 2);
    });

    test('the user stops being asked once their own two are up', () {
      final match = newMatch(players: 3);
      dealTwoEach(match, {
        0: [4, 5],
      });

      expect(match.awaitingMyOpeningFlips, isFalse);
      // The opponents' cards are still wanted, so the deal is not over.
      expect(match.isOpeningPhase, isTrue);
    });

    test('the highest face-up total takes the first turn', () {
      final match = newMatch(players: 3);
      dealTwoEach(match, {
        0: [3, 4], // 7
        1: [1, 2], // 3
        2: [12, -1], // 11
      });

      expect(match.isOpeningPhase, isFalse);
      expect(match.currentPlayerIndex, 2);
    });

    test('the starter is not settled until every seat has flipped', () {
      final match = newMatch(players: 3);
      dealTwoEach(match, {
        0: [3, 4],
        1: [12, 12],
      });

      // Player 1 leads so far, but player 2 has not flipped: naming a
      // starter now could name the wrong one.
      expect(match.currentPlayerIndex, MatchState.myIndex);

      dealTwoEach(match, {
        2: [1, 1],
      });
      expect(match.currentPlayerIndex, 1);
    });

    test('correcting a mis-entered card re-decides who starts', () {
      final match = newMatch(players: 2);
      dealTwoEach(match, {
        0: [3, 4], // 7
        1: [12, 5], // 17
      });
      expect(match.currentPlayerIndex, 1);

      // That 12 was really a 1, which drops them to 6 against the user's 7.
      match.editCell(1, 0, const RevealedGridCell(1));

      expect(match.currentPlayerIndex, 0);
    });

    test('naming the starter by hand survives further entry', () {
      final match = newMatch(players: 3);
      dealTwoEach(match, {
        0: [3, 4],
        1: [1, 2],
      });
      match.setCurrentPlayer(1);

      dealTwoEach(match, {
        2: [12, 12],
      });

      // Seat 2 won the deal on the cards, but the user said otherwise.
      expect(match.currentPlayerIndex, 1);
    });

    test('a logged turn ends the deal even with cards left unentered', () {
      final match = newMatch(players: 3);
      dealTwoEach(match, {
        0: [4, 5],
      });
      expect(match.isOpeningPhase, isTrue);

      match.skipTurn();

      expect(match.isOpeningPhase, isFalse);
      expect(match.awaitingMyOpeningFlips, isFalse);
    });

    test('undo puts the deal back the way it was', () {
      final match = newMatch(players: 2);
      dealTwoEach(match, {
        0: [3, 4],
        1: [12, 5],
      });
      expect(match.currentPlayerIndex, 1);

      match.undo();

      expect(match.currentPlayerIndex, 0);
      expect(match.awaitingMyOpeningFlips, isFalse);
      expect(match.isOpeningPhase, isTrue);
    });
  });

  group('round close', () {
    test('the first player to resolve their grid is recorded as closer', () {
      final match = newMatch(players: 2);
      expect(match.roundCloserIndex, isNull);

      for (var i = 0; i < kGridSize; i++) {
        match.editCell(1, i, RevealedGridCell(i % 2 == 0 ? 1 : 2));
      }

      expect(match.roundCloserIndex, 1);
    });

    test('the final lap runs one turn per other player', () {
      final match = newMatch(players: 3);
      for (var i = 0; i < kGridSize; i++) {
        match.editCell(0, i, RevealedGridCell(i % 2 == 0 ? 1 : 2));
      }
      expect(match.roundCloserIndex, 0);
      expect(match.finalLapTurnsRemaining, 2);

      match.skipTurn();
      expect(match.finalLapTurnsRemaining, 1);
      match.skipTurn();
      expect(match.finalLapTurnsRemaining, 0);
      expect(match.isRoundOver, isTrue);
    });
  });

  group('bookkeeping', () {
    test('turns advance the current player and clear the drawn card', () {
      final match = newMatch(players: 3);
      match.setDrawnCard(6);
      expect(match.currentPlayerIndex, 0);

      match.applyTurn(
        const TurnEntry(
          shape: TurnShape.drewAndKept,
          playerIndex: 0,
          cellIndex: 1,
          keptValue: 6,
          outflowValue: 3,
        ),
      );

      expect(match.currentPlayerIndex, 1);
      expect(match.drawnCard, isNull);
    });

    test('undo restores the previous table state', () {
      final match = newMatch();
      match.pushDiscard(7);
      match.editCell(0, 0, const RevealedGridCell(9));

      match.applyTurn(
        const TurnEntry(
          shape: TurnShape.tookDiscard,
          playerIndex: 0,
          cellIndex: 0,
        ),
      );
      expect(revealedValue(match, 0, 0), 7);

      match.undo();

      expect(revealedValue(match, 0, 0), 9);
      expect(match.discardPile, [7]);
      expect(match.currentPlayerIndex, 0);
    });

    test('an impossible entry is reported rather than thrown at the user', () {
      final match = newMatch();
      // Six -2s, but the deck holds five.
      for (var i = 0; i < 6; i++) {
        match.editCell(0, i, const RevealedGridCell(-2));
      }
      expect(match.consistencyError, isNotNull);
    });

    test('a new round clears the table and reopens the deal', () {
      final match = newMatch(players: 3);
      match.pushDiscard(4);
      dealTwoEach(match, {0: [1, 2], 1: [3, 4], 2: [5, 6]});
      match.skipTurn();

      match.startNextRound();

      expect(match.roundNumber, 2);
      expect(match.discardPile, isEmpty);
      expect(match.gridOf(0).cells.every((c) => c is HiddenGridCell), isTrue);
      // Who starts is settled by the new deal, not carried over or rotated.
      expect(match.isOpeningPhase, isTrue);
      expect(match.awaitingMyOpeningFlips, isTrue);
    });

    test('survives a round trip through storage', () {
      final match = newMatch(players: 4);
      match.pushDiscard(7);
      match.editCell(0, 0, const RevealedGridCell(9));
      match.editCell(2, 3, const RevealedGridCell(-1));
      match.setDrawnCard(5);

      final restored = MatchState.fromJson(match.toJson());

      expect(restored.seats, match.seats);
      expect(restored.discardPile, match.discardPile);
      expect(restored.drawnCard, 5);
      expect(revealedValue(restored, 0, 0), 9);
      expect(revealedValue(restored, 2, 3), -1);
    });
  });
}
