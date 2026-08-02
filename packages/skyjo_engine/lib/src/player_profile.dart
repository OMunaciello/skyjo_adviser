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

  const PlayerProfile({
    required this.name,
    this.roundsObserved = 0,
    this.averageTurnsToClose,
    this.closingRiskBias = 0.0,
  });

  /// A freshly created profile for a new opponent, with no observed data.
  factory PlayerProfile.newProfile(String name) => PlayerProfile(name: name);

  PlayerProfile copyWith({
    String? name,
    int? roundsObserved,
    double? averageTurnsToClose,
    bool clearAverageTurnsToClose = false,
    double? closingRiskBias,
  }) => PlayerProfile(
    name: name ?? this.name,
    roundsObserved: roundsObserved ?? this.roundsObserved,
    averageTurnsToClose: clearAverageTurnsToClose
        ? null
        : (averageTurnsToClose ?? this.averageTurnsToClose),
    closingRiskBias: closingRiskBias ?? this.closingRiskBias,
  );

  /// Plain-value serialization — only `String` / `int` / `double` / `null`.
  /// The UI layer decides how (and whether) to persist the result.
  Map<String, Object?> toJson() => {
    'name': name,
    'roundsObserved': roundsObserved,
    'averageTurnsToClose': averageTurnsToClose,
    'closingRiskBias': closingRiskBias,
  };

  /// Rebuilds from [toJson] output.
  ///
  /// Numeric fields accept `num` rather than requiring `double`/`int`
  /// exactly, since a round-trip through JSON text can turn a whole-number
  /// double into an `int` (`4.0` may decode as `4`) depending on the
  /// encoder.
  factory PlayerProfile.fromJson(Map<String, Object?> json) => PlayerProfile(
    name: json['name'] as String,
    roundsObserved: (json['roundsObserved'] as num?)?.toInt() ?? 0,
    averageTurnsToClose: (json['averageTurnsToClose'] as num?)?.toDouble(),
    closingRiskBias: (json['closingRiskBias'] as num?)?.toDouble() ?? 0.0,
  );

  @override
  bool operator ==(Object other) =>
      other is PlayerProfile &&
      other.name == name &&
      other.roundsObserved == roundsObserved &&
      other.averageTurnsToClose == averageTurnsToClose &&
      other.closingRiskBias == closingRiskBias;

  @override
  int get hashCode =>
      Object.hash(name, roundsObserved, averageTurnsToClose, closingRiskBias);

  @override
  String toString() =>
      'PlayerProfile(name: $name, roundsObserved: $roundsObserved, '
      'averageTurnsToClose: $averageTurnsToClose, '
      'closingRiskBias: $closingRiskBias)';
}
