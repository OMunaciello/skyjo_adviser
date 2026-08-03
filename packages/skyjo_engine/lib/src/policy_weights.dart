/// Tunable weights for [WeightedRolloutPolicy].
///
/// Deliberately a small, flat, named set: these are the knobs the offline
/// calibration harness in `tools/calibration` searches over. Every weight
/// has a defensible default that makes the policy behave sensibly with no
/// tuning at all, and every weight is scaled so that its neutral value is
/// obvious (1.0 for "score this effect exactly", 0.0 for "ignore this").
///
/// This is a plain value object — no learning, no framework, just numbers
/// a black-box parameter search can perturb.
class PolicyWeights {
  /// Multiplier applied to the mean unknown card when valuing a face-down
  /// cell.
  ///
  /// 1.0 is risk-neutral: a face-down cell is worth exactly the average of
  /// what's left in the pool. Above 1.0 the policy treats face-down cells as
  /// worse than they probably are and swaps into them more eagerly; below
  /// 1.0 it prefers to keep them and target known-bad cells instead.
  ///
  /// The default is deliberately *not* the risk-neutral 1.0. Self-play
  /// calibration (`tools/calibration/bin/compare_policies.dart`) puts the
  /// optimum on a broad plateau between roughly 0.50 and 0.75, with 0.65
  /// beating risk-neutral play about 78% to 22% and falling off sharply
  /// above 0.85 and below 0.25. The intuition: swapping into a face-down
  /// cell throws away a card you haven't seen, and the option value of
  /// leaving it face-down is worth more than its raw expectation.
  final double hiddenCellWeight;

  /// Weight on the points removed by completing three-of-a-kind in a column.
  ///
  /// 1.0 scores it exactly — completing a column of `v` removes three cards
  /// worth `v` each. Above 1.0 additionally rewards the tempo of a smaller
  /// grid (fewer cells left to resolve); below 1.0 discounts it. Note this
  /// is correctly *negative* for columns of negative cards, where removing
  /// them raises your score.
  final double columnCompletionWeight;

  /// Weight on the speculative value of leaving two matching face-up cards
  /// in a column, which a later card might complete.
  ///
  /// Purely a guess about the future, so the default is well below
  /// [columnCompletionWeight].
  final double columnProgressWeight;

  /// Minimum swap score required before swapping is preferred over throwing
  /// the card away and flipping a face-down cell.
  ///
  /// This is the "keep vs. swap a revealed high card" threshold. Raise it to
  /// make the policy pickier about swapping and keener to reveal.
  final double swapGainThreshold;

  /// Extra margin the known discard top must beat a blind draw by before the
  /// policy commits to taking it.
  ///
  /// 0.0 takes the discard whenever it looks better than an average draw.
  /// Positive values make the policy hold out for the draw pile.
  final double discardTakeMargin;

  /// Bias toward revealing (and so closing the round) as the grid fills up.
  ///
  /// Scaled by the fraction of the grid already resolved, so it does nothing
  /// early and grows as the player nears going out. 0.0 disables it — the
  /// default, since rushing the close risks the doubling penalty.
  final double closeRoundUrgency;

  const PolicyWeights({
    this.hiddenCellWeight = 0.65,
    this.columnCompletionWeight = 1.0,
    this.columnProgressWeight = 0.3,
    this.swapGainThreshold = 0.0,
    this.discardTakeMargin = 0.0,
    this.closeRoundUrgency = 0.0,
  });

  /// The shipped configuration.
  ///
  /// Every weight scores its effect at face value except
  /// [hiddenCellWeight], which is calibrated — see its documentation for the
  /// self-play evidence.
  static const PolicyWeights defaults = PolicyWeights();

  /// Risk-neutral weighting: every effect scored exactly at face value, no
  /// calibration applied. Kept as the control that [defaults] is measured
  /// against, and as the starting point for a fresh parameter search.
  static const PolicyWeights neutral = PolicyWeights(hiddenCellWeight: 1.0);

  PolicyWeights copyWith({
    double? hiddenCellWeight,
    double? columnCompletionWeight,
    double? columnProgressWeight,
    double? swapGainThreshold,
    double? discardTakeMargin,
    double? closeRoundUrgency,
  }) => PolicyWeights(
    hiddenCellWeight: hiddenCellWeight ?? this.hiddenCellWeight,
    columnCompletionWeight:
        columnCompletionWeight ?? this.columnCompletionWeight,
    columnProgressWeight: columnProgressWeight ?? this.columnProgressWeight,
    swapGainThreshold: swapGainThreshold ?? this.swapGainThreshold,
    discardTakeMargin: discardTakeMargin ?? this.discardTakeMargin,
    closeRoundUrgency: closeRoundUrgency ?? this.closeRoundUrgency,
  );

  /// Field-by-field linear interpolation: `t == 0` returns [a] exactly,
  /// `t == 1` returns [b] exactly, and values in between mix the two.
  ///
  /// Goes through [toMap]/[fromMap] instead of naming the fields, so a
  /// weight added there is interpolated without touching this. Every weight
  /// is a plain scalar, which is what makes a per-field blend meaningful at
  /// all — see `blendPolicyWeights`.
  ///
  /// [t] outside 0..1 extrapolates rather than clamping; callers that mean
  /// "somewhere between these two" should pass a fraction in range.
  static PolicyWeights lerp(PolicyWeights a, PolicyWeights b, double t) {
    final from = a.toMap();
    final to = b.toMap();
    return PolicyWeights.fromMap({
      for (final key in from.keys) key: from[key]! * (1 - t) + to[key]! * t,
    });
  }

  /// The weights as a name → value map, for reporting and for generic
  /// coordinate-ascent style search that shouldn't hard-code field names.
  Map<String, double> toMap() => {
    'hiddenCellWeight': hiddenCellWeight,
    'columnCompletionWeight': columnCompletionWeight,
    'columnProgressWeight': columnProgressWeight,
    'swapGainThreshold': swapGainThreshold,
    'discardTakeMargin': discardTakeMargin,
    'closeRoundUrgency': closeRoundUrgency,
  };

  /// Rebuilds from [toMap] output, falling back to the default for any
  /// missing key. Unknown keys throw, so a typo in a search script fails
  /// loudly instead of silently tuning nothing.
  factory PolicyWeights.fromMap(Map<String, double> values) {
    const known = {
      'hiddenCellWeight',
      'columnCompletionWeight',
      'columnProgressWeight',
      'swapGainThreshold',
      'discardTakeMargin',
      'closeRoundUrgency',
    };
    final unknown = values.keys.toSet().difference(known);
    if (unknown.isNotEmpty) {
      throw ArgumentError('Unknown policy weight(s): ${unknown.join(', ')}');
    }
    const fallback = PolicyWeights();
    return PolicyWeights(
      hiddenCellWeight: values['hiddenCellWeight'] ?? fallback.hiddenCellWeight,
      columnCompletionWeight:
          values['columnCompletionWeight'] ?? fallback.columnCompletionWeight,
      columnProgressWeight:
          values['columnProgressWeight'] ?? fallback.columnProgressWeight,
      swapGainThreshold:
          values['swapGainThreshold'] ?? fallback.swapGainThreshold,
      discardTakeMargin:
          values['discardTakeMargin'] ?? fallback.discardTakeMargin,
      closeRoundUrgency:
          values['closeRoundUrgency'] ?? fallback.closeRoundUrgency,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PolicyWeights &&
      other.hiddenCellWeight == hiddenCellWeight &&
      other.columnCompletionWeight == columnCompletionWeight &&
      other.columnProgressWeight == columnProgressWeight &&
      other.swapGainThreshold == swapGainThreshold &&
      other.discardTakeMargin == discardTakeMargin &&
      other.closeRoundUrgency == closeRoundUrgency;

  @override
  int get hashCode => Object.hash(
    hiddenCellWeight,
    columnCompletionWeight,
    columnProgressWeight,
    swapGainThreshold,
    discardTakeMargin,
    closeRoundUrgency,
  );

  @override
  String toString() =>
      'PolicyWeights(${toMap().entries.map((e) => '${e.key}: ${e.value}').join(', ')})';
}

/// The range each weight is worth searching over, keyed as in
/// [PolicyWeights.toMap].
///
/// Not a validity constraint — [PolicyWeights] accepts any double, and the
/// self-play harness is free to try a value outside these bounds by hand.
/// This is the box an automatic search should stay inside so that a weight
/// the evidence cannot pin down drifts somewhere plausible instead of
/// running off to infinity.
///
/// The multipliers bottom out at 0 (the "ignore this effect" end) and stop
/// somewhat above 1 (scoring the effect at more than face value); the
/// point-scale thresholds span roughly one card value either side of
/// neutral, since a threshold beyond that would suppress the behaviour it
/// gates entirely.
const Map<String, ({double min, double max})> kPolicyWeightSearchRanges = {
  'hiddenCellWeight': (min: 0.0, max: 2.0),
  'columnCompletionWeight': (min: 0.0, max: 3.0),
  'columnProgressWeight': (min: 0.0, max: 3.0),
  'swapGainThreshold': (min: -6.0, max: 12.0),
  'discardTakeMargin': (min: -6.0, max: 12.0),
  'closeRoundUrgency': (min: 0.0, max: 12.0),
};
