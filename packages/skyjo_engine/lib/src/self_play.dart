import 'dart:math';

import 'deck.dart';
import 'game_state.dart';
import 'observed_decision.dart';
import 'rollout_policy.dart';
import 'round_simulation.dart';

/// Result of a full game played to the target score.
class GameOutcome {
  /// Cumulative totals per player at the end of the game. Lowest wins.
  final List<int> finalScores;

  /// Every round's scores, in order.
  final List<RoundOutcome> rounds;

  const GameOutcome({required this.finalScores, required this.rounds});

  int get roundCount => rounds.length;

  /// Indices of every player tied for the lowest total.
  List<int> get winners {
    final lowest = finalScores.reduce(min);
    return [
      for (var p = 0; p < finalScores.length; p++)
        if (finalScores[p] == lowest) p,
    ];
  }
}

/// Headless self-play, for offline heuristic tuning.
///
/// This exists to support the black-box parameter comparison in
/// `tools/calibration` — it is *not* a digital opponent for the app, which
/// is explicitly out of scope. Nothing in the Flutter app should depend on
/// it.
class SelfPlay {
  const SelfPlay._();

  /// Deals and plays one round, returning the final scores.
  ///
  /// Pass [onDecision] to capture every choice the policies make as an
  /// [ObservedDecision] — a synthetic decision log, standing in for logged
  /// real games until those exist. Since the weights behind each seat are
  /// known here, a log captured this way is the only place a weight fit can
  /// be checked against a ground truth.
  static RoundOutcome playRound({
    required List<RolloutPolicy> policies,
    required Random random,
    int maxTurns = 400,
    DecisionRecorder? onDecision,
  }) {
    final deal = _deal(policies.length, random);
    final simulation = RoundSimulation(
      gridValues: deal.gridValues,
      revealed: deal.revealed,
      removed: deal.removed,
      drawPile: deal.drawPile,
      discardPile: deal.discardPile,
      policies: policies,
      meanUnknownCard: deal.meanUnknownCard,
      random: random,
      startPlayer: deal.startPlayer,
      onDecision: onDecision,
    );
    simulation.playOut(maxTurns: maxTurns);
    return simulation.outcome();
  }

  /// Plays rounds until some player reaches [targetScore], the standard
  /// Skyjo end condition. Lowest cumulative total wins.
  ///
  /// [maxRounds] guards against a policy pair that somehow never accumulates
  /// points; hitting it ends the game where it stands.
  ///
  /// [onDecision] records every choice made across every round of the game,
  /// as in [playRound].
  static GameOutcome playGame({
    required List<RolloutPolicy> policies,
    required Random random,
    int targetScore = 100,
    int maxRounds = 60,
    DecisionRecorder? onDecision,
  }) {
    final totals = List<int>.filled(policies.length, 0);
    final rounds = <RoundOutcome>[];

    while (rounds.length < maxRounds) {
      final round = playRound(
        policies: policies,
        random: random,
        onDecision: onDecision,
      );
      rounds.add(round);
      for (var p = 0; p < totals.length; p++) {
        totals[p] += round.scoreFor(p);
      }
      if (totals.reduce(max) >= targetScore) break;
    }

    return GameOutcome(finalScores: totals, rounds: rounds);
  }

  /// Shuffles a full deck, deals [kGridSize] face-down cards each, flips two
  /// per player, and turns one card up as the discard pile.
  static _Deal _deal(int playerCount, Random random) {
    final deck = [
      for (final entry in kReferenceDeckComposition.entries)
        for (var i = 0; i < entry.value; i++) entry.key,
    ]..shuffle(random);

    var cursor = 0;
    final gridValues = <List<int>>[];
    for (var p = 0; p < playerCount; p++) {
      gridValues.add(deck.sublist(cursor, cursor + kGridSize));
      cursor += kGridSize;
    }

    final revealed = [
      for (var p = 0; p < playerCount; p++) List<bool>.filled(kGridSize, false),
    ];
    final removed = [
      for (var p = 0; p < playerCount; p++) List<bool>.filled(kGridSize, false),
    ];

    // Each player flips two cells. Which two is a real decision in the
    // physical game, but it's made blind, so picking at random loses
    // nothing here.
    for (var p = 0; p < playerCount; p++) {
      final cells = [for (var i = 0; i < kGridSize; i++) i]..shuffle(random);
      revealed[p][cells[0]] = true;
      revealed[p][cells[1]] = true;
    }

    final discardPile = <int>[deck[cursor++]];
    final drawPile = deck.sublist(cursor);

    // Official rule: the player whose two face-up cards total highest goes
    // first; ties break to the lowest seat.
    var startPlayer = 0;
    var bestTotal = -1000;
    for (var p = 0; p < playerCount; p++) {
      var total = 0;
      for (var i = 0; i < kGridSize; i++) {
        if (revealed[p][i]) total += gridValues[p][i];
      }
      if (total > bestTotal) {
        bestTotal = total;
        startPlayer = p;
      }
    }

    return _Deal(
      gridValues: gridValues,
      revealed: revealed,
      removed: removed,
      drawPile: drawPile,
      discardPile: discardPile,
      startPlayer: startPlayer,
      meanUnknownCard: _meanUnknown(gridValues, revealed, discardPile),
    );
  }

  /// Mean of everything not yet publicly known at the deal — the same
  /// quantity the search derives from its belief state.
  static double _meanUnknown(
    List<List<int>> gridValues,
    List<List<bool>> revealed,
    List<int> discardPile,
  ) {
    final seen = <int, int>{};
    void note(int value) => seen[value] = (seen[value] ?? 0) + 1;
    for (var p = 0; p < gridValues.length; p++) {
      for (var i = 0; i < kGridSize; i++) {
        if (revealed[p][i]) note(gridValues[p][i]);
      }
    }
    discardPile.forEach(note);

    var sum = 0;
    var count = 0;
    for (final entry in kReferenceDeckComposition.entries) {
      final left = entry.value - (seen[entry.key] ?? 0);
      sum += entry.key * left;
      count += left;
    }
    return count == 0 ? 0 : sum / count;
  }
}

class _Deal {
  final List<List<int>> gridValues;
  final List<List<bool>> revealed;
  final List<List<bool>> removed;
  final List<int> drawPile;
  final List<int> discardPile;
  final int startPlayer;
  final double meanUnknownCard;

  _Deal({
    required this.gridValues,
    required this.revealed,
    required this.removed,
    required this.drawPile,
    required this.discardPile,
    required this.startPlayer,
    required this.meanUnknownCard,
  });
}
