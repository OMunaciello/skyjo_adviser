import 'dart:math' show min;

/// An immutable multiset of card values.
///
/// Used both for tallying visible cards (grid reveals, discard history, the
/// drawn card) and for representing the pool of still-undetermined cards —
/// the latter is what the PIMC search phase samples complete hidden-card
/// assignments from.
class CardMultiset {
  final Map<int, int> _counts;

  /// Entries with a zero or negative count are dropped, so [distinctValues]
  /// only ever reports values that actually remain.
  CardMultiset(Map<int, int> counts)
    : _counts = Map.unmodifiable({
        for (final entry in counts.entries)
          if (entry.value > 0) entry.key: entry.value,
      });

  /// Builds a multiset by counting occurrences in [values].
  factory CardMultiset.tally(Iterable<int> values) {
    final counts = <int, int>{};
    for (final value in values) {
      counts[value] = (counts[value] ?? 0) + 1;
    }
    return CardMultiset(counts);
  }

  int countOf(int value) => _counts[value] ?? 0;

  /// Total number of cards across all values.
  int get total => _counts.values.fold(0, (sum, count) => sum + count);

  /// Values with a nonzero count.
  Iterable<int> get distinctValues => _counts.keys;

  /// The mean value across every card counted here, or 0 for an empty
  /// multiset.
  ///
  /// Applied to a belief pool this is the expected value of any single
  /// hidden card — every hidden position has the same marginal, so one
  /// number covers them all (see `BeliefState.hiddenCardPosterior`).
  double get meanValue {
    final count = total;
    if (count == 0) return 0;
    var sum = 0;
    for (final entry in _counts.entries) {
      sum += entry.key * entry.value;
    }
    return sum / count;
  }

  /// Expands this multiset into a flat list containing each value repeated
  /// by its count, e.g. for the search phase to shuffle and deal from.
  List<int> toFlatList() => [
    for (final entry in _counts.entries)
      for (var i = 0; i < entry.value; i++) entry.key,
  ];

  /// The exact probability distribution over the sum of an unordered draw
  /// of [count] cards taken without replacement from this multiset.
  ///
  /// Built via generating-function convolution across the distinct values:
  /// choosing `j` copies of a value with `c` copies available contributes
  /// `C(c, j)` combinations at sum `j * value`. Convolving that across
  /// every distinct value and reading off the [count]-card slice gives the
  /// exact marginal for a uniformly random [count]-card hand — the same
  /// exchangeability argument used elsewhere in the engine for a single
  /// hidden card, extended to a whole hand: under a uniformly random
  /// assignment of this multiset to a fixed set of hidden positions, any
  /// labeled subset of `count` positions has exactly this distribution,
  /// regardless of how many other positions exist.
  ///
  /// Throws an [ArgumentError] if [count] is negative or exceeds [total].
  Map<int, double> sumDistributionForDraw(int count) {
    if (count < 0 || count > total) {
      throw ArgumentError(
        'Cannot draw $count cards from a multiset of $total.',
      );
    }
    if (count == 0) return const {0: 1.0};

    // dp[j] maps partial sum -> combination count, having chosen exactly j
    // cards so far from the values processed up to this point.
    var dp = List<Map<int, double>>.generate(count + 1, (_) => <int, double>{});
    dp[0][0] = 1.0;

    for (final value in distinctValues) {
      final available = countOf(value);
      final maxPick = min(available, count);
      final next = List<Map<int, double>>.generate(
        count + 1,
        (_) => <int, double>{},
      );
      for (var chosen = 0; chosen <= count; chosen++) {
        final entries = dp[chosen];
        if (entries.isEmpty) continue;
        for (var pick = 0; pick <= maxPick && chosen + pick <= count; pick++) {
          final ways = _binomialCoefficient(available, pick);
          if (ways == 0) continue;
          final target = next[chosen + pick];
          final shift = pick * value;
          for (final entry in entries.entries) {
            final sum = entry.key + shift;
            target[sum] = (target[sum] ?? 0) + entry.value * ways;
          }
        }
      }
      dp = next;
    }

    // The total ways to choose `count` cards from `total` is always > 0
    // here since count <= total was checked above.
    final result = dp[count];
    final totalWays = result.values.fold(0.0, (a, b) => a + b);
    return {
      for (final entry in result.entries) entry.key: entry.value / totalWays,
    };
  }

  @override
  bool operator ==(Object other) {
    if (other is! CardMultiset) return false;
    if (_counts.length != other._counts.length) return false;
    for (final entry in _counts.entries) {
      if (other._counts[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode {
    var hash = 0;
    for (final value in distinctValues.toList()..sort()) {
      hash = Object.hash(hash, value, countOf(value));
    }
    return hash;
  }

  @override
  String toString() => 'CardMultiset($_counts)';
}

double _binomialCoefficient(int n, int r) {
  if (r < 0 || r > n) return 0;
  var result = 1.0;
  for (var i = 0; i < r; i++) {
    result *= (n - i) / (i + 1);
  }
  return result;
}
