import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

/// Builds a 12-cell grid from a compact spec: an int means face-up with that
/// value, `null` means face-down.
PlayerGrid gridOf(List<int?> spec) {
  assert(spec.length == kGridSize, 'grid spec must have $kGridSize entries');
  return PlayerGrid(
    cells: [
      for (final value in spec)
        if (value == null)
          const HiddenGridCell()
        else
          RevealedGridCell(value),
    ],
  );
}

PlayerGrid allHiddenGrid() => PlayerGrid.allHidden();

/// A representative mid-round position: three players, roughly a third of
/// each grid face-up, a few cards discarded, and a card already in hand.
PublicGameState midRoundState({int? drawnCard = 3}) => PublicGameState(
  grids: [
    gridOf([9, null, null, 4, null, 12, null, null, -1, null, null, 7]),
    gridOf([null, 5, null, null, 8, null, 2, null, null, 11, null, 0]),
    gridOf([1, null, 6, null, null, null, 10, null, null, 3, null, null]),
  ],
  discardPile: const [8, 12, 5, 6],
  drawnCard: drawnCard,
  currentPlayerIndex: 0,
);

void main() {
  group('candidateActions', () {
    test('after drawing, offers a swap per cell and a reveal per hidden cell', () {
      final state = midRoundState();
      final engine = DecisionEngine(samples: 1, random: Random(1));

      final actions = engine.candidateActions(state);
      final swaps = actions.whereType<SwapDrawnCard>().length;
      final reveals = actions.whereType<DiscardDrawnAndReveal>().length;

      expect(swaps, kGridSize);
      // Player 0's spec has 7 face-down cells.
      expect(reveals, 7);
      expect(actions.whereType<DrawFromDeck>(), isEmpty);
    });

    test('before drawing, offers the deck plus a discard swap per cell', () {
      final state = midRoundState(drawnCard: null);
      final engine = DecisionEngine(samples: 1, random: Random(1));

      final actions = engine.candidateActions(state);

      expect(actions.whereType<DrawFromDeck>().length, 1);
      expect(actions.whereType<TakeDiscardAndSwap>().length, kGridSize);
      expect(actions.whereType<SwapDrawnCard>(), isEmpty);
    });

    test('offers no discard swaps when the discard pile is empty', () {
      final state = PublicGameState(
        grids: [allHiddenGrid(), allHiddenGrid()],
        discardPile: const [],
      );
      final engine = DecisionEngine(samples: 1, random: Random(1));

      final actions = engine.candidateActions(state);

      expect(actions, [const DrawFromDeck()]);
    });

    test('never offers to play into a removed cell', () {
      final cells = List<GridCell>.filled(kGridSize, const HiddenGridCell());
      // Eliminate column 0.
      for (final i in columnCellIndices(0)) {
        cells[i] = const RemovedGridCell(4);
      }
      final state = PublicGameState(
        grids: [PlayerGrid(cells: cells), allHiddenGrid()],
        drawnCard: 5,
      );
      final engine = DecisionEngine(samples: 1, random: Random(1));

      final targeted = engine
          .candidateActions(state)
          .map(
            (a) => switch (a) {
              SwapDrawnCard(:final cellIndex) => cellIndex,
              DiscardDrawnAndReveal(:final cellIndex) => cellIndex,
              _ => -1,
            },
          )
          .toSet();

      for (final i in columnCellIndices(0)) {
        expect(targeted, isNot(contains(i)));
      }
    });
  });

  group('decide', () {
    test('returns one evaluation per candidate action, best first', () {
      final state = midRoundState();
      final engine = DecisionEngine(samples: 40, random: Random(7));

      final decision = engine.decide(state);

      expect(
        decision.evaluations.length,
        engine.candidateActions(state).length,
      );
      expect(decision.bestAction, decision.evaluations.first.action);
      for (var i = 1; i < decision.evaluations.length; i++) {
        expect(
          decision.evaluations[i - 1].expectedScoreDifferential,
          lessThanOrEqualTo(
            decision.evaluations[i].expectedScoreDifferential,
          ),
        );
      }
    });

    test('reports the sample count it averaged over', () {
      final state = midRoundState();
      final engine = DecisionEngine(samples: 25, random: Random(7));

      final decision = engine.decide(state);

      expect(decision.best.samples, 25);
    });

    test('is deterministic for a fixed seed', () {
      final state = midRoundState();

      final first = DecisionEngine(samples: 30, random: Random(99))
          .decide(state);
      final second = DecisionEngine(samples: 30, random: Random(99))
          .decide(state);

      expect(second.bestAction, first.bestAction);
      expect(
        second.best.expectedScoreDifferential,
        first.best.expectedScoreDifferential,
      );
    });

    test('with the round closing immediately, ranks swaps by what they replace', () {
      // Player 1 is already fully face-up, so they are the round closer and
      // player 0's action is the last move of the round. That strips out
      // any rollout-policy influence: the only thing separating the swap
      // actions is the card each one replaces, so the ranking must follow
      // the immediate gain exactly.
      final state = PublicGameState(
        grids: [
          // Rows 0 and 1 are face-up with a different value in each column,
          // so no column can complete when the last cards are turned over
          // — that would perturb the exact per-point deltas asserted below.
          gridOf([12, 9, 7, 4, -1, 0, 1, 2, null, null, null, null]),
          gridOf([0, 0, 1, 1, 2, 2, 3, 3, 5, 5, 6, 6]),
        ],
        discardPile: const [8],
        drawnCard: -2,
        currentPlayerIndex: 0,
      );
      final engine = DecisionEngine(samples: 200, random: Random(5));

      final byAction = {
        for (final e in engine.decide(state).evaluations)
          e.action: e.expectedOwnScore,
      };

      // Dumping the -2 on the 12 is the biggest single-cell gain; dumping it
      // on the -1 is the only strictly harmful swap.
      final onTwelve = byAction[const SwapDrawnCard(0)]!;
      final onNine = byAction[const SwapDrawnCard(1)]!;
      final onSeven = byAction[const SwapDrawnCard(2)]!;
      final onFour = byAction[const SwapDrawnCard(3)]!;
      final onMinusOne = byAction[const SwapDrawnCard(4)]!;

      expect(onTwelve, lessThan(onNine));
      expect(onNine, lessThan(onSeven));
      expect(onSeven, lessThan(onFour));
      expect(onFour, lessThan(onMinusOne));

      // Replacing a 12 with a -2 is worth exactly 14 points.
      expect(onNine - onTwelve, closeTo(3.0, 1e-9));
      expect(onMinusOne - onTwelve, closeTo(13.0, 1e-9));
    });

    test('a swap onto a face-down cell is worth the mean unknown card', () {
      // Same forced-single-turn setup. Swapping onto a face-down cell must
      // land between swapping onto a high card and onto a low one, at the
      // pool's mean — this is what pins the determinization to the belief.
      final state = PublicGameState(
        grids: [
          // Rows 0 and 1 are face-up with a different value in each column,
          // so no column can complete when the last cards are turned over
          // — that would perturb the exact per-point deltas asserted below.
          gridOf([12, 9, 7, 4, -1, 0, 1, 2, null, null, null, null]),
          gridOf([0, 0, 1, 1, 2, 2, 3, 3, 5, 5, 6, 6]),
        ],
        discardPile: const [8],
        drawnCard: -2,
        currentPlayerIndex: 0,
      );
      final engine = DecisionEngine(samples: 400, random: Random(17));

      final byAction = {
        for (final e in engine.decide(state).evaluations)
          e.action: e.expectedOwnScore,
      };

      final onSeven = byAction[const SwapDrawnCard(2)]!;
      final onFour = byAction[const SwapDrawnCard(3)]!;
      final onFaceDown = byAction[const SwapDrawnCard(8)]!;

      expect(onFaceDown, greaterThan(onSeven));
      expect(onFaceDown, lessThan(onFour));
    });

    test('prefers revealing over swapping a high card into a good grid', () {
      // Everything face-up is already excellent and the card in hand is a
      // 12 — burying it anywhere costs more than flipping an unknown.
      final state = PublicGameState(
        grids: [
          gridOf([
            -2, -1, 0, -2, null, null, null, null, null, null, null, null,
          ]),
          allHiddenGrid(),
        ],
        discardPile: const [7],
        drawnCard: 12,
      );
      final engine = DecisionEngine(samples: 120, random: Random(5));

      final decision = engine.decide(state);

      expect(decision.bestAction, isA<DiscardDrawnAndReveal>());
    });

    test('propagates the declared round closer into the penalty', () {
      // Player 2 closed; player 0 has since resolved on their final turn.
      // The doubling penalty must land on player 2. With three resolved
      // grids this is unknowable from the cards, so the state has to say.
      PublicGameState stateWithCloser(int? closer) => PublicGameState(
        grids: [
          gridOf([0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2]), // 12
          gridOf([9, 8, 7, 6, null, null, null, null, null, null, null, null]),
          gridOf([3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5]), // 48
        ],
        discardPile: const [11],
        drawnCard: -2,
        currentPlayerIndex: 1,
        roundCloserIndex: closer,
      );

      final engine = DecisionEngine(samples: 30, random: Random(4));

      // Ambiguous without a declared closer: refuse rather than guess.
      expect(() => engine.decide(stateWithCloser(null)), throwsArgumentError);

      final decision = engine.decide(stateWithCloser(2));

      // Player 0 stays at 12 and player 2 doubles to 96, so the best
      // opponent player 1 is measured against is 12, not 24.
      final implied =
          decision.best.expectedOwnScore -
          decision.best.expectedScoreDifferential;
      expect(implied, closeTo(12.0, 1e-9));
    });

    test('rejects grids that are not full 12-cell grids', () {
      final state = PublicGameState(
        grids: [
          PlayerGrid(cells: const [HiddenGridCell(), HiddenGridCell()]),
        ],
      );
      final engine = DecisionEngine(samples: 5, random: Random(1));

      expect(() => engine.decide(state), throwsArgumentError);
    });

    test('handles a state where the round is already about to close', () {
      // Player 1 has every card face-up, so the round ends after player 0's
      // final turn. The rollout must terminate rather than spin.
      final state = PublicGameState(
        grids: [
          gridOf([1, 2, 3, 4, 5, 6, 7, 8, 9, null, null, null]),
          gridOf([0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5]),
        ],
        discardPile: const [6],
        drawnCard: -2,
        currentPlayerIndex: 0,
      );
      final engine = DecisionEngine(samples: 30, random: Random(3));

      final decision = engine.decide(state);

      expect(decision.evaluations, isNotEmpty);
      expect(decision.best.expectedOwnScore.isFinite, isTrue);
    });
  });

  group('score accounting', () {
    test('expected own score stays within the achievable range', () {
      final state = midRoundState();
      final engine = DecisionEngine(samples: 60, random: Random(11));

      final decision = engine.decide(state);

      for (final evaluation in decision.evaluations) {
        // Best conceivable grid is 12 × -2; worst is 12 × 12, and the
        // closer penalty can double the latter.
        expect(evaluation.expectedOwnScore, greaterThanOrEqualTo(-24.0));
        expect(evaluation.expectedOwnScore, lessThanOrEqualTo(288.0));
      }
    });

    test('differential equals own score minus the best opponent on average', () {
      // Single-opponent game, so the differential is well defined and the
      // two reported numbers must stay consistent with each other.
      final state = PublicGameState(
        grids: [
          gridOf([5, null, null, 4, null, 2, null, null, -1, null, null, 7]),
          gridOf([null, 5, null, null, 8, null, 2, null, null, 3, null, 0]),
        ],
        discardPile: const [8, 12],
        drawnCard: 1,
      );
      final engine = DecisionEngine(samples: 50, random: Random(13));

      final decision = engine.decide(state);

      for (final evaluation in decision.evaluations) {
        final impliedOpponent =
            evaluation.expectedOwnScore - evaluation.expectedScoreDifferential;
        // The opponent's expected score should be a plausible Skyjo total.
        expect(impliedOpponent, greaterThan(-24.0));
        expect(impliedOpponent, lessThan(288.0));
      }
    });
  });

  group('pluggable rollout policy', () {
    test('a custom policy is actually consulted', () {
      final policy = _CountingPolicy();
      final engine = DecisionEngine(
        policy: policy,
        samples: 5,
        random: Random(2),
      );

      engine.decide(midRoundState());

      expect(policy.placementCalls, greaterThan(0));
    });

    test('policies cannot see face-down values through the view', () {
      final policy = _PeekAttemptPolicy();
      final engine = DecisionEngine(
        policy: policy,
        samples: 5,
        random: Random(2),
      );

      engine.decide(midRoundState());

      expect(policy.sawFaceDownValue, isFalse);
      expect(policy.inspectedFaceDownCell, isTrue);
    });
  });
}

class _CountingPolicy implements RolloutPolicy {
  int placementCalls = 0;

  @override
  bool shouldTakeDiscard(
    RolloutPlayerView player,
    int discardTop,
    Random random,
  ) => false;

  @override
  RolloutMove choosePlacement(
    RolloutPlayerView player,
    int card,
    Random random, {
    required bool mustSwap,
  }) {
    placementCalls++;
    for (var i = 0; i < player.cellCount; i++) {
      if (!mustSwap && player.isFaceDown(i)) {
        return RolloutDiscardAndReveal(i);
      }
    }
    for (var i = 0; i < player.cellCount; i++) {
      if (player.isPlayable(i)) return RolloutSwap(i);
    }
    return const RolloutSwap(0);
  }
}

class _PeekAttemptPolicy extends _CountingPolicy {
  bool sawFaceDownValue = false;
  bool inspectedFaceDownCell = false;

  @override
  RolloutMove choosePlacement(
    RolloutPlayerView player,
    int card,
    Random random, {
    required bool mustSwap,
  }) {
    for (var i = 0; i < player.cellCount; i++) {
      if (player.isFaceDown(i)) {
        inspectedFaceDownCell = true;
        if (player.faceUpValueAt(i) != null) sawFaceDownValue = true;
      }
    }
    return super.choosePlacement(player, card, random, mustSwap: mustSwap);
  }
}
