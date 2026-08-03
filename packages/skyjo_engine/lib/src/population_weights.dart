/// Population-level pooling for per-profile [PolicyWeights] estimates.
///
/// Fitting one opponent's weights from their own logged decisions
/// (`PolicyWeightsFitter`) is high variance: a handful of games pins down
/// only the choices that actually came up. The standard fix is shrinkage —
/// pull each individual estimate toward the average across everybody, by an
/// amount that shrinks as that person's own evidence grows. With a lot of
/// logged games you get their real style; with almost none you get the
/// typical player, which is a far better guess than an overfitted one.
///
/// Nothing here consumes a blended result yet: the search still rolls
/// opponents out with a single shared policy. This is the estimation
/// machinery, tested and ready for the point where real decision logging
/// exists to feed it.
library;

import 'player_profile.dart';
import 'policy_weights.dart';

/// How many games' worth of evidence the population average is treated as
/// being worth — the `k` in the shrinkage blend.
///
/// At `gamesLogged == k` a profile's own estimate and the population average
/// carry equal weight. 10 is a judgement call, not a measured value: a fit
/// from two or three games is mostly noise and should barely move off the
/// population, while by twenty-odd games a recurring opponent's own style
/// should dominate. Re-tune it against real logs once they exist — the
/// honest test is which value predicts held-out decisions best.
const double kPopulationPriorStrength = 10.0;

/// Minimum [PlayerProfile.gamesLogged] before a profile's estimate is
/// allowed into the population average.
///
/// Keeps the pooled average from being dragged around by fits that are
/// themselves nearly pure noise. It is not a claim that three games make a
/// good individual estimate — only that below that a profile contributes
/// more noise than signal to the pool.
const int kMinGamesForPopulationAverage = 3;

/// Blends an individual [PolicyWeights] estimate toward [population],
/// weighted by how much evidence the individual estimate rests on.
///
/// `blended = (n / (n + k)) * individual + (k / (n + k)) * population`,
/// applied per weight, where `n` is [gamesLogged] and `k` is
/// [priorStrength]. Every weight is a plain scalar, so this is exactly a
/// field-by-field linear interpolation ([PolicyWeights.lerp]).
///
/// Returns [population] unchanged when [individual] is `null` (no fit has
/// been run) or [gamesLogged] is 0, and [individual] unchanged when
/// [priorStrength] is 0 (no prior).
///
/// Throws an [ArgumentError] if [gamesLogged] or [priorStrength] is
/// negative.
PolicyWeights blendPolicyWeights({
  required PolicyWeights? individual,
  required PolicyWeights population,
  required int gamesLogged,
  double priorStrength = kPopulationPriorStrength,
}) {
  if (gamesLogged < 0) {
    throw ArgumentError.value(gamesLogged, 'gamesLogged', 'cannot be negative');
  }
  if (priorStrength < 0) {
    throw ArgumentError.value(
      priorStrength,
      'priorStrength',
      'cannot be negative',
    );
  }
  if (individual == null || gamesLogged == 0) return population;
  final total = gamesLogged + priorStrength;
  // Only reachable with priorStrength == 0, where the prior carries no
  // weight at all and the individual estimate stands alone.
  if (total == 0) return individual;
  return PolicyWeights.lerp(population, individual, gamesLogged / total);
}

/// The average [PolicyWeights] across every profile with enough logged
/// games to be worth pooling — the prior an individual estimate is shrunk
/// toward.
///
/// An unweighted mean over qualifying profiles, so one heavily-logged
/// opponent cannot define "typical" on their own. That is the deliberate
/// simple starting point; weighting each profile by its own
/// [PlayerProfile.gamesLogged] is the obvious refinement once there are
/// enough profiles for the difference to matter.
class PopulationPolicyWeights {
  /// The pooled average, or [PolicyWeights.defaults] when no profile
  /// qualifies yet.
  final PolicyWeights mean;

  /// How many profiles [mean] is averaged over. 0 means [mean] is the
  /// shipped default rather than anything learned.
  final int profileCount;

  const PopulationPolicyWeights({
    required this.mean,
    required this.profileCount,
  });

  /// The starting point with nothing logged anywhere: the shipped defaults,
  /// contributed by nobody.
  static const PopulationPolicyWeights untrained = PopulationPolicyWeights(
    mean: PolicyWeights.defaults,
    profileCount: 0,
  );

  /// Whether [mean] reflects at least one fitted profile.
  bool get isTrained => profileCount > 0;

  /// Recomputes the average from scratch across [profiles].
  ///
  /// Profiles with no [PlayerProfile.estimatedWeights], or with fewer than
  /// [minGamesLogged] games behind it, are skipped. Recomputing is cheap —
  /// there are a handful of profiles, not a database — so this is the path
  /// to prefer whenever a profile's estimate may have been *re-fitted*, for
  /// which [including] would double-count.
  ///
  /// Throws an [ArgumentError] if [minGamesLogged] is negative.
  factory PopulationPolicyWeights.fromProfiles(
    Iterable<PlayerProfile> profiles, {
    int minGamesLogged = kMinGamesForPopulationAverage,
  }) {
    if (minGamesLogged < 0) {
      throw ArgumentError.value(
        minGamesLogged,
        'minGamesLogged',
        'cannot be negative',
      );
    }
    final sums = <String, double>{};
    var count = 0;
    for (final profile in profiles) {
      final weights = profile.estimatedWeights;
      if (weights == null || profile.gamesLogged < minGamesLogged) continue;
      count++;
      weights.toMap().forEach((key, value) {
        sums[key] = (sums[key] ?? 0) + value;
      });
    }
    if (count == 0) return untrained;
    return PopulationPolicyWeights(
      mean: PolicyWeights.fromMap({
        for (final entry in sums.entries) entry.key: entry.value / count,
      }),
      profileCount: count,
    );
  }

  /// The average updated to include one more profile, without re-reading
  /// the ones already counted — the running-average form.
  ///
  /// Only correct for a profile *not already counted* in this average. A
  /// profile whose weights were re-fitted is already in there under its old
  /// estimate, and folding it in again would count it twice; rebuild with
  /// [PopulationPolicyWeights.fromProfiles] in that case.
  ///
  /// Returns this average unchanged if [profile] doesn't qualify.
  PopulationPolicyWeights including(
    PlayerProfile profile, {
    int minGamesLogged = kMinGamesForPopulationAverage,
  }) {
    final weights = profile.estimatedWeights;
    if (weights == null || profile.gamesLogged < minGamesLogged) return this;
    final count = profileCount + 1;
    // Incremental mean: mean + (x - mean) / n, which for a scalar field is
    // exactly a 1/n step from the old mean toward the new observation. At
    // count == 1 that lands on `weights` and discards the untrained
    // placeholder, as it should.
    return PopulationPolicyWeights(
      mean: PolicyWeights.lerp(mean, weights, 1 / count),
      profileCount: count,
    );
  }

  /// The weights to actually use for [profile]: their own estimate shrunk
  /// toward this population average by their own data volume.
  ///
  /// Falls back to [mean] for a profile with no estimate of its own.
  PolicyWeights blendedFor(
    PlayerProfile profile, {
    double priorStrength = kPopulationPriorStrength,
  }) => blendPolicyWeights(
    individual: profile.estimatedWeights,
    population: mean,
    gamesLogged: profile.gamesLogged,
    priorStrength: priorStrength,
  );

  @override
  bool operator ==(Object other) =>
      other is PopulationPolicyWeights &&
      other.mean == mean &&
      other.profileCount == profileCount;

  @override
  int get hashCode => Object.hash(mean, profileCount);

  @override
  String toString() =>
      'PopulationPolicyWeights(over $profileCount profile(s): $mean)';
}
