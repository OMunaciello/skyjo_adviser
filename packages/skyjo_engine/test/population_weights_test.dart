import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

/// A profile carrying a fitted configuration and the evidence behind it.
PlayerProfile fitted(String name, PolicyWeights weights, int gamesLogged) =>
    PlayerProfile(
      name: name,
      gamesLogged: gamesLogged,
      estimatedWeights: weights,
    );

/// Distinctive individual estimate, well away from every default so a blend
/// that quietly ignored one side would be obvious.
const individual = PolicyWeights(
  hiddenCellWeight: 1.5,
  columnCompletionWeight: 2.0,
  columnProgressWeight: 0.9,
  swapGainThreshold: 4.0,
  discardTakeMargin: 2.0,
  closeRoundUrgency: 3.0,
);

const population = PolicyWeights(
  hiddenCellWeight: 0.5,
  columnCompletionWeight: 1.0,
  columnProgressWeight: 0.1,
  swapGainThreshold: 0.0,
  discardTakeMargin: 0.0,
  closeRoundUrgency: 1.0,
);

void main() {
  group('PolicyWeights.lerp', () {
    test('returns the endpoints exactly', () {
      expect(PolicyWeights.lerp(population, individual, 0), population);
      expect(PolicyWeights.lerp(population, individual, 1), individual);
    });

    test('interpolates every weight, not just the first', () {
      final half = PolicyWeights.lerp(population, individual, 0.5);

      expect(half.hiddenCellWeight, closeTo(1.0, 1e-12));
      expect(half.columnCompletionWeight, closeTo(1.5, 1e-12));
      expect(half.columnProgressWeight, closeTo(0.5, 1e-12));
      expect(half.swapGainThreshold, closeTo(2.0, 1e-12));
      expect(half.discardTakeMargin, closeTo(1.0, 1e-12));
      expect(half.closeRoundUrgency, closeTo(2.0, 1e-12));
    });
  });

  group('blendPolicyWeights', () {
    test('converges to the population average as evidence vanishes', () {
      final blended = blendPolicyWeights(
        individual: individual,
        population: population,
        gamesLogged: 0,
      );

      expect(blended, population);
    });

    test('converges to the individual estimate as evidence grows', () {
      // n/(n+k) with k = 10: half the way at 10 games, and asymptotically
      // all the way. Checked on one weight per step, then on the whole
      // configuration at the limit.
      double hiddenAt(int games) => blendPolicyWeights(
        individual: individual,
        population: population,
        gamesLogged: games,
      ).hiddenCellWeight;

      expect(hiddenAt(0), 0.5);
      expect(hiddenAt(10), closeTo(1.0, 1e-12));
      expect(hiddenAt(100), closeTo(1.409, 0.001));
      expect(hiddenAt(100000), closeTo(individual.hiddenCellWeight, 0.001));

      // Monotone all the way up: more of a player's own games never moves
      // the blend back toward the population.
      var previous = hiddenAt(0);
      for (final games in [1, 3, 5, 10, 25, 50, 200, 1000]) {
        final current = hiddenAt(games);
        expect(current, greaterThan(previous));
        previous = current;
      }
    });

    test('splits evenly at exactly the prior strength', () {
      final blended = blendPolicyWeights(
        individual: individual,
        population: population,
        gamesLogged: kPopulationPriorStrength.round(),
      );

      expect(
        blended.swapGainThreshold,
        closeTo(
          (individual.swapGainThreshold + population.swapGainThreshold) / 2,
          1e-12,
        ),
      );
    });

    test('a stronger prior shrinks harder at the same evidence', () {
      double hiddenAt(double k) => blendPolicyWeights(
        individual: individual,
        population: population,
        gamesLogged: 10,
        priorStrength: k,
      ).hiddenCellWeight;

      expect(hiddenAt(1), greaterThan(hiddenAt(10)));
      expect(hiddenAt(10), greaterThan(hiddenAt(100)));
    });

    test('a zero prior leaves the individual estimate alone', () {
      expect(
        blendPolicyWeights(
          individual: individual,
          population: population,
          gamesLogged: 4,
          priorStrength: 0,
        ),
        individual,
      );
    });

    test('falls back to the population with no individual estimate', () {
      expect(
        blendPolicyWeights(
          individual: null,
          population: population,
          gamesLogged: 50,
        ),
        population,
      );
    });

    test('rejects negative evidence or prior strength', () {
      expect(
        () => blendPolicyWeights(
          individual: individual,
          population: population,
          gamesLogged: -1,
        ),
        throwsArgumentError,
      );
      expect(
        () => blendPolicyWeights(
          individual: individual,
          population: population,
          gamesLogged: 1,
          priorStrength: -1,
        ),
        throwsArgumentError,
      );
    });
  });

  group('PopulationPolicyWeights.fromProfiles', () {
    test('is the shipped defaults when nobody qualifies', () {
      final pooled = PopulationPolicyWeights.fromProfiles([
        PlayerProfile.newProfile('no data'),
        fitted('too few games', individual, kMinGamesForPopulationAverage - 1),
        const PlayerProfile(name: 'games but no fit', gamesLogged: 40),
      ]);

      expect(pooled, PopulationPolicyWeights.untrained);
      expect(pooled.mean, PolicyWeights.defaults);
      expect(pooled.isTrained, isFalse);
    });

    test('averages the qualifying profiles field by field', () {
      final pooled = PopulationPolicyWeights.fromProfiles([
        fitted('a', individual, 20),
        fitted('b', population, 20),
        fitted('excluded', PolicyWeights.neutral, 1),
      ]);

      expect(pooled.profileCount, 2);
      expect(pooled.isTrained, isTrue);
      expect(pooled.mean, PolicyWeights.lerp(individual, population, 0.5));
    });

    test('weights every profile equally, however much each has logged', () {
      final lopsided = PopulationPolicyWeights.fromProfiles([
        fitted('veteran', individual, 500),
        fitted('newcomer', population, 3),
      ]);

      expect(
        lopsided.mean.hiddenCellWeight,
        closeTo(
          (individual.hiddenCellWeight + population.hiddenCellWeight) / 2,
          1e-12,
        ),
      );
    });

    test('rejects a negative minimum', () {
      expect(
        () =>
            PopulationPolicyWeights.fromProfiles(const [], minGamesLogged: -1),
        throwsArgumentError,
      );
    });
  });

  group('PopulationPolicyWeights.including', () {
    test('the running average matches a full recompute', () {
      final profiles = [
        fitted('a', individual, 20),
        fitted('b', population, 20),
        fitted('c', PolicyWeights.neutral, 20),
      ];

      var running = PopulationPolicyWeights.untrained;
      for (final profile in profiles) {
        running = running.including(profile);
      }
      final recomputed = PopulationPolicyWeights.fromProfiles(profiles);

      expect(running.profileCount, recomputed.profileCount);
      running.mean.toMap().forEach((key, value) {
        expect(value, closeTo(recomputed.mean.toMap()[key]!, 1e-12));
      });
    });

    test('the first profile replaces the untrained default outright', () {
      final pooled = PopulationPolicyWeights.untrained.including(
        fitted('a', individual, 20),
      );

      expect(pooled.mean, individual);
      expect(pooled.profileCount, 1);
    });

    test('a profile that does not qualify changes nothing', () {
      final base = PopulationPolicyWeights.fromProfiles([
        fitted('a', individual, 20),
      ]);

      expect(base.including(PlayerProfile.newProfile('nobody')), base);
      expect(base.including(fitted('sparse', population, 1)), base);
    });
  });

  group('PopulationPolicyWeights.blendedFor', () {
    test('shrinks a thinly-evidenced profile toward the pool', () {
      final pooled = PopulationPolicyWeights.fromProfiles([
        fitted('a', population, 40),
        fitted('b', population, 40),
      ]);
      final sparse = fitted('sparse', individual, 1);

      final blended = pooled.blendedFor(sparse);

      // 1 game against a prior worth 10 leaves it mostly the population.
      expect(
        (blended.hiddenCellWeight - population.hiddenCellWeight).abs(),
        lessThan(
          (blended.hiddenCellWeight - individual.hiddenCellWeight).abs(),
        ),
      );
    });

    test('gives an unfitted profile the population average', () {
      final pooled = PopulationPolicyWeights.fromProfiles([
        fitted('a', individual, 40),
      ]);

      expect(
        pooled.blendedFor(PlayerProfile.newProfile('stranger')),
        individual,
      );
    });
  });
}
