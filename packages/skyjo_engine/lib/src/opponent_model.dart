/// Opponent modeling: estimating what an opponent's grid is probably
/// worth right now, and how many more turns they likely need to finish it.
///
/// Starts rule-based (this file). [PlayerProfile] exists so a
/// profile-calibrated estimator can replace [RuleBasedOpponentEstimator]
/// later, once real logged games exist to calibrate against — there is no
/// learning pipeline in this engine yet.
library;

import 'belief.dart';
import 'game_state.dart';
import 'player_profile.dart';
import 'score_distribution.dart';

/// Generic assumption for how many previously-hidden cells a player
/// resolves per turn, used whenever no profile data says otherwise.
///
/// 1.0: most turns reveal exactly one new cell (drawing or discarding into
/// a face-down cell). Occasionally a player instead swaps a known card
/// into an already-face-up cell, revealing nothing new — this constant is
/// a generic net average, not a claim about every single turn.
const double kDefaultPaceCellsPerTurn = 1.0;

/// How many cells a player has left to resolve after the opening deal.
///
/// [kInitialFaceUpCells] are already face-up before anyone takes a turn,
/// so this — not [kGridSize] — is the number of cells a full round's worth
/// of turns actually has to get through. Dividing by the wrong one is what
/// makes a profiled pace inconsistent with [kDefaultPaceCellsPerTurn].
const int kCellsToResolvePerRound = kGridSize - kInitialFaceUpCells;

/// A rule-based estimate of one player's hidden state at the current point
/// in the round.
class OpponentEstimate {
  final int playerIndex;

  /// Distribution over this player's current total grid score: known
  /// face-up cells plus the exact marginal over their still-hidden cells,
  /// drawn from the shared belief pool.
  ///
  /// This is pure card-counting math and does not depend on any
  /// [PlayerProfile] — card values are dealt randomly, not chosen by the
  /// player, so behavior can't inform them (see [BeliefState]'s own
  /// documentation of this reasoning).
  final ScoreDistribution scoreDistribution;

  /// Expected number of this player's further turns before their grid is
  /// fully resolved.
  ///
  /// 0 if they are already fully resolved. Otherwise their hidden-cell
  /// count divided by an assumed pace: [kDefaultPaceCellsPerTurn]
  /// generically, or a profile-derived pace when
  /// [PlayerProfile.averageTurnsToClose] is available. This is the one
  /// number a [PlayerProfile] currently changes, because pacing is
  /// behavioral rather than card-random.
  final double turnsUntilLikelyClose;

  const OpponentEstimate({
    required this.playerIndex,
    required this.scoreDistribution,
    required this.turnsUntilLikelyClose,
  });

  @override
  String toString() =>
      'OpponentEstimate(player $playerIndex: $scoreDistribution, '
      '~${turnsUntilLikelyClose.toStringAsFixed(1)} turns to close)';
}

/// Estimates a player's likely current score and pace toward finishing
/// their grid, from public information plus (optionally) what's known
/// about their behavior.
///
/// Kept behind an interface, like [RolloutPolicy], so a future
/// profile-calibrated estimator can replace [RuleBasedOpponentEstimator]
/// without the search needing to change — see CLAUDE.md's opponent-model
/// section. No such calibrated version exists yet.
abstract interface class OpponentEstimator {
  /// Estimates player [playerIndex]'s hidden state, given [state] and the
  /// [belief] derived from it. [profile] is that player's behavioral
  /// profile if one is on file, or `null` for a stranger / unprofiled
  /// player.
  OpponentEstimate estimate({
    required PublicGameState state,
    required BeliefState belief,
    required int playerIndex,
    PlayerProfile? profile,
  });
}

/// Convenience batch form of [OpponentEstimator.estimate].
extension OpponentEstimatorBatch on OpponentEstimator {
  /// Estimates every player at [state] except [selfIndex].
  ///
  /// Each returned estimate is an exact marginal computed independently.
  /// Because every hidden card is drawn without replacement from one
  /// shared pool, different players' actual scores are correlated (an
  /// unusually low draw for one player makes the pool slightly worse for
  /// everyone else) — that joint correlation is not modeled here; this
  /// only gives per-player marginals.
  List<OpponentEstimate> estimateOpponents({
    required PublicGameState state,
    required BeliefState belief,
    required int selfIndex,
    Map<int, PlayerProfile>? profiles,
  }) => [
    for (var p = 0; p < state.playerCount; p++)
      if (p != selfIndex)
        estimate(
          state: state,
          belief: belief,
          playerIndex: p,
          profile: profiles?[p],
        ),
  ];
}

/// The v1 opponent model: pure rule-based, using only public information
/// plus — for pacing only — a profile's observed average finishing speed.
class RuleBasedOpponentEstimator implements OpponentEstimator {
  const RuleBasedOpponentEstimator();

  @override
  OpponentEstimate estimate({
    required PublicGameState state,
    required BeliefState belief,
    required int playerIndex,
    PlayerProfile? profile,
  }) {
    final grid = state.grids[playerIndex];
    var knownTotal = 0;
    var hiddenCount = 0;
    for (final cell in grid.cells) {
      switch (cell) {
        case RevealedGridCell(:final value):
          knownTotal += value;
        case RemovedGridCell():
          // Removed columns score 0 — excluded entirely, matching
          // RoundSimulation.outcome()'s accounting.
          break;
        case HiddenGridCell():
          hiddenCount++;
      }
    }

    final scoreDistribution = ScoreDistribution.fromHiddenDraw(
      knownTotal: knownTotal,
      hiddenCount: hiddenCount,
      pool: belief.remainingCards,
    );

    return OpponentEstimate(
      playerIndex: playerIndex,
      scoreDistribution: scoreDistribution,
      turnsUntilLikelyClose: _turnsUntilClose(hiddenCount, profile),
    );
  }

  double _turnsUntilClose(int hiddenCount, PlayerProfile? profile) {
    if (hiddenCount == 0) return 0.0;
    return hiddenCount / _paceFor(profile);
  }

  /// Cells this player resolves per turn, on average.
  ///
  /// A profile's [PlayerProfile.averageTurnsToClose] counts the turns spent
  /// getting through [kCellsToResolvePerRound] cells, not all [kGridSize]
  /// of them — the opening deal hands over the first [kInitialFaceUpCells]
  /// for free. Dividing by [kGridSize] here would report a player who plays
  /// at exactly [kDefaultPaceCellsPerTurn] as faster than the generic
  /// default, and above the physical maximum of about one cell per turn.
  double _paceFor(PlayerProfile? profile) {
    if (profile == null || profile.roundsObserved == 0) {
      return kDefaultPaceCellsPerTurn;
    }
    final averageTurns = profile.averageTurnsToClose;
    if (averageTurns == null || averageTurns <= 0) {
      return kDefaultPaceCellsPerTurn;
    }
    return kCellsToResolvePerRound / averageTurns;
  }
}
