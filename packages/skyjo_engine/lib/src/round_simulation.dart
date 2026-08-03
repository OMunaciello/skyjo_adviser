import 'dart:math';

import 'action.dart';
import 'game_state.dart';
import 'observed_decision.dart';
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

  /// Notified of every decision the policies make during [playOut], if set.
  ///
  /// This is how synthetic decision logs are captured for
  /// `PolicyWeightsFitter` — self-play with known weights, recorded and
  /// then fitted back. Null in the search, where snapshotting the table
  /// once per turn would cost far more than the rollout itself.
  ///
  /// [applyAction] deliberately reports nothing: that is the search forcing
  /// a candidate move to evaluate it, not an observation of anyone's play.
  final DecisionRecorder? onDecision;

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
    int? roundCloserIndex,
    this.onDecision,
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
    _closerIndex = _resolveCloser(roundCloserIndex);
  }

  /// Works out who closed the round, if anyone has.
  ///
  /// Picking the lowest-indexed resolved player is wrong: during the final
  /// lap another player can resolve their own grid on their last turn, and
  /// only the true closer takes the doubling penalty. So an explicit
  /// [declared] index wins, a single resolved grid is unambiguous, and
  /// anything else is rejected rather than guessed.
  int? _resolveCloser(int? declared) {
    final resolved = [
      for (var p = 0; p < playerCount; p++)
        if (_isOut(p)) p,
    ];

    if (declared != null) {
      if (declared < 0 || declared >= playerCount) {
        throw ArgumentError.value(
          declared,
          'roundCloserIndex',
          'must be a valid player index (0..${playerCount - 1})',
        );
      }
      if (!resolved.contains(declared)) {
        throw ArgumentError.value(
          declared,
          'roundCloserIndex',
          'player $declared is named as the round closer but their grid is '
              'not fully resolved',
        );
      }
      return declared;
    }

    if (resolved.isEmpty) return null;
    if (resolved.length == 1) return resolved.single;

    throw ArgumentError(
      'Players ${resolved.join(', ')} all have fully resolved grids, so who '
      'closed the round cannot be inferred from the cards. Pass '
      'roundCloserIndex (PublicGameState.roundCloserIndex) to say who went '
      'out first — only that player takes the doubling penalty.',
    );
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
    roundCloserIndex: state.roundCloserIndex,
  );

  int get currentPlayer => _currentPlayer;

  int? get closerIndex => _closerIndex;

  /// The table as it stands, from the point of view of whoever is about to
  /// act — the same [PublicGameState] a player at a real table could see.
  ///
  /// Pass [drawnCard] to describe the post-draw decision point, where the
  /// card is in hand and out of the pile.
  ///
  /// Rebuilds every grid and copies the discard pile, so this is far too
  /// expensive to call from a rollout. It exists for decision recording,
  /// which happens on the order of thousands of turns, not billions.
  PublicGameState publicState({int? drawnCard}) => PublicGameState(
    grids: [
      for (var p = 0; p < playerCount; p++)
        PlayerGrid(
          cells: [
            for (var i = 0; i < cellCount; i++)
              if (removed[p][i])
                RemovedGridCell(values[p][i])
              else if (revealed[p][i])
                RevealedGridCell(values[p][i])
              else
                const HiddenGridCell(),
          ],
        ),
    ],
    discardPile: List<int>.of(_discarded),
    drawnCard: drawnCard,
    currentPlayerIndex: _currentPlayer,
    roundCloserIndex: _closerIndex,
  );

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
      // A player who has already resolved their grid is done for the round
      // and takes no further turns, even if the lap hasn't come back round
      // to the closer yet.
      if (!_isOut(_currentPlayer)) {
        _takeTurn(_currentPlayer);
        if (_closerIndex == null && _isOut(_currentPlayer)) {
          _closerIndex = _currentPlayer;
        }
      }
      _currentPlayer = (_currentPlayer + 1) % playerCount;
      if (_closerIndex != null && _currentPlayer == _closerIndex) break;
      // Nobody has closed and nobody can act: stop rather than spin.
      if (_closerIndex == null && _allOut()) break;
    }
  }

  bool _allOut() {
    for (var p = 0; p < playerCount; p++) {
      if (!_isOut(p)) return false;
    }
    return true;
  }

  void _takeTurn(int p) {
    final view = views[p];
    final policy = policies[p];
    final recorder = onDecision;
    final top = _discardTop;
    if (top != null && policy.shouldTakeDiscard(view, top, random)) {
      final move = policy.choosePlacement(view, top, random, mustSwap: true);
      // Taking the discard commits to a swap, so that is the only shape
      // this decision has an AdvisorAction for. A policy that returned
      // something else under mustSwap has no legal encoding; leave it
      // unrecorded rather than logging a move nobody could make.
      if (recorder != null && move is RolloutSwap) {
        recorder(
          ObservedDecision(
            state: publicState(),
            action: TakeDiscardAndSwap(move.cellIndex),
          ),
        );
      }
      _takeDiscardTop();
      _applyMove(p, top, move);
      return;
    }
    // Snapshot before drawing: turning the discard down was decided with
    // the next card still face-down in the pile.
    final beforeDraw = recorder == null ? null : publicState();
    final card = _drawCard();
    if (card == null) return;
    final move = policy.choosePlacement(view, card, random, mustSwap: false);
    if (recorder != null) {
      recorder(
        ObservedDecision(state: beforeDraw!, action: const DrawFromDeck()),
      );
      recorder(
        ObservedDecision(
          state: publicState(drawnCard: card),
          action: switch (move) {
            RolloutSwap(:final cellIndex) => SwapDrawnCard(cellIndex),
            RolloutDiscardAndReveal(:final cellIndex) => DiscardDrawnAndReveal(
              cellIndex,
            ),
          },
        ),
      );
    }
    _applyMove(p, card, move);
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

  /// Applies the three-in-a-column rule across every column of player [p]'s
  /// grid, as it stands with all cards face-up at the end of the round.
  ///
  /// Unlike [_checkColumn] this ignores the face-up flags: at scoring time
  /// every remaining card has been turned over, so a column of three equal
  /// values counts as removed even if part of it was face-down a moment
  /// earlier.
  void _applyColumnsOnFinalReveal(int p, List<bool> removedRow) {
    if (cellCount != kGridSize) return;
    final row = values[p];
    for (var column = 0; column < kGridColumns; column++) {
      final first = row[column];
      var matches = true;
      for (var r = 0; r < kGridRows; r++) {
        final i = r * kGridColumns + column;
        if (removedRow[i] || row[i] != first) {
          matches = false;
          break;
        }
      }
      if (!matches) continue;
      for (var r = 0; r < kGridRows; r++) {
        removedRow[r * kGridColumns + column] = true;
      }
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
  ///
  /// Every still-face-down card is turned up at the end of the round, which
  /// can complete further three-in-a-column sets, so the column rule is
  /// applied once more here before scoring. Computed against a local copy,
  /// so this stays a pure read and can be called more than once.
  RoundOutcome outcome() {
    final finalRemoved = [for (final row in removed) List<bool>.of(row)];
    final scores = List<int>.filled(playerCount, 0);
    for (var p = 0; p < playerCount; p++) {
      _applyColumnsOnFinalReveal(p, finalRemoved[p]);
      var sum = 0;
      for (var i = 0; i < cellCount; i++) {
        if (!finalRemoved[p][i]) sum += values[p][i];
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
