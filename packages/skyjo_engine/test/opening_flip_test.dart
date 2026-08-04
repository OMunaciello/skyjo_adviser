import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

PlayerGrid gridWith(Map<int, int> faceUp) => PlayerGrid(
  cells: [
    for (var i = 0; i < kGridSize; i++)
      if (faceUp.containsKey(i))
        RevealedGridCell(faceUp[i]!)
      else
        const HiddenGridCell(),
  ],
);

PublicGameState stateWith(List<PlayerGrid> grids) =>
    PublicGameState(grids: grids);

void main() {
  group('openingFlipsRemaining', () {
    test('a freshly dealt grid owes both cards', () {
      expect(openingFlipsRemaining(PlayerGrid.allHidden()), 2);
    });

    test('counts down as cards are turned up, and stops at zero', () {
      expect(openingFlipsRemaining(gridWith({0: 5})), 1);
      expect(openingFlipsRemaining(gridWith({0: 5, 7: -1})), 0);
      expect(openingFlipsRemaining(gridWith({0: 5, 7: -1, 9: 3})), 0);
    });
  });

  group('candidateFlips', () {
    final advisor = OpeningFlipAdvisor(samples: 1);

    test('collapses the 66 possible pairs to one per column shape', () {
      final flips = advisor.candidateFlips(
        stateWith([PlayerGrid.allHidden(), PlayerGrid.allHidden()]),
      );

      expect(flips, hasLength(2));
      expect(flips.every((flip) => flip.cellIndices.length == 2), isTrue);
      // Exactly one of each shape: rows and column identity carry no rules
      // meaning, so those are the only two openings that differ.
      expect(flips.where((flip) => flip.isSingleColumn), hasLength(1));
      expect(flips.where((flip) => !flip.isSingleColumn), hasLength(1));
    });

    test('with one card already up, the choice is its column or another', () {
      final flips = advisor.candidateFlips(
        stateWith([gridWith({0: 12}), PlayerGrid.allHidden()]),
      );

      expect(flips, hasLength(2));
      expect(flips.every((flip) => flip.cellIndices.length == 1), isTrue);
      // Column 0 holds the face-up 12; the alternative is any other column.
      expect(flips.where((flip) => flip.columns.single == 0), hasLength(1));
      expect(flips.where((flip) => flip.columns.single != 0), hasLength(1));
    });

    test('only ever proposes cells that are still face-down', () {
      final grid = gridWith({0: 12});
      final flips = advisor.candidateFlips(
        stateWith([grid, PlayerGrid.allHidden()]),
      );

      for (final flip in flips) {
        for (final cell in flip.cellIndices) {
          expect(grid.cells[cell], isA<HiddenGridCell>());
        }
      }
    });

    test('is empty once the opening cards are up', () {
      final flips = advisor.candidateFlips(
        stateWith([gridWith({0: 5, 6: 8}), PlayerGrid.allHidden()]),
      );

      expect(flips, isEmpty);
    });

    test('rejects a grid that is not a full 3x4', () {
      expect(
        () => advisor.candidateFlips(
          stateWith([
            const PlayerGrid(cells: [HiddenGridCell(), HiddenGridCell()]),
          ]),
        ),
        throwsArgumentError,
      );
    });
  });

  group('openingStartPlayer', () {
    test('the highest total starts', () {
      final starter = openingStartPlayer([
        gridWith({0: 3, 1: 4}), // 7
        gridWith({0: 12, 1: -2}), // 10
        gridWith({0: 5, 1: 1}), // 6
      ]);

      expect(starter, 1);
    });

    test('a tied total is broken by the highest single card', () {
      final starter = openingStartPlayer([
        gridWith({0: 5, 1: 5}), // 10, highest 5
        gridWith({0: 12, 1: -2}), // 10, highest 12
      ]);

      expect(starter, 1);
    });

    test('a fully tied total falls back to seat order', () {
      final starter = openingStartPlayer([
        gridWith({0: 5, 1: 5}),
        gridWith({4: 5, 5: 5}),
      ]);

      expect(starter, 0);
    });

    test('is null while anyone still has cards to turn up', () {
      final starter = openingStartPlayer([
        gridWith({0: 3, 1: 4}),
        gridWith({0: 12}),
      ]);

      expect(starter, isNull);
    });
  });

  group('advise', () {
    test('ranks both openings over the same sampled deals', () {
      final advisor = OpeningFlipAdvisor(
        samples: 60,
        random: Random(20260804),
      );
      final decision = advisor.advise(
        stateWith([PlayerGrid.allHidden(), PlayerGrid.allHidden()]),
      );

      expect(decision.evaluations, hasLength(2));
      expect(decision.best.samples, 60);
      // Sorted by differential, lowest first.
      expect(
        decision.best.expectedScoreDifferential,
        lessThanOrEqualTo(
          decision.evaluations.last.expectedScoreDifferential,
        ),
      );
      // Both flips are two cells of the advised player's own grid.
      for (final evaluation in decision.evaluations) {
        expect(evaluation.flip.cellIndices, hasLength(2));
        expect(
          evaluation.flip.cellIndices.every((i) => i >= 0 && i < kGridSize),
          isTrue,
        );
      }
    });

    test('reports how often the flip leaves you first to move', () {
      final advisor = OpeningFlipAdvisor(
        samples: 80,
        random: Random(7),
      );
      final decision = advisor.advise(
        stateWith([
          PlayerGrid.allHidden(),
          PlayerGrid.allHidden(),
          PlayerGrid.allHidden(),
        ]),
      );

      for (final evaluation in decision.evaluations) {
        expect(evaluation.startProbability, inInclusiveRange(0, 1));
      }
      // Which cells you flip cannot change which values you turn up, so no
      // candidate should be meaningfully better at winning the deal. A wide
      // band here: the point is that it is not 0 or 1 for either.
      final probabilities = [
        for (final e in decision.evaluations) e.startProbability,
      ];
      expect(probabilities.reduce(min), greaterThan(0.1));
      expect(probabilities.reduce(max), lessThan(0.7));
    });

    test('margin is the paired gap to the runner-up, with its error', () {
      final advisor = OpeningFlipAdvisor(
        samples: 40,
        random: Random(99),
      );
      final decision = advisor.advise(
        stateWith([PlayerGrid.allHidden(), PlayerGrid.allHidden()]),
      );

      // The runner-up is by definition no better than the best.
      expect(decision.margin, isNotNull);
      expect(decision.margin, greaterThanOrEqualTo(0));
      expect(decision.marginStandardError, greaterThan(0));
      expect(
        decision.isConclusive,
        decision.margin! > 2 * decision.marginStandardError!,
      );
    });

    test('refuses once the advised player has already flipped', () {
      final advisor = OpeningFlipAdvisor(samples: 1);

      expect(
        () => advisor.advise(
          stateWith([gridWith({0: 5, 6: 8}), PlayerGrid.allHidden()]),
        ),
        throwsStateError,
      );
    });

    test('rejects an entry that cannot come from the reference deck', () {
      final advisor = OpeningFlipAdvisor(samples: 1);

      expect(
        () => advisor.advise(
          stateWith([
            gridWith({0: -2}),
            PlayerGrid(
              cells: [
                for (var i = 0; i < kGridSize; i++)
                  if (i < 5) const RevealedGridCell(-2) else const HiddenGridCell(),
              ],
            ),
          ]),
        ),
        throwsStateError,
      );
    });
  });
}
