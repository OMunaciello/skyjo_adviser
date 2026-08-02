import 'dart:math';

import 'card_multiset.dart';

/// A discrete probability distribution over a grid's total score.
///
/// Used by the opponent model to express "what this player's current score
/// probably is" as more than a single number — how spread out it is
/// matters for end-of-round risk decisions (e.g. how confident to be that
/// an opponent is unlikely to beat a given score).
class ScoreDistribution {
  final Map<int, double> _probabilities;

  /// Takes an unmodifiable copy, so a caller mutating the map afterwards
  /// cannot mutate this value object.
  ScoreDistribution(Map<int, double> probabilities)
    : _probabilities = Map.unmodifiable(probabilities);

  /// A distribution over a single, fully-known score.
  factory ScoreDistribution.certain(int score) =>
      ScoreDistribution({score: 1.0});

  /// The distribution of `knownTotal + (sum of hiddenCount cards drawn
  /// without replacement from pool)`.
  ///
  /// Exact, not sampled: every hidden card is exchangeable under the
  /// shared belief pool (see [CardMultiset.sumDistributionForDraw]), so
  /// this is the true marginal for this player's hidden cells given
  /// everything currently visible — regardless of how many other hidden
  /// cards exist elsewhere (other players' grids, the undrawn deck).
  factory ScoreDistribution.fromHiddenDraw({
    required int knownTotal,
    required int hiddenCount,
    required CardMultiset pool,
  }) {
    if (hiddenCount == 0) return ScoreDistribution.certain(knownTotal);
    final hiddenSums = pool.sumDistributionForDraw(hiddenCount);
    return ScoreDistribution({
      for (final entry in hiddenSums.entries)
        entry.key + knownTotal: entry.value,
    });
  }

  double probabilityOf(int score) => _probabilities[score] ?? 0.0;

  Iterable<int> get supportedScores => _probabilities.keys;

  /// Sums to 1 for any non-empty distribution.
  double get totalProbability =>
      _probabilities.values.fold(0.0, (sum, p) => sum + p);

  double get mean =>
      _probabilities.entries.fold(0.0, (sum, e) => sum + e.key * e.value);

  double get variance {
    final m = mean;
    return _probabilities.entries.fold(
      0.0,
      (sum, e) => sum + e.value * (e.key - m) * (e.key - m),
    );
  }

  double get standardDeviation => sqrt(variance);

  /// P(score ≤ [threshold]).
  double probabilityAtMost(int threshold) => _probabilities.entries
      .where((e) => e.key <= threshold)
      .fold(0.0, (sum, e) => sum + e.value);

  /// P(score < [threshold]).
  double probabilityBelow(int threshold) => probabilityAtMost(threshold - 1);

  @override
  String toString() =>
      'ScoreDistribution(mean=${mean.toStringAsFixed(2)}, '
      'sd=${standardDeviation.toStringAsFixed(2)})';
}
