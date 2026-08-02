import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

void main() {
  group('CardMultiset', () {
    test('tally counts occurrences per value', () {
      final multiset = CardMultiset.tally([5, 5, -2, 0, 5]);

      expect(multiset.countOf(5), 3);
      expect(multiset.countOf(-2), 1);
      expect(multiset.countOf(0), 1);
      expect(multiset.countOf(7), 0);
      expect(multiset.total, 5);
    });

    test('drops zero and negative counts from distinctValues', () {
      final multiset = CardMultiset({1: 3, 2: 0, 3: -1});

      expect(multiset.distinctValues.toList(), [1]);
      expect(multiset.total, 3);
    });

    test('toFlatList expands each value by its count', () {
      final multiset = CardMultiset({4: 2, -1: 1});
      final flat = multiset.toFlatList()..sort();

      expect(flat, [-1, 4, 4]);
    });

    test('equal multisets compare equal regardless of construction path', () {
      final fromTally = CardMultiset.tally([1, 1, 2]);
      final fromMap = CardMultiset({1: 2, 2: 1});

      expect(fromTally, fromMap);
      expect(fromTally.hashCode, fromMap.hashCode);
    });
  });

  group('sumDistributionForDraw', () {
    test('drawing 0 cards is certainly a sum of 0', () {
      final multiset = CardMultiset({1: 3, 2: 2});

      expect(multiset.sumDistributionForDraw(0), {0: 1.0});
    });

    test('matches a hand-worked example: two 1s, one 2, one 3, draw 2', () {
      // All C(4,2)=6 pairs, treating the two 1s as distinguishable:
      // (1,1)->2, (1,2)->3 x2, (1,3)->4 x2, (2,3)->5.
      final multiset = CardMultiset({1: 2, 2: 1, 3: 1});

      final distribution = multiset.sumDistributionForDraw(2);

      expect(distribution[2], closeTo(1 / 6, 1e-9));
      expect(distribution[3], closeTo(2 / 6, 1e-9));
      expect(distribution[4], closeTo(2 / 6, 1e-9));
      expect(distribution[5], closeTo(1 / 6, 1e-9));
      expect(distribution.values.fold(0.0, (a, b) => a + b), closeTo(1.0, 1e-9));
    });

    test('drawing the whole multiset is certain to sum to its total', () {
      final multiset = CardMultiset({-2: 2, 0: 3, 5: 1});
      // -2*2 + 0*3 + 5*1 = 1.
      const expectedSum = 1;

      final distribution = multiset.sumDistributionForDraw(multiset.total);

      expect(distribution.keys, [expectedSum]);
      expect(distribution[expectedSum], closeTo(1.0, 1e-9));
    });

    test('throws for a negative count', () {
      final multiset = CardMultiset({1: 3});
      expect(() => multiset.sumDistributionForDraw(-1), throwsArgumentError);
    });

    test('throws when count exceeds the multiset total', () {
      final multiset = CardMultiset({1: 3});
      expect(() => multiset.sumDistributionForDraw(4), throwsArgumentError);
    });

    test('matches brute-force enumeration across several random multisets', () {
      final random = Random(42);
      for (var trial = 0; trial < 15; trial++) {
        final values = [
          for (var i = 0; i < 4; i++) random.nextInt(9) - 2,
        ];
        final counts = {
          for (final v in values.toSet()) v: 1 + random.nextInt(3),
        };
        final multiset = CardMultiset(counts);
        final k = 1 + random.nextInt(multiset.total);

        final expected = _bruteForceSumDistribution(
          multiset.toFlatList(),
          k,
        );
        final actual = multiset.sumDistributionForDraw(k);

        expect(actual.keys.toSet(), expected.keys.toSet(), reason: 'trial $trial');
        for (final sum in expected.keys) {
          expect(
            actual[sum],
            closeTo(expected[sum]!, 1e-9),
            reason: 'trial $trial, sum $sum',
          );
        }
      }
    });
  });
}

/// Enumerates every size-[k] index-subset of [flatValues] (treating
/// same-valued cards as distinguishable by position) and tallies sums, as
/// an independent cross-check of [CardMultiset.sumDistributionForDraw].
Map<int, double> _bruteForceSumDistribution(List<int> flatValues, int k) {
  final n = flatValues.length;
  final counts = <int, int>{};
  var total = 0;

  void combinations(int start, List<int> chosen) {
    if (chosen.length == k) {
      final sum = chosen.fold(0, (s, i) => s + flatValues[i]);
      counts[sum] = (counts[sum] ?? 0) + 1;
      total++;
      return;
    }
    for (var i = start; i < n; i++) {
      chosen.add(i);
      combinations(i + 1, chosen);
      chosen.removeLast();
    }
  }

  combinations(0, []);
  return {for (final entry in counts.entries) entry.key: entry.value / total};
}
