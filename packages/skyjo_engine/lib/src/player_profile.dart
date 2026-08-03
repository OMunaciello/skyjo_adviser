import 'policy_weights.dart';

/// Behavioral profile of one recurring, real opponent.
///
/// A plain, serializable value object: it only holds stats, it does not
/// compute or update them. Persistence (loading/saving between app runs)
/// and updating a profile's stats from logged games both belong in the UI
/// layer, not here.
///
/// A freshly created profile ([PlayerProfile.newProfile], with no rounds
/// observed) carries no usable behavioral information —
/// [RuleBasedOpponentEstimator] falls back to its generic defaults
/// whenever [roundsObserved] is 0.
class PlayerProfile {
  final String name;

  /// Number of completed rounds this profile's stats are derived from.
  ///
  /// 0 for a freshly created profile — every stat below is a placeholder
  /// until this is positive.
  final int roundsObserved;

  /// This player's average number of their own turns to fully resolve
  /// their grid, across [roundsObserved] logged rounds. `null` with no
  /// data.
  ///
  /// Counts turns actually taken, so it covers the cells still face-down
  /// after the deal, not all of them — a player who resolves roughly one
  /// cell per turn scores about `kCellsToResolvePerRound`, not `kGridSize`.
  ///
  /// Feeds [RuleBasedOpponentEstimator]'s "turns until likely round-end"
  /// pace estimate — the one place a profile currently changes the
  /// estimate. Card values are dealt randomly, so a profile can't inform
  /// the score distribution; pace is behavioral, so it can.
  final double? averageTurnsToClose;

  /// How this player's willingness to become the round closer compares to
  /// a risk-neutral baseline: positive means they tend to close carrying
  /// more expected hidden-card risk than a neutral player would (they
  /// close early); negative means they wait for a safer position. `0.0` is
  /// the neutral default.
  ///
  /// Not yet consumed by [RuleBasedOpponentEstimator] v1 — reserved for a
  /// closing-risk-aware estimator once logged games exist to calibrate
  /// what "relative to visible risk" should mean numerically.
  final double closingRiskBias;

  /// How many complete games of logged decisions [estimatedWeights] was
  /// fitted from, or 0 if none have been.
  ///
  /// Deliberately separate from [roundsObserved]: that counts the rounds
  /// behind the pace stats above, which can be filled in from a final
  /// scoresheet, while this counts games whose *individual decisions* were
  /// recorded. The two grow at different rates and mean different things,
  /// and only this one measures the evidence behind a weight fit.
  ///
  /// This is the `n` in the shrinkage blend — see `blendPolicyWeights`.
  final int gamesLogged;

  /// This player's own rollout weights, fitted from their logged decisions,
  /// or `null` if no fit has been run for them.
  ///
  /// A raw individual estimate: with few logged games it is a noisy fit and
  /// should be shrunk toward the population average before use, rather than
  /// consumed directly — that is what `blendPolicyWeights` is for.
  ///
  /// Unlike the pace stats above, this is genuinely a behavioral model:
  /// it says how this person trades off revealing against swapping, not
  /// what cards they hold.
  final PolicyWeights? estimatedWeights;

  const PlayerProfile({
    required this.name,
    this.roundsObserved = 0,
    this.averageTurnsToClose,
    this.closingRiskBias = 0.0,
    this.gamesLogged = 0,
    this.estimatedWeights,
  });

  /// A freshly created profile for a new opponent, with no observed data.
  factory PlayerProfile.newProfile(String name) => PlayerProfile(name: name);

  PlayerProfile copyWith({
    String? name,
    int? roundsObserved,
    double? averageTurnsToClose,
    bool clearAverageTurnsToClose = false,
    double? closingRiskBias,
    int? gamesLogged,
    PolicyWeights? estimatedWeights,
    bool clearEstimatedWeights = false,
  }) => PlayerProfile(
    name: name ?? this.name,
    roundsObserved: roundsObserved ?? this.roundsObserved,
    averageTurnsToClose: clearAverageTurnsToClose
        ? null
        : (averageTurnsToClose ?? this.averageTurnsToClose),
    closingRiskBias: closingRiskBias ?? this.closingRiskBias,
    gamesLogged: gamesLogged ?? this.gamesLogged,
    estimatedWeights: clearEstimatedWeights
        ? null
        : (estimatedWeights ?? this.estimatedWeights),
  );

  /// Plain-value serialization: `String` / `int` / `double` / `null`, plus a
  /// nested name → value map for [estimatedWeights]. The UI layer decides
  /// how (and whether) to persist the result.
  Map<String, Object?> toJson() => {
    'name': name,
    'roundsObserved': roundsObserved,
    'averageTurnsToClose': averageTurnsToClose,
    'closingRiskBias': closingRiskBias,
    'gamesLogged': gamesLogged,
    'estimatedWeights': estimatedWeights?.toMap(),
  };

  /// Rebuilds from [toJson] output.
  ///
  /// Numeric fields accept `num` rather than requiring `double`/`int`
  /// exactly, since a round-trip through JSON text can turn a whole-number
  /// double into an `int` (`4.0` may decode as `4`) depending on the
  /// encoder.
  ///
  /// Throws an [ArgumentError] if `estimatedWeights` names a weight that
  /// [PolicyWeights.fromMap] doesn't recognize — a stored profile written by
  /// a build with different weights can't be read as if it matched this one.
  factory PlayerProfile.fromJson(Map<String, Object?> json) => PlayerProfile(
    name: json['name'] as String,
    roundsObserved: (json['roundsObserved'] as num?)?.toInt() ?? 0,
    averageTurnsToClose: (json['averageTurnsToClose'] as num?)?.toDouble(),
    closingRiskBias: (json['closingRiskBias'] as num?)?.toDouble() ?? 0.0,
    gamesLogged: (json['gamesLogged'] as num?)?.toInt() ?? 0,
    estimatedWeights: _weightsFromJson(json['estimatedWeights']),
  );

  static PolicyWeights? _weightsFromJson(Object? encoded) {
    if (encoded == null) return null;
    final map = (encoded as Map<Object?, Object?>).map(
      (key, value) => MapEntry(key as String, (value as num).toDouble()),
    );
    return PolicyWeights.fromMap(map);
  }

  @override
  bool operator ==(Object other) =>
      other is PlayerProfile &&
      other.name == name &&
      other.roundsObserved == roundsObserved &&
      other.averageTurnsToClose == averageTurnsToClose &&
      other.closingRiskBias == closingRiskBias &&
      other.gamesLogged == gamesLogged &&
      other.estimatedWeights == estimatedWeights;

  @override
  int get hashCode => Object.hash(
    name,
    roundsObserved,
    averageTurnsToClose,
    closingRiskBias,
    gamesLogged,
    estimatedWeights,
  );

  @override
  String toString() =>
      'PlayerProfile(name: $name, roundsObserved: $roundsObserved, '
      'averageTurnsToClose: $averageTurnsToClose, '
      'closingRiskBias: $closingRiskBias, gamesLogged: $gamesLogged, '
      'estimatedWeights: $estimatedWeights)';
}
