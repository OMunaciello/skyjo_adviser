import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

PlayerGrid _allHidden(int count) =>
    PlayerGrid(cells: List.filled(count, const HiddenGridCell()));

void main() {
  group('BeliefState.fromPublicGameState', () {
    test(
      'with nothing revealed, remaining cards equal the full reference deck',
      () {
        final state = PublicGameState(grids: [_allHidden(12), _allHidden(12)]);
        final belief = BeliefState.fromPublicGameState(state);

        expect(belief.remainingCards.total, referenceDeckSize);
        for (final entry in kReferenceDeckComposition.entries) {
          expect(belief.remainingCards.countOf(entry.key), entry.value);
        }
      },
    );

    test(
      'subtracts revealed grid cells, discard pile history, and the drawn card',
      () {
        final state = PublicGameState(
          grids: [
            PlayerGrid(
              cells: const [
                RevealedGridCell(5),
                RevealedGridCell(-2),
                HiddenGridCell(),
              ],
            ),
            _allHidden(3),
          ],
          discardPile: const [0, 0, 7],
          drawnCard: 12,
        );
        final belief = BeliefState.fromPublicGameState(state);

        expect(belief.remainingCards.total, referenceDeckSize - 6);
        expect(belief.remainingCards.countOf(5), 9);
        expect(belief.remainingCards.countOf(-2), 4);
        expect(belief.remainingCards.countOf(0), 13);
        expect(belief.remainingCards.countOf(7), 9);
        expect(belief.remainingCards.countOf(12), 9);
      },
    );

    test('counts removed cards once, via the discard pile they land on', () {
      // Removed cards physically go to the discard pile, so that is where
      // they are entered. The grid cells retain their value for display
      // but must not be tallied again, or the pool loses six 9s instead of
      // three and discardPileTop could not be represented at all.
      final cells = List<GridCell>.filled(kGridSize, const HiddenGridCell());
      for (final i in columnCellIndices(0)) {
        cells[i] = const RemovedGridCell(9);
      }
      final state = PublicGameState(
        grids: [PlayerGrid(cells: cells), PlayerGrid.allHidden()],
        discardPile: const [9, 9, 9],
      );

      final belief = BeliefState.fromPublicGameState(state);

      expect(belief.remainingCards.countOf(9), 7);
      expect(belief.remainingCards.total, referenceDeckSize - 3);
      // The removal really did leave a 9 on top of the pile.
      expect(state.discardPileTop, 9);
    });

    test(
      'throws if a value is observed more times than the reference deck contains',
      () {
        final tooManyMinusTwos = PlayerGrid(
          cells: List.filled(6, const RevealedGridCell(-2)),
        );
        final state = PublicGameState(grids: [tooManyMinusTwos]);

        expect(() => BeliefState.fromPublicGameState(state), throwsStateError);
      },
    );
  });

  group('hiddenCardPosterior', () {
    test('sums to 1 when cards remain', () {
      final state = PublicGameState(grids: [_allHidden(12), _allHidden(12)]);
      final belief = BeliefState.fromPublicGameState(state);

      expect(belief.hiddenCardPosterior.totalProbability, closeTo(1.0, 1e-9));
    });

    test('probabilities are proportional to remaining counts', () {
      final state = PublicGameState(
        grids: [
          PlayerGrid(cells: const [HiddenGridCell()]),
        ],
        // Exhaust every -2 via the discard pile.
        discardPile: List.filled(5, -2),
      );
      final belief = BeliefState.fromPublicGameState(state);
      final posterior = belief.hiddenCardPosterior;

      expect(belief.remainingCards.countOf(-2), 0);
      expect(posterior.probabilityOf(-2), 0.0);
      expect(
        posterior.probabilityOf(0),
        closeTo(15 / (referenceDeckSize - 5), 1e-9),
      );
      expect(
        posterior.probabilityOf(7),
        closeTo(10 / (referenceDeckSize - 5), 1e-9),
      );
      expect(posterior.totalProbability, closeTo(1.0, 1e-9));
    });

    test('respects the finite remaining count as more of a value is seen', () {
      final state = PublicGameState(
        grids: [
          PlayerGrid(cells: const [HiddenGridCell()]),
        ],
        discardPile: List.filled(9, 12),
      );
      final belief = BeliefState.fromPublicGameState(state);

      // Only 1 of the 10 reference `12`s is left.
      expect(belief.remainingCards.countOf(12), 1);
      expect(
        belief.hiddenCardPosterior.probabilityOf(12),
        closeTo(1 / (referenceDeckSize - 9), 1e-9),
      );
    });

    test('is empty once every card is accounted for', () {
      final everyCard = [
        for (final entry in kReferenceDeckComposition.entries)
          for (var i = 0; i < entry.value; i++) entry.key,
      ];
      final state = PublicGameState(grids: const [], discardPile: everyCard);
      final belief = BeliefState.fromPublicGameState(state);

      expect(belief.remainingCards.total, 0);
      expect(belief.hiddenCardPosterior.totalProbability, 0.0);
    });
  });

  group('posteriorForCell', () {
    test('matches hiddenCardPosterior for a hidden cell', () {
      final state = PublicGameState(grids: [_allHidden(3)]);
      final belief = BeliefState.fromPublicGameState(state);

      final posterior = belief.posteriorForCell((
        playerIndex: 0,
        cellIndex: 1,
      ), state);

      expect(posterior.probabilityOf(0), belief.hiddenCardPosterior.probabilityOf(0));
      expect(posterior.totalProbability, closeTo(1.0, 1e-9));
    });

    test('works for an opponent cell, not just the player\'s own', () {
      final state = PublicGameState(grids: [_allHidden(3), _allHidden(3)]);
      final belief = BeliefState.fromPublicGameState(state);

      final ownCell = belief.posteriorForCell((
        playerIndex: 0,
        cellIndex: 0,
      ), state);
      final opponentCell = belief.posteriorForCell((
        playerIndex: 1,
        cellIndex: 2,
      ), state);

      expect(ownCell.probabilityOf(6), opponentCell.probabilityOf(6));
    });

    test('throws for a cell removed by the three-in-a-column rule', () {
      // A removed card's value is public — everyone at the table saw it —
      // so returning the generic hidden posterior would be a silently
      // wrong answer rather than an estimate.
      final cells = List<GridCell>.filled(kGridSize, const HiddenGridCell());
      for (final i in columnCellIndices(0)) {
        cells[i] = const RemovedGridCell(9);
      }
      final state = PublicGameState(
        grids: [PlayerGrid(cells: cells), PlayerGrid.allHidden()],
      );
      final belief = BeliefState.fromPublicGameState(state);

      expect(
        () => belief.posteriorForCell((playerIndex: 0, cellIndex: 0), state),
        throwsArgumentError,
      );
    });

    test('throws for an already-revealed cell', () {
      final state = PublicGameState(
        grids: [
          PlayerGrid(cells: const [RevealedGridCell(9)]),
        ],
      );
      final belief = BeliefState.fromPublicGameState(state);

      expect(
        () => belief.posteriorForCell((playerIndex: 0, cellIndex: 0), state),
        throwsArgumentError,
      );
    });
  });

  group('across a simulated sequence of turns', () {
    test('remaining cards and posterior update as more cards get revealed', () {
      // Turn 0: two players, 4-cell grids each, everything face-down.
      final turn0 = PublicGameState(grids: [_allHidden(4), _allHidden(4)]);
      final belief0 = BeliefState.fromPublicGameState(turn0);
      expect(belief0.remainingCards.total, referenceDeckSize);
      expect(belief0.hiddenCardPosterior.totalProbability, closeTo(1.0, 1e-9));

      // Turn 1: player 0 draws a 12 and places it, revealing grid[0][0].
      final turn1 = PublicGameState(
        grids: [
          PlayerGrid(
            cells: const [
              RevealedGridCell(12),
              HiddenGridCell(),
              HiddenGridCell(),
              HiddenGridCell(),
            ],
          ),
          _allHidden(4),
        ],
      );
      final belief1 = BeliefState.fromPublicGameState(turn1);
      expect(belief1.remainingCards.total, referenceDeckSize - 1);
      expect(belief1.remainingCards.countOf(12), 9);

      // Turn 2: player 1 discards a 3 and flips grid[1][2] to a -1.
      final turn2 = PublicGameState(
        grids: [
          turn1.grids[0],
          PlayerGrid(
            cells: const [
              HiddenGridCell(),
              HiddenGridCell(),
              RevealedGridCell(-1),
              HiddenGridCell(),
            ],
          ),
        ],
        discardPile: const [3],
      );
      final belief2 = BeliefState.fromPublicGameState(turn2);
      expect(belief2.remainingCards.total, referenceDeckSize - 3);
      expect(belief2.remainingCards.countOf(3), 9);
      expect(belief2.remainingCards.countOf(-1), 9);
      // The earlier reveal is still accounted for.
      expect(belief2.remainingCards.countOf(12), 9);

      // Turn 3: player 0 draws a 0, not yet placed.
      final turn3 = PublicGameState(
        grids: turn2.grids,
        discardPile: turn2.discardPile,
        drawnCard: 0,
      );
      final belief3 = BeliefState.fromPublicGameState(turn3);
      expect(belief3.remainingCards.total, referenceDeckSize - 4);
      expect(belief3.remainingCards.countOf(0), 14);

      final posterior3 = belief3.hiddenCardPosterior;
      expect(posterior3.totalProbability, closeTo(1.0, 1e-9));
      expect(
        posterior3.probabilityOf(0),
        closeTo(14 / (referenceDeckSize - 4), 1e-9),
      );

      // A still-hidden grid cell's posterior reflects the same running
      // totals as the raw remaining-card multiset.
      final hiddenCellPosterior = belief3.posteriorForCell((
        playerIndex: 1,
        cellIndex: 0,
      ), turn3);
      expect(
        hiddenCellPosterior.probabilityOf(0),
        closeTo(14 / (referenceDeckSize - 4), 1e-9),
      );
    });
  });
}
