import 'dart:math';

/// What a rollout policy decides to do with a card in hand.
sealed class RolloutMove {
  const RolloutMove();
}

/// Swap the card in hand into [cellIndex].
final class RolloutSwap extends RolloutMove {
  final int cellIndex;

  const RolloutSwap(this.cellIndex);
}

/// Throw the card in hand away and flip the face-down cell at [cellIndex].
final class RolloutDiscardAndReveal extends RolloutMove {
  final int cellIndex;

  const RolloutDiscardAndReveal(this.cellIndex);
}

/// One player's grid as a rollout policy is allowed to see it.
///
/// Deliberately hides the determinized values of face-down cells. A sampled
/// world knows every hidden card, but a policy that peeked at them would
/// play impossibly well (always flipping the -2), which would bias the
/// rollout's terminal scores. Policies get public information only:
/// face-up values, plus [meanUnknownCard] as the prior for anything hidden.
class RolloutPlayerView {
  final List<int> _values;
  final List<bool> _revealed;
  final List<bool> _removed;

  /// Expected value of a still-unknown card, held fixed for the rollout.
  ///
  /// Computed once from the belief state at the decision point rather than
  /// re-derived each simulated turn — an approximation the placeholder
  /// policy is not sensitive to, and re-deriving it per turn is the single
  /// most expensive thing a rollout could do.
  final double meanUnknownCard;

  /// Wraps the simulator's live arrays — it does not copy them, so a view
  /// reflects the grid as it changes during the rollout.
  RolloutPlayerView(
    this._values,
    this._revealed,
    this._removed, {
    required this.meanUnknownCard,
  });

  int get cellCount => _values.length;

  /// False once a cell has been removed by the three-in-a-column rule.
  bool isPlayable(int cellIndex) => !_removed[cellIndex];

  bool isFaceUp(int cellIndex) =>
      _revealed[cellIndex] && !_removed[cellIndex];

  bool isFaceDown(int cellIndex) =>
      !_revealed[cellIndex] && !_removed[cellIndex];

  /// The face-up value at [cellIndex], or `null` if it isn't face-up.
  int? faceUpValueAt(int cellIndex) =>
      isFaceUp(cellIndex) ? _values[cellIndex] : null;

  /// What [cellIndex] is worth given public information only: its face value
  /// if known, [meanUnknownCard] if still face-down, 0 if removed.
  double expectedValueAt(int cellIndex) {
    if (_removed[cellIndex]) return 0.0;
    if (_revealed[cellIndex]) return _values[cellIndex].toDouble();
    return meanUnknownCard;
  }
}

/// Strategy used to play out the rest of a determinized round.
///
/// Kept behind an interface so the heuristic can be swapped or tuned
/// offline (see `tools/calibration`) without touching the search.
abstract interface class RolloutPolicy {
  /// Whether to take the known [discardTop] instead of drawing blind.
  bool shouldTakeDiscard(
    RolloutPlayerView player,
    int discardTop,
    Random random,
  );

  /// What to do with [card], now in hand.
  ///
  /// When [mustSwap] is true the card came from the discard pile and cannot
  /// be thrown away, so the result must be a [RolloutSwap].
  RolloutMove choosePlacement(
    RolloutPlayerView player,
    int card,
    Random random, {
    required bool mustSwap,
  });
}

/// Placeholder one-ply greedy policy: swap wherever it lowers the cell's
/// expected value the most, otherwise throw the card away and flip
/// something.
///
/// Intentionally simple. It ignores the three-in-a-column rule, endgame
/// timing, and opponent state — all of which a tuned policy should weigh.
/// It exists so the search produces sane numbers today; replacing it is
/// expected.
///
/// Known bias worth understanding before trusting mid-round rankings: the
/// search scores an action by what happens *relative to this policy playing
/// the rest of the round*. Because this policy reliably swaps out the
/// highest cell it can see, an action that dumps a good card onto your
/// worst cell gets little credit — the policy would have fixed that cell
/// anyway a turn later — while an action targeting a cell the policy would
/// never touch (a mildly-bad card it ranks below average) looks unusually
/// strong. Early in a round, with many turns left for the policy to
/// re-optimize, this can flatten or even inverts the ranking among swaps.
/// It shrinks as the round nears its close and disappears entirely on the
/// final turn. A less myopic policy is the fix.
class GreedyRolloutPolicy implements RolloutPolicy {
  const GreedyRolloutPolicy();

  @override
  bool shouldTakeDiscard(
    RolloutPlayerView player,
    int discardTop,
    Random random,
  ) {
    // Only worth committing to a known card if it both improves some cell
    // and beats what a blind draw is expected to hand us.
    if (discardTop >= player.meanUnknownCard) return false;
    return _bestSwapGain(player, discardTop) > 0;
  }

  @override
  RolloutMove choosePlacement(
    RolloutPlayerView player,
    int card,
    Random random, {
    required bool mustSwap,
  }) {
    final bestCell = _bestSwapCell(player, card);
    if (mustSwap) return RolloutSwap(bestCell);

    final gain = player.expectedValueAt(bestCell) - card;
    if (gain > 0) return RolloutSwap(bestCell);

    final faceDown = _faceDownCells(player);
    // Nothing left to flip: the card has to go somewhere.
    if (faceDown.isEmpty) return RolloutSwap(bestCell);
    return RolloutDiscardAndReveal(faceDown[random.nextInt(faceDown.length)]);
  }

  double _bestSwapGain(RolloutPlayerView player, int card) =>
      player.expectedValueAt(_bestSwapCell(player, card)) - card;

  int _bestSwapCell(RolloutPlayerView player, int card) {
    var bestCell = -1;
    var bestValue = double.negativeInfinity;
    for (var i = 0; i < player.cellCount; i++) {
      if (!player.isPlayable(i)) continue;
      final value = player.expectedValueAt(i);
      if (value > bestValue) {
        bestValue = value;
        bestCell = i;
      }
    }
    return bestCell;
  }

  List<int> _faceDownCells(RolloutPlayerView player) => [
    for (var i = 0; i < player.cellCount; i++)
      if (player.isFaceDown(i)) i,
  ];
}
