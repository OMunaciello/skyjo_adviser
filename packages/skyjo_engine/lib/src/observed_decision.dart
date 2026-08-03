import 'action.dart';
import 'game_state.dart';

/// One decision a real player was seen making: the position that was in
/// front of them, and what they actually did with it.
///
/// This is the unit of a decision log — the raw material a per-player
/// [PolicyWeights] fit is estimated from. Recording these at the table is
/// the app's job and doesn't exist yet; the engine can already generate
/// them from self-play (`SelfPlay.playRound`'s recorder), which is how the
/// fitting routine is tested against a known answer.
///
/// [state] is a full [PublicGameState] rather than just the acting player's
/// grid, because reproducing their choice needs the whole table: the
/// discard top they turned down, and the belief pool that says what a
/// face-down cell is worth.
class ObservedDecision {
  /// The table as it stood when the decision was made, with
  /// [PublicGameState.currentPlayerIndex] naming the player who made it and
  /// [PublicGameState.drawnCard] set only at a post-draw decision point.
  final PublicGameState state;

  /// What that player did.
  final AdvisorAction action;

  const ObservedDecision({required this.state, required this.action});

  /// The player who made this decision.
  int get playerIndex => state.currentPlayerIndex;

  /// Whether this decision says anything about how the player chooses.
  ///
  /// Drawing from the deck with an empty discard pile is the one recordable
  /// non-choice: there was nothing else to do, so it is evidence about the
  /// pile, not about the player. Fitting counts only informative decisions,
  /// so forced moves can't inflate the agreement rate.
  bool get isInformative => switch (action) {
    DrawFromDeck() => state.discardPileTop != null,
    _ => true,
  };

  @override
  String toString() => 'ObservedDecision(player $playerIndex: $action)';
}

/// Notified of each decision a policy makes while a round is played out.
///
/// Used to capture synthetic decision logs from self-play; see
/// `RoundSimulation.onDecision`.
typedef DecisionRecorder = void Function(ObservedDecision decision);
