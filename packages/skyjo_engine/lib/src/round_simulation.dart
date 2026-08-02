import 'dart:math';

import 'action.dart';
import 'game_state.dart';
import 'rollout_policy.dart';

/// Final scores for one played-out round.
class RoundOutcome {
  /// Per-player totals, with the closer's doubling penalty already applied.
  final List<int> scores;

  /// The player who ended the round by resolving their whole grid, or `null`
  /// if the round stopped without anyone going out.
  final int? closerIndex;

  const RoundOutcome({required this.scores, required this.closerIndex});

  int scoreFor(int player) => scores[player];

  /// [player]'s score minus the best opponent's. Lower is better; negative
  /// means winning the round.
  int differentialFor(int player) {
    if (scores.length == 1) return scores[player];
    var bestOpponent = 0x7fffffff;
    for (var p = 0; p < scores.length; p++) {
      if (p != player && scores[p] < bestOpponent) bestOpponent = scores[p];
    }
    return scores[player] - bestOpponent;
  }

  /// Indices of every player tied for the lowest score.
  List<int> get winners {
    final lowest = scores.reduce(min);
    return [
      for (var p = 0; p < scores.length; p++)
        if (scores[p] == lowest) p,
    ];
  }
}

/// Mutable simulation of a single Skyjo round from full knowledge.
///
/// Two callers share this so the rules exist in exactly one place: the PIMC
/// search plays it forward from a determinized world, and the self-play
/// harness in `tools/calibration` plays it forward from a freshly dealt
/// deck.
///
/// The rest of the engine is immutable, but this is the hot path — a single
/// decision runs tens of thousands of rounds — so it deliberately mutates
/// flat per-player arrays instead of rebuilding immutable states.
class RoundSimulation {
  final int playerCount;
  final int cellCount;
  final List<List<int>> values;
  final List<List<bool>> revealed;
  final List<List<bool>> removed;
  final List<RolloutPlayerView> views;

  /// One policy per player, so self-play can pit configurations against
  /// each other. The search passes the same policy for every seat.
  final List<RolloutPolicy> policies;

  final Random random;

  /// The card already in hand when the simulation starts, if any. Only the
  /// pre-drawn-card actions consume it; it is never dealt from the pile.
  final int? drawnCard;

  late List<int> _drawPile;
  int _drawIndex = 0;
  final List<int> _discarded;
  int? _discardTop;
  int? _closerIndex;
  int _currentPlayer;

  /// Builds a simulation over grids whose values are all known.
  ///
  /// [gridValues], [revealed] and [removed] are copied, so callers may reuse
  /// the same determinized world across several candidate actions.
  RoundSimulation({
    required List<List<int>> gridValues,
    required List<List<bool>> revealed,
    required List<List<bool>> removed,
    required List<int> drawPile,
    required List<int> discardPile,
    required this.policies,
    required double meanUnknownCard,
    required this.random,
    int startPlayer = 0,
    this.drawnCard,
  }) : playerCount = gridValues.length,
       cellCount = gridValues.first.length,
       values = [for (final row in gridValues) List<int>.of(row)],
       revealed = [for (final row in revealed) List<bool>.of(row)],
       removed = [for (final row in removed) List<bool>.of(row)],
       views = [],
       _discarded = List<int>.of(discardPile),
       _currentPlayer = startPlayer {
    _drawPile = drawPile;
    if (policies.length != playerCount) {
      throw ArgumentError(
        'Got ${policies.length} policies for $playerCount players.',
      );
    }
    _discardTop = _discarded.isEmpty ? null : _discarded.last;
    for (var p = 0; p < playerCount; p++) {
      views.add(
        RolloutPlayerView(
          values[p],
          this.revealed[p],
          this.removed[p],
          meanUnknownCard: meanUnknownCard,
        ),
      );
    }
    // A player may already have gone out before this point.
    for (var p = 0; p < playerCount; p++) {
      if (_isOut(p)) {
        _closerIndex = p;
        break;
      }
    }
  }

  /// Builds a simulation from a [PublicGameState] plus a determinized
  /// assignment of every face-down cell.
  factory RoundSimulation.fromDeterminizedState({
    required PublicGameState state,
    required List<List<int>> gridValues,
    required List<int> drawPile,
    required List<RolloutPolicy> policies,
    required double meanUnknownCard,
    required Random random,
  }) => RoundSimulation(
    gridValues: gridValues,
    revealed: [
      for (final grid in state.grids)
        [for (final cell in grid.cells) cell is! HiddenGridCell],
    ],
    removed: [
      for (final grid in state.grids)
        [for (final cell in grid.cells) cell is RemovedGridCell],
    ],
    drawPile: drawPile,
    discardPile: state.discardPile,
    policies: policies,
    meanUnknownCard: meanUnknownCard,
    random: random,
    startPlayer: state.currentPlayerIndex,
    drawnCard: state.drawnCard,
  );

  int get currentPlayer => _currentPlayer;

  int? get closerIndex => _closerIndex;

  /// Plays one specific action for the current player, then advances.
  ///
  /// Used by the search to force the candidate action being evaluated; the
  /// rest of the round then runs under the policies.
  void applyAction(AdvisorAction action) {
    final me = _currentPlayer;
    switch (action) {
      case DrawFromDeck():
        final card = _drawCard();
        if (card != null) {
          _applyMove(
            me,
            card,
            policies[me].choosePlacement(
              views[me],
              card,
              random,
              mustSwap: false,
            ),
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
    if (_closerIndex == null && _isOut(me)) _closerIndex = me;
    _currentPlayer = (me + 1) % playerCount;
  }

  int _requireDrawnCard() {
    final card = drawnCard;
    if (card == null) {
      throw StateError(
        'This action assumes a card is already in hand, but no drawnCard '
        'was supplied.',
      );
    }
    return card;
  }

  /// Runs policy-driven turns until the round ends.
  ///
  /// [maxTurns] is a backstop so a pathological policy can't spin forever.
  void playOut({int maxTurns = 400}) {
    var turns = 0;
    while (turns++ < maxTurns) {
      if (_closerIndex != null && _currentPlayer == _closerIndex) break;
      _takeTurn(_currentPlayer);
      if (_closerIndex == null && _isOut(_currentPlayer)) {
        _closerIndex = _currentPlayer;
      }
      _currentPlayer = (_currentPlayer + 1) % playerCount;
      if (_closerIndex != null && _currentPlayer == _closerIndex) break;
    }
  }

  void _takeTurn(int p) {
    final view = views[p];
    final policy = policies[p];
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
  ///
  /// Walks the column arithmetically rather than via columnCellIndices —
  /// this runs on every swap and reveal, so it must not allocate.
  void _checkColumn(int p, int cellIndex) {
    if (cellCount != kGridSize) return;
    final column = cellIndex % kGridColumns;
    final row = values[p];
    final first = row[column];
    for (var r = 0; r < kGridRows; r++) {
      final i = r * kGridColumns + column;
      if (!revealed[p][i] || removed[p][i] || row[i] != first) return;
    }
    for (var r = 0; r < kGridRows; r++) {
      final i = r * kGridColumns + column;
      removed[p][i] = true;
      _pushDiscard(row[i]);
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

  /// Final scores, including the round-closer doubling penalty: a closer who
  /// fails to finish strictly lowest has their positive score doubled.
  RoundOutcome outcome() {
    final scores = List<int>.filled(playerCount, 0);
    for (var p = 0; p < playerCount; p++) {
      var sum = 0;
      for (var i = 0; i < cellCount; i++) {
        if (!removed[p][i]) sum += values[p][i];
      }
      scores[p] = sum;
    }

    final closer = _closerIndex;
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

    return RoundOutcome(scores: scores, closerIndex: closer);
  }
}
