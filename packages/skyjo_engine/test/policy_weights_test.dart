import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

RolloutPlayerView viewOf(
  List<int?> faceUp, {
  double meanUnknownCard = 5.0,
  List<int> removed = const [],
}) {
  final values = <int>[];
  final revealedFlags = <bool>[];
  final removedFlags = <bool>[];
  for (var i = 0; i < faceUp.length; i++) {
    values.add(faceUp[i] ?? 0);
    revealedFlags.add(faceUp[i] != null);
    removedFlags.add(removed.contains(i));
  }
  return RolloutPlayerView(
    values,
    revealedFlags,
    removedFlags,
    meanUnknownCard: meanUnknownCard,
  );
}

/// 12 cells, all face-down except the given index → value pairs.
List<int?> grid(Map<int, int> faceUp) => [
  for (var i = 0; i < kGridSize; i++) faceUp[i],
];

void main() {
  group('PolicyWeights', () {
    test('defaults score every effect at face value except hidden cells', () {
      const weights = PolicyWeights.defaults;

      expect(weights.columnCompletionWeight, 1.0);
      expect(weights.swapGainThreshold, 0.0);
      expect(weights.discardTakeMargin, 0.0);
      expect(weights.closeRoundUrgency, 0.0);

      // Calibrated, not risk-neutral: face-down cells are deliberately
      // valued below their raw expectation. Self-play puts the optimum on a
      // plateau of roughly 0.50-0.75.
      expect(weights.hiddenCellWeight, lessThan(1.0));
      expect(weights.hiddenCellWeight, inInclusiveRange(0.50, 0.75));
    });

    test('neutral is the untuned control', () {
      expect(PolicyWeights.neutral.hiddenCellWeight, 1.0);
      expect(PolicyWeights.neutral, isNot(PolicyWeights.defaults));
    });

    test('copyWith changes only the named weight', () {
      const base = PolicyWeights.defaults;

      final tuned = base.copyWith(hiddenCellWeight: 1.4);

      expect(tuned.hiddenCellWeight, 1.4);
      expect(tuned.columnCompletionWeight, base.columnCompletionWeight);
      expect(tuned.swapGainThreshold, base.swapGainThreshold);
    });

    test('round-trips through toMap/fromMap', () {
      const weights = PolicyWeights(
        hiddenCellWeight: 1.2,
        columnCompletionWeight: 0.8,
        columnProgressWeight: 0.5,
        swapGainThreshold: 1.5,
        discardTakeMargin: 0.25,
        closeRoundUrgency: 2.0,
      );

      expect(PolicyWeights.fromMap(weights.toMap()), weights);
    });

    test('fromMap fills missing keys from the defaults', () {
      final weights = PolicyWeights.fromMap({'hiddenCellWeight': 2.0});

      expect(weights.hiddenCellWeight, 2.0);
      expect(
        weights.columnCompletionWeight,
        PolicyWeights.defaults.columnCompletionWeight,
      );
    });

    test('fromMap rejects an unknown weight name', () {
      expect(
        () => PolicyWeights.fromMap({'hiddenCelWeight': 2.0}),
        throwsArgumentError,
      );
    });

    test('value equality holds', () {
      expect(
        const PolicyWeights(hiddenCellWeight: 1.1),
        const PolicyWeights(hiddenCellWeight: 1.1),
      );
      expect(
        const PolicyWeights(hiddenCellWeight: 1.1).hashCode,
        const PolicyWeights(hiddenCellWeight: 1.1).hashCode,
      );
      expect(
        const PolicyWeights(hiddenCellWeight: 1.1),
        isNot(const PolicyWeights(hiddenCellWeight: 1.2)),
      );
    });
  });

  group('WeightedRolloutPolicy placement', () {
    final random = Random(1);

    test('swaps onto the highest face-up card by default', () {
      const policy = WeightedRolloutPolicy();
      final view = viewOf(grid({0: 12, 1: 4, 2: -1}));

      final move = policy.choosePlacement(view, 0, random, mustSwap: true);

      expect((move as RolloutSwap).cellIndex, 0);
    });

    test('hiddenCellWeight above 1 makes face-down cells swap targets', () {
      // Face-up 6 vs a face-down cell worth 5 at neutral weighting: the 6
      // wins. Weighting hidden cells up to 5 * 1.5 = 7.5 flips the choice.
      final view = viewOf(grid({0: 6}), meanUnknownCard: 5.0);

      final neutral = const WeightedRolloutPolicy()
          .choosePlacement(view, 0, random, mustSwap: true);
      final pessimistic = const WeightedRolloutPolicy(
        PolicyWeights(hiddenCellWeight: 1.5),
      ).choosePlacement(view, 0, random, mustSwap: true);

      expect((neutral as RolloutSwap).cellIndex, 0);
      expect((pessimistic as RolloutSwap).cellIndex, isNot(0));
    });

    test('completing a column of high cards beats a bigger plain gain', () {
      // Column 0 is cells 0, 4, 8. Two 9s are already up there, and cell 1
      // holds a 12. Plain gain says dump the 9 on the 12 (gain 3); the
      // column rule says completing 3x9 removes 27 points instead.
      final view = viewOf(grid({0: 9, 4: 9, 1: 12}));

      final move = const WeightedRolloutPolicy()
          .choosePlacement(view, 9, random, mustSwap: true);

      expect((move as RolloutSwap).cellIndex, 8);
    });

    test('column completion is declined when the cards are negative', () {
      // Completing a column of -2s would remove -6, raising the score. The
      // signed weighting must treat that as a cost, not a bonus.
      final view = viewOf(grid({0: -2, 4: -2, 1: 12}));

      final move = const WeightedRolloutPolicy()
          .choosePlacement(view, -2, random, mustSwap: true);

      expect((move as RolloutSwap).cellIndex, isNot(8));
    });

    test('columnCompletionWeight of 0 disables the column preference', () {
      final view = viewOf(grid({0: 9, 4: 9, 1: 12}));

      final move = const WeightedRolloutPolicy(
        PolicyWeights(columnCompletionWeight: 0, columnProgressWeight: 0),
      ).choosePlacement(view, 9, random, mustSwap: true);

      expect((move as RolloutSwap).cellIndex, 1);
    });

    test('swapGainThreshold makes the policy prefer revealing', () {
      // Swapping a 4 onto a face-down cell worth 5 gains only 1.
      final view = viewOf(grid({0: 5, 1: 5}), meanUnknownCard: 5.0);

      final eager = const WeightedRolloutPolicy()
          .choosePlacement(view, 4, random, mustSwap: false);
      final picky = const WeightedRolloutPolicy(
        PolicyWeights(swapGainThreshold: 3.0),
      ).choosePlacement(view, 4, random, mustSwap: false);

      expect(eager, isA<RolloutSwap>());
      expect(picky, isA<RolloutDiscardAndReveal>());
    });

    test('mustSwap always yields a swap, even at a high threshold', () {
      final view = viewOf(grid({0: 5}), meanUnknownCard: 5.0);

      final move = const WeightedRolloutPolicy(
        PolicyWeights(swapGainThreshold: 100.0),
      ).choosePlacement(view, 4, random, mustSwap: true);

      expect(move, isA<RolloutSwap>());
    });

    test('never targets a removed cell', () {
      final view = viewOf(grid({0: 12, 1: 3}), removed: const [0]);

      final move = const WeightedRolloutPolicy()
          .choosePlacement(view, 0, random, mustSwap: true);

      expect((move as RolloutSwap).cellIndex, isNot(0));
    });
  });

  group('WeightedRolloutPolicy discard decision', () {
    final random = Random(2);

    test('takes a discard clearly better than an average draw', () {
      final view = viewOf(grid({0: 12}), meanUnknownCard: 5.0);

      expect(
        const WeightedRolloutPolicy().shouldTakeDiscard(view, -2, random),
        isTrue,
      );
    });

    test('declines a discard worse than an average draw', () {
      final view = viewOf(grid({0: 12}), meanUnknownCard: 5.0);

      expect(
        const WeightedRolloutPolicy().shouldTakeDiscard(view, 11, random),
        isFalse,
      );
    });

    test('discardTakeMargin makes the policy hold out for the deck', () {
      final view = viewOf(grid({0: 12}), meanUnknownCard: 5.0);

      // A 4 beats an average 5 by 1 — enough at margin 0, not at margin 3.
      expect(
        const WeightedRolloutPolicy().shouldTakeDiscard(view, 4, random),
        isTrue,
      );
      expect(
        const WeightedRolloutPolicy(
          PolicyWeights(discardTakeMargin: 3.0),
        ).shouldTakeDiscard(view, 4, random),
        isFalse,
      );
    });
  });
}
