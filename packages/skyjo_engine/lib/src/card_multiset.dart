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

  /// Expands this multiset into a flat list containing each value repeated
  /// by its count, e.g. for the search phase to shuffle and deal from.
  List<int> toFlatList() => [
    for (final entry in _counts.entries)
      for (var i = 0; i < entry.value; i++) entry.key,
  ];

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
