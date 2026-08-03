/// Estimating one player's [PolicyWeights] from a log of what they actually
/// did.
///
/// The fit is behavioral, not optimal-play: it asks which weights make
/// [WeightedRolloutPolicy] reproduce this person's recorded choices, so a
/// player who hoards face-down cells or refuses marginal swaps gets weights
/// that say so. Nothing here judges whether those choices were any good.
///
/// The objective is plain disagreement — the fraction of logged decisions a
/// candidate configuration would have played differently — minimized with
/// the shared black-box [CoordinateSearch]. A likelihood model would give
/// smoother gradients, but it would need a choice model (a softmax
/// temperature over action scores) that nothing in the engine has, and the
/// policy this is fitting is deterministic anyway.
///
/// Individual fits are noisy from small logs by construction; shrink the
/// result toward the population average with `blendPolicyWeights` before
/// using it for anything.
library;

import 'dart:math';

import 'action.dart';
import 'belief.dart';
import 'game_state.dart';
import 'observed_decision.dart';
import 'policy_weights.dart';
import 'rollout_policy.dart';
import 'weight_search.dart';

/// How often a candidate configuration reproduces a decision log.
class DecisionAgreement {
  /// Informative decisions scored — forced moves are excluded, so this can
  /// be smaller than the log passed in (see
  /// [ObservedDecision.isInformative]).
  final int decisions;

  /// How many of those the candidate would have played the same way.
  final int agreements;

  const DecisionAgreement({required this.decisions, required this.agreements});

  /// Fraction reproduced, in 0..1. 0 for an empty log.
  double get agreementRate => decisions == 0 ? 0 : agreements / decisions;

  /// Fraction played differently — what the fit minimizes. 0 for an empty
  /// log, so an empty log leaves the search with nothing to improve rather
  /// than an undefined objective.
  double get disagreementRate => decisions == 0 ? 0 : 1 - agreementRate;

  @override
  String toString() =>
      'DecisionAgreement($agreements/$decisions, '
      '${(agreementRate * 100).toStringAsFixed(1)}%)';
}

/// A fitted result: the weights, and how well they explain the log.
class PolicyWeightsFit {
  /// The best configuration found.
  final PolicyWeights weights;

  /// [weights]'s agreement with the log.
  final DecisionAgreement agreement;

  /// Where the search started, and how well *that* explained the log.
  /// Together these say whether fitting bought anything over the default
  /// configuration.
  final PolicyWeights start;
  final DecisionAgreement startAgreement;

  /// Objective evaluations spent — each one replays the whole log.
  final int evaluations;

  /// Whether the search reached a local optimum rather than running out of
  /// passes. See [WeightSearchResult.converged].
  final bool converged;

  const PolicyWeightsFit({
    required this.weights,
    required this.agreement,
    required this.start,
    required this.startAgreement,
    required this.evaluations,
    required this.converged,
  });

  @override
  String toString() =>
      'PolicyWeightsFit($agreement, was $startAgreement, '
      '$evaluations evals: $weights)';
}

/// Fits a [PolicyWeights] configuration to a log of observed decisions.
///
/// Two caveats worth understanding before reading anything into a fit:
///
/// * **Not everything is identifiable.** A weight only moves the objective
///   when a logged decision actually turned on it —
///   [PolicyWeights.closeRoundUrgency] does nothing until someone is near
///   going out, and [PolicyWeights.discardTakeMargin] only shows up in
///   pre-draw decisions. Fit the whole set from a short log and the rest
///   sit wherever they started. Pass `parameters` to fit only what the log
///   can speak to.
/// * **Agreement is not accuracy.** Real players are inconsistent, so
///   perfect agreement means the log was small or the player unusually
///   mechanical, not that the fit is right.
class PolicyWeightsFitter {
  /// The black-box search used to explore the weight space — the same one
  /// the offline calibration harness uses, pointed at a different
  /// objective.
  final CoordinateSearch search;

  /// Seed for the [Random] handed to the policy.
  ///
  /// [WeightedRolloutPolicy] only draws on it to pick which face-down cell
  /// to flip, which agreement scoring deliberately ignores, so this changes
  /// nothing for the shipped policy. It exists so the objective stays
  /// reproducible for a policy that does use randomness — the search treats
  /// a jittery objective as real improvement.
  final int seed;

  const PolicyWeightsFitter({
    this.search = const CoordinateSearch(),
    this.seed = 0,
  });

  /// Scores how well [weights] reproduces [log].
  ///
  /// Throws an [ArgumentError] if an entry is internally inconsistent — an
  /// action that doesn't belong at that decision point, or one targeting a
  /// cell it can't legally target.
  static DecisionAgreement agreementOf(
    PolicyWeights weights,
    Iterable<ObservedDecision> log, {
    int seed = 0,
  }) =>
      _agreementOf(WeightedRolloutPolicy(weights), _prepare(log), Random(seed));

  /// Estimates the weights that best explain [log].
  ///
  /// [parameters] restricts the fit to the named weights (as in
  /// [PolicyWeights.toMap]), leaving the others at their [start] value —
  /// see the class comment on identifiability. [start] is where the search
  /// begins; the population average is the sensible choice once one exists,
  /// and [PolicyWeights.defaults] otherwise.
  ///
  /// An empty (or entirely uninformative) log yields [start] unchanged
  /// rather than an error: no evidence means no reason to move, and the
  /// caller can see `agreement.decisions == 0` and decline to store the
  /// result.
  ///
  /// Throws an [ArgumentError] on an inconsistent log entry, as
  /// [agreementOf] does.
  PolicyWeightsFit fit({
    required Iterable<ObservedDecision> log,
    PolicyWeights start = PolicyWeights.defaults,
    Iterable<String>? parameters,
  }) {
    // Prepared once and reused across every candidate: the belief state
    // behind each position doesn't depend on the weights being tried, and
    // rebuilding it per evaluation would dominate the fit's cost.
    final prepared = _prepare(log);
    final startAgreement = _agreementOf(
      WeightedRolloutPolicy(start),
      prepared,
      Random(seed),
    );

    if (prepared.isEmpty) {
      return PolicyWeightsFit(
        weights: start,
        agreement: startAgreement,
        start: start,
        startAgreement: startAgreement,
        evaluations: 0,
        converged: true,
      );
    }

    final result = search.minimize(
      start: start,
      parameters: parameters,
      objective: (candidate) => _agreementOf(
        WeightedRolloutPolicy(candidate),
        prepared,
        Random(seed),
      ).disagreementRate,
    );

    return PolicyWeightsFit(
      weights: result.weights,
      agreement: _agreementOf(
        WeightedRolloutPolicy(result.weights),
        prepared,
        Random(seed),
      ),
      start: start,
      startAgreement: startAgreement,
      evaluations: result.evaluations,
      converged: result.converged,
    );
  }
}

// ---------------------------------------------------------------------------
// Scoring
// ---------------------------------------------------------------------------

DecisionAgreement _agreementOf(
  RolloutPolicy policy,
  List<_PreparedDecision> prepared,
  Random random,
) {
  var agreements = 0;
  for (final decision in prepared) {
    if (decision.agreesWith(policy, random)) agreements++;
  }
  return DecisionAgreement(decisions: prepared.length, agreements: agreements);
}

/// One logged decision reduced to exactly what replaying it needs: the
/// acting player's grid as the policy sees it, the card that was on offer,
/// and what they did.
class _PreparedDecision {
  final RolloutPlayerView view;
  final AdvisorAction action;

  /// The discard top at a pre-draw decision, or the card in hand at a
  /// post-draw one — whichever this decision was about.
  final int card;

  const _PreparedDecision({
    required this.view,
    required this.action,
    required this.card,
  });

  /// Whether [policy] would have made this same choice.
  ///
  /// Which face-down cell a reveal targets is not compared: the policy
  /// picks one at random (no public information distinguishes them), so
  /// demanding the same index would score pure noise and would cap
  /// achievable agreement at roughly one over the number of face-down
  /// cells. Everything the weights actually control — take the discard or
  /// not, swap or reveal, and which cell a *swap* lands on — is compared
  /// exactly.
  bool agreesWith(RolloutPolicy policy, Random random) {
    switch (action) {
      case DrawFromDeck():
        return !policy.shouldTakeDiscard(view, card, random);
      case TakeDiscardAndSwap(:final cellIndex):
        if (!policy.shouldTakeDiscard(view, card, random)) return false;
        final move = policy.choosePlacement(view, card, random, mustSwap: true);
        return move is RolloutSwap && move.cellIndex == cellIndex;
      case SwapDrawnCard(:final cellIndex):
        final move = policy.choosePlacement(
          view,
          card,
          random,
          mustSwap: false,
        );
        return move is RolloutSwap && move.cellIndex == cellIndex;
      case DiscardDrawnAndReveal():
        final move = policy.choosePlacement(
          view,
          card,
          random,
          mustSwap: false,
        );
        return move is RolloutDiscardAndReveal;
    }
  }
}

List<_PreparedDecision> _prepare(Iterable<ObservedDecision> log) => [
  for (final decision in log)
    if (decision.isInformative) _prepareOne(decision),
];

_PreparedDecision _prepareOne(ObservedDecision decision) {
  final state = decision.state;
  final action = decision.action;
  final grid = state.grids[state.currentPlayerIndex];

  int cellOf(int cellIndex) {
    if (cellIndex < 0 || cellIndex >= grid.cells.length) {
      throw ArgumentError.value(
        cellIndex,
        'action',
        "is outside the acting player's ${grid.cells.length}-cell grid in "
            '$decision',
      );
    }
    if (grid.cells[cellIndex] is RemovedGridCell) {
      throw ArgumentError.value(
        cellIndex,
        'action',
        'was removed by the three-in-a-column rule and cannot be played in '
            '$decision',
      );
    }
    return cellIndex;
  }

  final int card;
  switch (action) {
    case DrawFromDeck():
    case TakeDiscardAndSwap():
      if (state.drawnCard != null) {
        throw ArgumentError.value(
          decision,
          'log',
          'is a pre-draw action recorded with a card already in hand; record '
              'the state as it was before the draw',
        );
      }
      final top = state.discardPileTop;
      if (top == null) {
        // Only reachable for TakeDiscardAndSwap: isInformative already
        // dropped a DrawFromDeck with an empty pile.
        throw ArgumentError.value(
          decision,
          'log',
          'takes the discard top, but the recorded discard pile is empty',
        );
      }
      card = top;
      if (action case TakeDiscardAndSwap(:final cellIndex)) cellOf(cellIndex);
    case SwapDrawnCard(:final cellIndex):
      card = _requireDrawnCard(decision);
      cellOf(cellIndex);
    case DiscardDrawnAndReveal(:final cellIndex):
      card = _requireDrawnCard(decision);
      if (grid.cells[cellOf(cellIndex)] is! HiddenGridCell) {
        throw ArgumentError.value(
          cellIndex,
          'action',
          'is not face-down, so it cannot be the cell revealed in $decision',
        );
      }
  }

  return _PreparedDecision(view: _viewOf(state), action: action, card: card);
}

int _requireDrawnCard(ObservedDecision decision) {
  final card = decision.state.drawnCard;
  if (card == null) {
    throw ArgumentError.value(
      decision,
      'log',
      'is a post-draw action, but the recorded state has no drawnCard',
    );
  }
  return card;
}

/// The acting player's grid, as their policy would have seen it.
///
/// Face-down cells get a placeholder value: [RolloutPlayerView] only hands
/// out values for face-up cells, precisely so a policy can't peek, and a
/// logged position doesn't know them anyway.
RolloutPlayerView _viewOf(PublicGameState state) {
  final cells = state.grids[state.currentPlayerIndex].cells;
  final values = <int>[];
  final revealed = <bool>[];
  final removed = <bool>[];
  for (final cell in cells) {
    switch (cell) {
      case HiddenGridCell():
        values.add(0);
        revealed.add(false);
        removed.add(false);
      case RevealedGridCell(:final value):
        values.add(value);
        revealed.add(true);
        removed.add(false);
      case RemovedGridCell(:final value):
        values.add(value);
        revealed.add(true);
        removed.add(true);
    }
  }
  return RolloutPlayerView(
    values,
    revealed,
    removed,
    // Recomputed from the belief state at this position rather than carried
    // over from the start of the round: this is the number a player's
    // choice is best explained against, and it matches what DecisionEngine
    // feeds its own rollouts.
    meanUnknownCard: BeliefState.fromPublicGameState(
      state,
    ).remainingCards.meanValue,
  );
}
