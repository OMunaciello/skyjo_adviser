import 'dart:math';

import 'action.dart';
import 'belief.dart';
import 'game_state.dart';
import 'rollout_policy.dart';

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
    this.policy = const GreedyRolloutPolicy(),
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
    final sim = _Sim(
      state: state,
      world: world,
      policy: policy,
      meanUnknown: meanUnknown,
      random: random,
    );
    sim.applyAction(action);
    sim.playOutRound(_maxTurnsPerRollout);
    return sim.score(state.currentPlayerIndex);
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

/// Mutable round simulator.
///
/// The public engine API is immutable, but rollouts are the hot path — a
/// single decision runs tens of thousands of them — so this deliberately
/// mutates flat per-player arrays instead of rebuilding immutable states.
class _Sim {
  final int playerCount;
  final int cellCount;
  final List<List<int>> values;
  final List<List<bool>> revealed;
  final List<List<bool>> removed;
  final List<RolloutPlayerView> views;
  final RolloutPolicy policy;
  final Random random;

  List<int> _drawPile;
  int _drawIndex = 0;
  late final List<int> _discarded;
  int? _discardTop;
  int? _closer;
  int _currentPlayer;
  final int? _drawnCard;

  _Sim({
    required PublicGameState state,
    required _World world,
    required this.policy,
    required double meanUnknown,
    required this.random,
  }) : playerCount = state.grids.length,
       cellCount = state.grids.first.cells.length,
       values = [for (final row in world.gridValues) List<int>.of(row)],
       revealed = [
         for (final grid in state.grids)
           [for (final cell in grid.cells) cell is! HiddenGridCell],
       ],
       removed = [
         for (final grid in state.grids)
           [for (final cell in grid.cells) cell is RemovedGridCell],
       ],
       views = [],
       _drawPile = world.drawPile,
       _currentPlayer = state.currentPlayerIndex,
       _drawnCard = state.drawnCard {
    _discarded = List<int>.of(state.discardPile);
    _discardTop = state.discardPileTop;
    for (var p = 0; p < playerCount; p++) {
      views.add(
        RolloutPlayerView(
          values[p],
          revealed[p],
          removed[p],
          meanUnknownCard: meanUnknown,
        ),
      );
    }
    // A player may already have gone out before this decision point.
    for (var p = 0; p < playerCount; p++) {
      if (_isOut(p)) {
        _closer = p;
        break;
      }
    }
  }

  /// Plays the candidate action for the advised player.
  void applyAction(AdvisorAction action) {
    final me = _currentPlayer;
    switch (action) {
      case DrawFromDeck():
        final card = _drawCard();
        if (card != null) {
          _applyMove(
            me,
            card,
            policy.choosePlacement(views[me], card, random, mustSwap: false),
          );
        }
      case TakeDiscardAndSwap(:final cellIndex):
        final card = _takeDiscardTop();
        if (card != null) _swap(me, cellIndex, card);
      case SwapDrawnCard(:final cellIndex):
        // Already in hand: it must not be drawn from the pile again.
        _swap(me, cellIndex, _requireDrawnCard());
      case DiscardDrawnAndReveal(:final cellIndex):
        _pushDiscard(_requireDrawnCard());
        _reveal(me, cellIndex);
    }
    if (_closer == null && _isOut(me)) _closer = me;
    _currentPlayer = (me + 1) % playerCount;
  }

  /// The card the advised player has already drawn and is holding.
  int _requireDrawnCard() {
    final card = _drawnCard;
    if (card == null) {
      throw StateError(
        'This action assumes a card is already in hand, but '
        'PublicGameState.drawnCard is null.',
      );
    }
    return card;
  }

  /// Runs policy-driven turns until the round ends.
  void playOutRound(int maxTurns) {
    var turns = 0;
    while (turns++ < maxTurns) {
      if (_closer != null && _currentPlayer == _closer) break;
      _takeTurn(_currentPlayer);
      if (_closer == null && _isOut(_currentPlayer)) _closer = _currentPlayer;
      _currentPlayer = (_currentPlayer + 1) % playerCount;
      if (_closer != null && _currentPlayer == _closer) break;
    }
  }

  void _takeTurn(int p) {
    final view = views[p];
    final top = _discardTop;
    if (top != null && policy.shouldTakeDiscard(view, top, random)) {
      final move = policy.choosePlacement(view, top, random, mustSwap: true);
      _takeDiscardTop();
      _applyMove(p, top, move);
      return;
    }
    final card = _drawCard();
    if (card == null) return;
    _applyMove(
      p,
      card,
      policy.choosePlacement(view, card, random, mustSwap: false),
    );
  }

  void _applyMove(int p, int card, RolloutMove move) {
    switch (move) {
      case RolloutSwap(:final cellIndex):
        _swap(p, cellIndex, card);
      case RolloutDiscardAndReveal(:final cellIndex):
        _pushDiscard(card);
        _reveal(p, cellIndex);
    }
  }

  void _swap(int p, int cellIndex, int card) {
    final displaced = values[p][cellIndex];
    values[p][cellIndex] = card;
    revealed[p][cellIndex] = true;
    _pushDiscard(displaced);
    _checkColumn(p, cellIndex);
  }

  void _reveal(int p, int cellIndex) {
    revealed[p][cellIndex] = true;
    _checkColumn(p, cellIndex);
  }

  /// Applies the three-in-a-column rule to the column [cellIndex] sits in.
  void _checkColumn(int p, int cellIndex) {
    if (cellCount != kGridSize) return;
    final column = columnOfCell(cellIndex);
    final indices = columnCellIndices(column);
    final first = values[p][indices.first];
    for (final i in indices) {
      if (!revealed[p][i] || removed[p][i] || values[p][i] != first) return;
    }
    for (final i in indices) {
      removed[p][i] = true;
      _pushDiscard(values[p][i]);
    }
  }

  bool _isOut(int p) {
    for (var i = 0; i < cellCount; i++) {
      if (!revealed[p][i] && !removed[p][i]) return false;
    }
    return true;
  }

  int? _drawCard() {
    if (_drawIndex >= _drawPile.length) {
      // Draw pile exhausted: reshuffle the discards back under the top card.
      final top = _discardTop;
      final recycled = List<int>.of(_discarded);
      if (top != null && recycled.isNotEmpty) recycled.removeLast();
      if (recycled.isEmpty) return null;
      recycled.shuffle(random);
      _drawPile = recycled;
      _drawIndex = 0;
      _discarded
        ..clear()
        ..addAll(top != null ? [top] : const <int>[]);
    }
    return _drawPile[_drawIndex++];
  }

  int? _takeDiscardTop() {
    final top = _discardTop;
    if (top == null) return null;
    if (_discarded.isNotEmpty) _discarded.removeLast();
    _discardTop = _discarded.isEmpty ? null : _discarded.last;
    return top;
  }

  void _pushDiscard(int card) {
    _discarded.add(card);
    _discardTop = card;
  }

  /// Final scores, including the round-closer doubling penalty.
  _Outcome score(int me) {
    final scores = List<int>.filled(playerCount, 0);
    for (var p = 0; p < playerCount; p++) {
      var sum = 0;
      for (var i = 0; i < cellCount; i++) {
        if (!removed[p][i]) sum += values[p][i];
      }
      scores[p] = sum;
    }

    final closer = _closer;
    if (closer != null && scores[closer] > 0) {
      var strictlyLowest = true;
      for (var p = 0; p < playerCount; p++) {
        if (p != closer && scores[p] <= scores[closer]) {
          strictlyLowest = false;
          break;
        }
      }
      if (!strictlyLowest) scores[closer] *= 2;
    }

    var bestOpponent = 0x7fffffff;
    for (var p = 0; p < playerCount; p++) {
      if (p != me && scores[p] < bestOpponent) bestOpponent = scores[p];
    }
    if (playerCount == 1) bestOpponent = 0;

    return _Outcome(
      scores[me].toDouble(),
      (scores[me] - bestOpponent).toDouble(),
    );
  }
}
