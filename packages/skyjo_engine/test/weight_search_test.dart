import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

/// A smooth bowl with its minimum at the given weights, for checking the
/// search itself rather than any Skyjo modelling.
WeightObjective bowlAt(PolicyWeights target) {
  final centre = target.toMap();
  return (candidate) {
    var total = 0.0;
    candidate.toMap().forEach((key, value) {
      final delta = value - centre[key]!;
      total += delta * delta;
    });
    return total;
  };
}

void main() {
  group('CoordinateSearch', () {
    test('walks downhill to the minimum', () {
      const target = PolicyWeights(
        hiddenCellWeight: 1.2,
        columnCompletionWeight: 2.0,
        columnProgressWeight: 1.0,
        swapGainThreshold: 3.0,
        discardTakeMargin: -2.0,
        closeRoundUrgency: 4.0,
      );

      final result = const CoordinateSearch().minimize(
        objective: bowlAt(target),
        start: PolicyWeights.neutral,
      );

      expect(result.converged, isTrue);
      expect(result.objective, lessThan(0.01));
      expect(result.improvement, greaterThan(0));
      result.weights.toMap().forEach((key, value) {
        expect(value, closeTo(target.toMap()[key]!, 0.05), reason: key);
      });
    });

    test('leaves unsearched weights exactly where they started', () {
      const target = PolicyWeights(
        hiddenCellWeight: 1.2,
        swapGainThreshold: 3.0,
      );

      final result = const CoordinateSearch().minimize(
        objective: bowlAt(target),
        start: PolicyWeights.defaults,
        parameters: const ['hiddenCellWeight'],
      );

      expect(result.weights.hiddenCellWeight, closeTo(1.2, 0.05));
      expect(
        result.weights.swapGainThreshold,
        PolicyWeights.defaults.swapGainThreshold,
      );
    });

    test('keeps every weight inside its bounds', () {
      // A minimum far outside every range: the search should walk to the
      // edge of the box and stop there rather than follow it out.
      const unreachable = PolicyWeights(
        hiddenCellWeight: 50,
        columnCompletionWeight: 50,
        columnProgressWeight: 50,
        swapGainThreshold: 50,
        discardTakeMargin: 50,
        closeRoundUrgency: 50,
      );

      final result = const CoordinateSearch().minimize(
        objective: bowlAt(unreachable),
        start: PolicyWeights.defaults,
      );

      result.weights.toMap().forEach((key, value) {
        expect(value, kPolicyWeightSearchRanges[key]!.max, reason: key);
      });
    });

    test('an unbounded search is free to leave the plausible box', () {
      const target = PolicyWeights(hiddenCellWeight: 6.0);

      final result = const CoordinateSearch(bounds: {}).minimize(
        objective: bowlAt(target),
        start: PolicyWeights.defaults,
        parameters: const ['hiddenCellWeight'],
      );

      expect(
        result.weights.hiddenCellWeight,
        greaterThan(kPolicyWeightSearchRanges['hiddenCellWeight']!.max),
      );
    });

    test('reports not having converged when the pass budget runs out', () {
      final result = const CoordinateSearch(maxPasses: 2).minimize(
        objective: bowlAt(const PolicyWeights(hiddenCellWeight: 2.0)),
        start: PolicyWeights.defaults,
      );

      expect(result.converged, isFalse);
      expect(result.passes, 2);
    });

    test('a flat objective leaves the starting point untouched', () {
      final result = const CoordinateSearch().minimize(
        objective: (_) => 1.0,
        start: PolicyWeights.defaults,
      );

      expect(result.weights, PolicyWeights.defaults);
      expect(result.improvement, 0);
      expect(result.converged, isTrue);
    });

    test('handles a step objective, which is the real use case', () {
      // Disagreement-style objective: constant except for one step, so
      // there is no gradient to follow anywhere. The step sits within one
      // starting stride (0.25) of the default 0.65.
      final result = const CoordinateSearch().minimize(
        objective: (candidate) => candidate.hiddenCellWeight > 0.8 ? 0.0 : 1.0,
        start: PolicyWeights.defaults,
        parameters: const ['hiddenCellWeight'],
      );

      expect(result.objective, 0.0);
      expect(result.weights.hiddenCellWeight, greaterThan(0.8));
    });

    test('stalls on a plateau wider than its starting step', () {
      // The documented limitation, pinned. Steps only ever shrink, so an
      // improvement further away than the first stride is never probed:
      // from 0.65 the first tries are 0.90 and 0.40, both still on the
      // plateau, and every later try is nearer still.
      final result = const CoordinateSearch().minimize(
        objective: (candidate) => candidate.hiddenCellWeight > 1.5 ? 0.0 : 1.0,
        start: PolicyWeights.defaults,
        parameters: const ['hiddenCellWeight'],
      );

      expect(result.objective, 1.0);
      expect(result.weights, PolicyWeights.defaults);

      // The way out is a start on the other side of the plateau, which is
      // why fitting exposes the starting point at all.
      final restarted = const CoordinateSearch().minimize(
        objective: (candidate) => candidate.hiddenCellWeight > 1.5 ? 0.0 : 1.0,
        start: const PolicyWeights(hiddenCellWeight: 1.4),
        parameters: const ['hiddenCellWeight'],
      );

      expect(restarted.objective, 0.0);
    });

    test('is deterministic for a deterministic objective', () {
      const target = PolicyWeights(hiddenCellWeight: 1.7, discardTakeMargin: 2);

      PolicyWeights run() => const CoordinateSearch()
          .minimize(objective: bowlAt(target), start: PolicyWeights.defaults)
          .weights;

      expect(run(), run());
    });

    test('counts one evaluation per objective call', () {
      var calls = 0;
      final result = const CoordinateSearch().minimize(
        objective: (candidate) {
          calls++;
          return bowlAt(PolicyWeights.neutral)(candidate);
        },
        start: PolicyWeights.defaults,
      );

      expect(result.evaluations, calls);
    });

    test('rejects a parameter that is not a weight', () {
      expect(
        () => const CoordinateSearch().minimize(
          objective: bowlAt(PolicyWeights.defaults),
          parameters: const ['hiddenCelWeight'],
        ),
        throwsArgumentError,
      );
    });

    test('rejects an empty parameter list', () {
      expect(
        () => const CoordinateSearch().minimize(
          objective: bowlAt(PolicyWeights.defaults),
          parameters: const [],
        ),
        throwsArgumentError,
      );
    });

    test('default steps scale with each weight range', () {
      kPolicyWeightSearchRanges.forEach((key, range) {
        expect(
          kDefaultWeightSteps[key],
          closeTo((range.max - range.min) / 8, 1e-12),
          reason: key,
        );
      });
    });
  });
}
