import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

void main() {
  group('ScoreDistribution.certain', () {
    test('is a point mass at the given score', () {
      final distribution = ScoreDistribution.certain(7);

      expect(distribution.probabilityOf(7), 1.0);
      expect(distribution.probabilityOf(6), 0.0);
      expect(distribution.mean, 7.0);
      expect(distribution.variance, 0.0);
      expect(distribution.standardDeviation, 0.0);
      expect(distribution.totalProbability, 1.0);
    });
  });

  group('ScoreDistribution.fromHiddenDraw', () {
    test('with zero hidden cards, is certain at knownTotal', () {
      final pool = CardMultiset({1: 5});

      final distribution = ScoreDistribution.fromHiddenDraw(
        knownTotal: 12,
        hiddenCount: 0,
        pool: pool,
      );

      expect(distribution.probabilityOf(12), 1.0);
      expect(distribution.mean, 12.0);
    });

    test('shifts the hidden-draw distribution by knownTotal', () {
      // Same pool as the hand-worked CardMultiset test: two 1s, one 2, one
      // 3; drawing 2 gives sums 2,3,4,5 with probabilities 1/6,2/6,2/6,1/6.
      final pool = CardMultiset({1: 2, 2: 1, 3: 1});

      final distribution = ScoreDistribution.fromHiddenDraw(
        knownTotal: 10,
        hiddenCount: 2,
        pool: pool,
      );

      expect(distribution.probabilityOf(12), closeTo(1 / 6, 1e-9));
      expect(distribution.probabilityOf(13), closeTo(2 / 6, 1e-9));
      expect(distribution.probabilityOf(14), closeTo(2 / 6, 1e-9));
      expect(distribution.probabilityOf(15), closeTo(1 / 6, 1e-9));
      expect(distribution.totalProbability, closeTo(1.0, 1e-9));

      // Mean of the hidden part alone is (2+3*2+4*2+5)/6 = 21/6 = 3.5.
      expect(distribution.mean, closeTo(13.5, 1e-9));
    });

    test('probabilityAtMost and probabilityBelow are consistent', () {
      final pool = CardMultiset({1: 2, 2: 1, 3: 1});
      final distribution = ScoreDistribution.fromHiddenDraw(
        knownTotal: 0,
        hiddenCount: 2,
        pool: pool,
      );

      // P(sum <= 3) = P(2) + P(3) = 1/6 + 2/6 = 3/6.
      expect(distribution.probabilityAtMost(3), closeTo(3 / 6, 1e-9));
      // P(sum < 3) = P(sum <= 2) = 1/6.
      expect(distribution.probabilityBelow(3), closeTo(1 / 6, 1e-9));
      // Nothing below the minimum support.
      expect(distribution.probabilityBelow(2), 0.0);
      // Everything at or below the maximum support.
      expect(distribution.probabilityAtMost(5), closeTo(1.0, 1e-9));
    });

    test('standard deviation is positive when the hidden draw has spread', () {
      final pool = CardMultiset({1: 2, 2: 1, 3: 1});
      final distribution = ScoreDistribution.fromHiddenDraw(
        knownTotal: 0,
        hiddenCount: 2,
        pool: pool,
      );

      expect(distribution.standardDeviation, greaterThan(0));
    });
  });
}
