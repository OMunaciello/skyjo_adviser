import 'dart:math';

import 'game_state.dart';
import 'policy_weights.dart';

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
  /// re-derived each simulated turn — an approximation the policy is not
  /// sensitive to, and re-deriving it per turn is the single most expensive
  /// thing a rollout could do.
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

  /// How many cells are already face-up or removed.
  int get resolvedCellCount {
    var count = 0;
    for (var i = 0; i < _values.length; i++) {
      if (_revealed[i] || _removed[i]) count++;
    }
    return count;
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

/// One-ply heuristic policy driven by a [PolicyWeights] configuration.
///
/// Scores every legal swap as "points this saves me", including the
/// three-in-a-column effect, and swaps when the best option clears
/// [PolicyWeights.swapGainThreshold]; otherwise it throws the card away and
/// flips something face-down.
///
/// Known bias worth understanding before trusting mid-round rankings from
/// the search: an action is scored by what happens *relative to this policy
/// playing out the rest of the round*. Because the policy reliably swaps out
/// the highest cell it can see, an action that dumps a good card onto your
/// worst cell gets little credit — the policy would have fixed that cell
/// anyway a turn later — while an action targeting a cell the policy would
/// never touch looks unusually strong. Early in a round, with many turns
/// left to re-optimize, this can flatten the ranking among swaps. It shrinks
/// as the round nears its close and disappears entirely on the final turn.
/// A less myopic policy is the fix.
class WeightedRolloutPolicy implements RolloutPolicy {
  final PolicyWeights weights;

  const WeightedRolloutPolicy([this.weights = PolicyWeights.defaults]);

  @override
  bool shouldTakeDiscard(
    RolloutPlayerView player,
    int discardTop,
    Random random,
  ) {
    final best = _bestSwap(player, discardTop);
    if (best.score <= weights.swapGainThreshold) return false;
    // Committing to a known card should beat what an average blind draw is
    // worth, by at least the configured margin.
    final blindDraw = _bestPlainGain(player, player.meanUnknownCard);
    return best.score > blindDraw + weights.discardTakeMargin;
  }

  @override
  RolloutMove choosePlacement(
    RolloutPlayerView player,
    int card,
    Random random, {
    required bool mustSwap,
  }) {
    final best = _bestSwap(player, card);
    if (mustSwap) return RolloutSwap(best.cellIndex);

    final faceDown = _faceDownCells(player);
    // Nothing left to flip: the card has to go somewhere.
    if (faceDown.isEmpty) return RolloutSwap(best.cellIndex);

    if (best.score > _revealThreshold(player)) {
      return RolloutSwap(best.cellIndex);
    }
    return RolloutDiscardAndReveal(faceDown[random.nextInt(faceDown.length)]);
  }

  /// The bar a swap has to clear to be preferred over flipping a card.
  double _revealThreshold(RolloutPlayerView player) {
    if (weights.closeRoundUrgency == 0) return weights.swapGainThreshold;
    final resolvedFraction = player.resolvedCellCount / player.cellCount;
    return weights.swapGainThreshold +
        weights.closeRoundUrgency * resolvedFraction;
  }

  /// What a cell is worth given public information only.
  double _cellValue(RolloutPlayerView player, int cellIndex) {
    final faceUp = player.faceUpValueAt(cellIndex);
    if (faceUp != null) return faceUp.toDouble();
    return player.meanUnknownCard * weights.hiddenCellWeight;
  }

  /// True when both column weights are zero, letting the hot loop skip the
  /// column scan entirely.
  bool get _ignoresColumns =>
      weights.columnCompletionWeight == 0 && weights.columnProgressWeight == 0;

  /// Points saved by swapping [card] into [cellIndex], including the
  /// three-in-a-column effect.
  double _swapScore(RolloutPlayerView player, int cellIndex, int card) {
    final plain = _cellValue(player, cellIndex) - card;
    if (_ignoresColumns) return plain;
    return plain + _columnEffect(player, cellIndex, card);
  }

  /// Value of the column that placing [card] at [cellIndex] would create.
  ///
  /// Completing three-of-a-kind removes all three cards, which is worth
  /// `3 * card` — genuinely negative for a column of negative cards, and
  /// the weights preserve that sign.
  double _columnEffect(RolloutPlayerView player, int cellIndex, int card) {
    if (player.cellCount != kGridSize) return 0;
    // Walks the column arithmetically rather than via columnCellIndices:
    // this runs for every cell of every placement decision, and allocating
    // an index list here dominated the whole rollout cost.
    final column = cellIndex % kGridColumns;
    var matches = 0;
    for (var row = 0; row < kGridRows; row++) {
      final other = row * kGridColumns + column;
      if (other == cellIndex) continue;
      // A partly-removed column can never be completed again.
      if (!player.isPlayable(other)) return 0;
      if (player.faceUpValueAt(other) == card) matches++;
    }
    if (matches == 2) return weights.columnCompletionWeight * 3 * card;
    if (matches == 1) return weights.columnProgressWeight * card;
    return 0;
  }

  ({int cellIndex, double score}) _bestSwap(
    RolloutPlayerView player,
    int card,
  ) {
    var bestCell = -1;
    var bestScore = double.negativeInfinity;
    for (var i = 0; i < player.cellCount; i++) {
      if (!player.isPlayable(i)) continue;
      final score = _swapScore(player, i, card);
      if (score > bestScore) {
        bestScore = score;
        bestCell = i;
      }
    }
    return (cellIndex: bestCell, score: bestScore);
  }

  /// Best plain points-saved for a hypothetical card of value [value],
  /// ignoring column effects (a fractional average card matches nothing).
  double _bestPlainGain(RolloutPlayerView player, double value) {
    var best = double.negativeInfinity;
    for (var i = 0; i < player.cellCount; i++) {
      if (!player.isPlayable(i)) continue;
      final gain = _cellValue(player, i) - value;
      if (gain > best) best = gain;
    }
    return best;
  }

  List<int> _faceDownCells(RolloutPlayerView player) => [
    for (var i = 0; i < player.cellCount; i++)
      if (player.isFaceDown(i)) i,
  ];
}
