import 'dart:math';

import 'action.dart';
import 'belief.dart';
import 'game_state.dart';
import 'rollout_policy.dart';
import 'round_simulation.dart';

/// What Monte Carlo determinization concluded about one candidate action.
class ActionEvaluation {
  final AdvisorAction action;

  /// Mean end-of-round score for the advised player. Lower is better.
  ///
  /// Includes the doubling penalty applied when the player who ends the
  /// round fails to finish strictly lowest.
  final double expectedOwnScore;

  /// Mean of (own score − best opponent score). Lower is better; negative
  /// means winning the round on average.
  ///
  /// This is what actions are ranked by: it captures the fact that a
  /// slightly worse absolute score can still be the better move if it hurts
  /// the leader more.
  final double expectedScoreDifferential;

  /// Number of sampled worlds this average is over.
  final int samples;

  const ActionEvaluation({
    required this.action,
    required this.expectedOwnScore,
    required this.expectedScoreDifferential,
    required this.samples,
  });

  @override
  String toString() =>
      '$action → differential ${expectedScoreDifferential.toStringAsFixed(2)}, '
      'own ${expectedOwnScore.toStringAsFixed(2)} (n=$samples)';
}

/// The engine's recommendation at a decision point.
class Decision {
  /// Every candidate action, best first.
  final List<ActionEvaluation> evaluations;

  const Decision({required this.evaluations});

  ActionEvaluation get best => evaluations.first;

  AdvisorAction get bestAction => best.action;
}

/// Decision-time search by Monte Carlo determinization (PIMC).
///
/// For each of [samples] sampled worlds consistent with the belief state,
/// every candidate action is played out to the end of the round under
/// [policy], and the terminal scores are averaged per action.
///
/// All candidate actions are evaluated against the *same* sampled worlds
/// (common random numbers, including the policy's own random stream). The
/// comparison between actions is therefore paired, which removes most of
/// the sampling noise that would otherwise swamp small differences between
/// two similar moves.
class DecisionEngine {
  final RolloutPolicy policy;

  /// Number of determinized worlds per decision.
  final int samples;

  final Random _random;

  /// Hard cap on simulated turns per rollout, so a pathological policy or
  /// state can't spin forever.
  static const int _maxTurnsPerRollout = 400;

  DecisionEngine({
    this.policy = const WeightedRolloutPolicy(),
    this.samples = 300,
    Random? random,
  }) : _random = random ?? Random();

  /// Legal actions at [state]'s decision point.
  List<AdvisorAction> candidateActions(PublicGameState state) {
    final grid = state.grids[state.currentPlayerIndex];
    final actions = <AdvisorAction>[];

    if (state.drawnCard != null) {
      for (var i = 0; i < grid.cells.length; i++) {
        if (grid.cells[i] is RemovedGridCell) continue;
        actions.add(SwapDrawnCard(i));
        if (grid.cells[i] is HiddenGridCell) {
          actions.add(DiscardDrawnAndReveal(i));
        }
      }
      return actions;
    }

    actions.add(const DrawFromDeck());
    if (state.discardPileTop != null) {
      for (var i = 0; i < grid.cells.length; i++) {
        if (grid.cells[i] is RemovedGridCell) continue;
        actions.add(TakeDiscardAndSwap(i));
      }
    }
    return actions;
  }

  /// Evaluates every candidate action at [state] and ranks them.
  ///
  /// Throws an [ArgumentError] if the grids aren't full [kGridSize] grids —
  /// the round simulation depends on the 3×4 shape for column elimination.
  Decision decide(PublicGameState state) {
    for (var p = 0; p < state.grids.length; p++) {
      if (state.grids[p].cells.length != kGridSize) {
        throw ArgumentError(
          'Player $p has ${state.grids[p].cells.length} cells; the decision '
          'engine requires full $kGridSize-cell grids.',
        );
      }
    }

    final belief = BeliefState.fromPublicGameState(state);
    final actions = candidateActions(state);
    if (actions.isEmpty) {
      throw StateError('No legal actions at this decision point.');
    }

    final meanUnknown = _meanOf(belief);
    final ownTotals = List<double>.filled(actions.length, 0);
    final diffTotals = List<double>.filled(actions.length, 0);

    final pool = belief.remainingCards.toFlatList();
    final hiddenCells = _hiddenCellRefs(state);

    for (var s = 0; s < samples; s++) {
      final world = _sampleWorld(state, pool, hiddenCells);
      // Same seed for every action, so policy randomness is paired too.
      final worldSeed = _random.nextInt(1 << 30);

      for (var a = 0; a < actions.length; a++) {
        final outcome = _rollout(
          state: state,
          world: world,
          action: actions[a],
          meanUnknown: meanUnknown,
          random: Random(worldSeed),
        );
        ownTotals[a] += outcome.ownScore;
        diffTotals[a] += outcome.differential;
      }
    }

    final evaluations = [
      for (var a = 0; a < actions.length; a++)
        ActionEvaluation(
          action: actions[a],
          expectedOwnScore: ownTotals[a] / samples,
          expectedScoreDifferential: diffTotals[a] / samples,
          samples: samples,
        ),
    ]..sort(
      (x, y) =>
          x.expectedScoreDifferential.compareTo(y.expectedScoreDifferential),
    );

    return Decision(evaluations: evaluations);
  }

  double _meanOf(BeliefState belief) {
    final remaining = belief.remainingCards;
    final total = remaining.total;
    if (total == 0) return 0;
    var sum = 0;
    for (final value in remaining.distinctValues) {
      sum += value * remaining.countOf(value);
    }
    return sum / total;
  }

  List<CellRef> _hiddenCellRefs(PublicGameState state) => [
    for (var p = 0; p < state.grids.length; p++)
      for (var c = 0; c < state.grids[p].cells.length; c++)
        if (state.grids[p].cells[c] is HiddenGridCell)
          (playerIndex: p, cellIndex: c),
  ];

  /// Deals [pool] out to the face-down cells; whatever is left over is the
  /// draw pile, in order.
  _World _sampleWorld(
    PublicGameState state,
    List<int> pool,
    List<CellRef> hiddenCells,
  ) {
    final shuffled = List<int>.of(pool)..shuffle(_random);
    final gridValues = [
      for (final grid in state.grids)
        [
          for (final cell in grid.cells)
            switch (cell) {
              HiddenGridCell() => 0,
              RevealedGridCell(:final value) => value,
              RemovedGridCell(:final value) => value,
            },
        ],
    ];

    var cursor = 0;
    for (final ref in hiddenCells) {
      gridValues[ref.playerIndex][ref.cellIndex] = shuffled[cursor++];
    }
    return _World(
      gridValues: gridValues,
      drawPile: shuffled.sublist(cursor),
    );
  }

  _Outcome _rollout({
    required PublicGameState state,
    required _World world,
    required AdvisorAction action,
    required double meanUnknown,
    required Random random,
  }) {
    final simulation = RoundSimulation.fromDeterminizedState(
      state: state,
      gridValues: world.gridValues,
      drawPile: world.drawPile,
      // Opponents are modelled as playing the same heuristic we roll out
      // with; per-opponent profiles plug in here later.
      policies: List.filled(state.grids.length, policy),
      meanUnknownCard: meanUnknown,
      random: random,
    );
    simulation.applyAction(action);
    simulation.playOut(maxTurns: _maxTurnsPerRollout);

    final outcome = simulation.outcome();
    final me = state.currentPlayerIndex;
    return _Outcome(
      outcome.scoreFor(me).toDouble(),
      outcome.differentialFor(me).toDouble(),
    );
  }
}

/// One determinized assignment of hidden cards.
class _World {
  final List<List<int>> gridValues;
  final List<int> drawPile;

  const _World({required this.gridValues, required this.drawPile});
}

class _Outcome {
  final double ownScore;
  final double differential;

  const _Outcome(this.ownScore, this.differential);
}

