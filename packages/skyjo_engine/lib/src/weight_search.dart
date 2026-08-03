/// Derivative-free parameter search over [PolicyWeights].
///
/// The offline calibration harness in `tools/calibration` tunes weights by
/// black-box search over self-play batches; fitting a real player's weights
/// from their logged decisions is the same search against a different
/// objective. This is that search, factored out so there is one
/// implementation rather than one per caller — a rollout policy is not
/// differentiable and its objectives are noisy step functions, so the
/// method has to be one that only ever asks "is this point better?".
///
/// The engine owns it rather than the calibration tool because the
/// dependency runs engine ← tool: the profile fitter lives here and cannot
/// import a script from `tools/`.
library;

import 'policy_weights.dart';

/// A black-box objective over a candidate configuration. **Lower is
/// better** — callers maximizing something should return its negation.
///
/// Should be deterministic in [candidate]: the search accepts a point the
/// moment it scores better, so an objective that returns a different value
/// each call will wander on noise. Seed any randomness identically per
/// evaluation (`Random(fixedSeed)`), don't share a live generator.
typedef WeightObjective = double Function(PolicyWeights candidate);

/// Inclusive range a searched weight is confined to.
typedef WeightRange = ({double min, double max});

/// How many steps it takes to cross a weight's whole search range at the
/// starting step size.
const double _stepsPerRange = 8;

/// The step size each weight starts at: an eighth of its range in
/// [kPolicyWeightSearchRanges].
///
/// Scaling by range rather than using one number everywhere matters more
/// than it looks. The weights sit on different scales — a multiplier around
/// 1 next to a threshold measured in card points — and on a step-function
/// objective a step too small for its axis never flips any decision, so the
/// search reads that axis as useless and walks away. Fitting synthetic
/// self-play logs with a flat 0.5 step left the recovered weights up to 29
/// percentage points of agreement short of the truth that generated them,
/// on positions where range-scaled steps came within 2. Eighths and
/// sixteenths scored identically, so this takes the cheaper one.
final Map<String, double> kDefaultWeightSteps = Map.unmodifiable({
  for (final entry in kPolicyWeightSearchRanges.entries)
    entry.key: (entry.value.max - entry.value.min) / _stepsPerRange,
});

/// Where a [CoordinateSearch] finished.
class WeightSearchResult {
  /// The best configuration found.
  final PolicyWeights weights;

  /// [weights]'s objective value. Lower is better.
  final double objective;

  /// The value the search started from, for judging whether it achieved
  /// anything.
  final double startObjective;

  /// How many times the objective was called — the real cost of the search.
  final int evaluations;

  /// How many full sweeps over the searched parameters ran.
  final int passes;

  /// True if the search stopped because its step sizes fell below
  /// [CoordinateSearch.minStep], false if it ran out of passes first. A
  /// false here means the result is wherever the budget ran out, not a
  /// local optimum.
  final bool converged;

  const WeightSearchResult({
    required this.weights,
    required this.objective,
    required this.startObjective,
    required this.evaluations,
    required this.passes,
    required this.converged,
  });

  /// How much the objective improved, positive when the search helped.
  double get improvement => startObjective - objective;

  @override
  String toString() =>
      'WeightSearchResult(objective ${objective.toStringAsFixed(4)} from '
      '${startObjective.toStringAsFixed(4)}, $evaluations evals, '
      '$passes passes, ${converged ? 'converged' : 'budget exhausted'})';
}

/// Coordinate (compass) search: repeatedly try stepping each weight up and
/// down on its own, keep any step that improves the objective, and halve
/// the step sizes once a whole sweep finds no improvement.
///
/// Chosen over a grid search because the cost of a grid is exponential in
/// the number of weights, and over anything gradient-based because the
/// objectives here are step functions — a decision log's disagreement count
/// changes only when a candidate actually flips one of the recorded
/// choices, so it is flat almost everywhere and has no useful derivative.
/// Coordinate search handles that: it only ever compares two points.
///
/// The flip side is that it finds a *local* optimum along the axes, and
/// only ever refines its step sizes, never grows them. Two things it will
/// therefore miss: an improvement reachable only by moving two weights at
/// once, and one lying further away than the first stride across ground
/// that is flat all the way there. Both are escaped the same way — start
/// somewhere else and compare — which is why [start] is exposed rather than
/// fixed at the defaults.
class CoordinateSearch {
  /// Fallback starting step for a weight that [kDefaultWeightSteps] has no
  /// entry for — i.e. one with no declared search range.
  final double initialStep;

  /// Per-weight starting steps, keyed as in [PolicyWeights.toMap]. Anything
  /// not named here falls back to [kDefaultWeightSteps], then to
  /// [initialStep].
  final Map<String, double> steps;

  /// Bounds each searched weight is kept inside, keyed as in
  /// [PolicyWeights.toMap]. Defaults to [kPolicyWeightSearchRanges]; pass
  /// `const {}` to search unbounded.
  final Map<String, WeightRange> bounds;

  /// The search stops once every step size has shrunk below this.
  final double minStep;

  /// Factor step sizes are multiplied by after a sweep with no improvement.
  final double stepDecay;

  /// Cap on sweeps, so a pathological objective can't spin forever.
  final int maxPasses;

  /// Improvement smaller than this doesn't count as an improvement, so
  /// floating-point noise can't keep the search moving forever.
  final double tolerance;

  const CoordinateSearch({
    this.initialStep = 0.5,
    this.steps = const {},
    this.bounds = kPolicyWeightSearchRanges,
    this.minStep = 0.02,
    this.stepDecay = 0.5,
    this.maxPasses = 200,
    this.tolerance = 1e-9,
  });

  /// Searches for the [PolicyWeights] minimizing [objective], starting from
  /// [start].
  ///
  /// [parameters] limits the search to the named weights (as in
  /// [PolicyWeights.toMap]); the rest keep their value in [start]. Use it to
  /// avoid fitting a weight the objective cannot distinguish — an
  /// unidentifiable parameter otherwise drifts to wherever noise pushed it
  /// and reads as a finding. Omit it to search all of them.
  ///
  /// Throws an [ArgumentError] if [parameters] names something that isn't a
  /// weight, or names nothing at all.
  WeightSearchResult minimize({
    required WeightObjective objective,
    PolicyWeights start = PolicyWeights.defaults,
    Iterable<String>? parameters,
  }) {
    final current = start.toMap();
    final names = parameters?.toList() ?? current.keys.toList();
    for (final name in names) {
      if (!current.containsKey(name)) {
        throw ArgumentError.value(
          name,
          'parameters',
          'is not a policy weight; expected one of ${current.keys.join(', ')}',
        );
      }
    }
    if (names.isEmpty) {
      throw ArgumentError.value(
        parameters,
        'parameters',
        'must name at least one weight to search over',
      );
    }

    var evaluations = 0;
    double evaluate(Map<String, double> point) {
      evaluations++;
      return objective(PolicyWeights.fromMap(point));
    }

    final startObjective = evaluate(current);
    var best = startObjective;
    final stepFor = {
      for (final name in names)
        name: steps[name] ?? kDefaultWeightSteps[name] ?? initialStep,
    };

    var passes = 0;
    var converged = false;
    while (passes < maxPasses) {
      passes++;
      var improved = false;
      for (final name in names) {
        final step = stepFor[name]!;
        for (final delta in [step, -step]) {
          final moved = _clamp(name, current[name]! + delta);
          if (moved == current[name]) continue;
          final candidate = Map<String, double>.of(current)..[name] = moved;
          final score = evaluate(candidate);
          if (score < best - tolerance) {
            best = score;
            current[name] = moved;
            // Take the first improvement rather than the best of the two
            // directions: the next sweep revisits this axis anyway. Scoring
            // both directions and keeping the better one was tried and
            // reached exactly the same optima on the synthetic decision
            // logs, for about 15% more evaluations.
            improved = true;
            break;
          }
        }
      }
      if (improved) continue;

      // A whole sweep moved nothing at this resolution — refine and retry.
      var largest = 0.0;
      for (final name in names) {
        final next = stepFor[name]! * stepDecay;
        stepFor[name] = next;
        if (next > largest) largest = next;
      }
      if (largest < minStep) {
        converged = true;
        break;
      }
    }

    return WeightSearchResult(
      weights: PolicyWeights.fromMap(current),
      objective: best,
      startObjective: startObjective,
      evaluations: evaluations,
      passes: passes,
      converged: converged,
    );
  }

  double _clamp(String name, double value) {
    final range = bounds[name];
    if (range == null) return value;
    if (value < range.min) return range.min;
    if (value > range.max) return range.max;
    return value;
  }
}
