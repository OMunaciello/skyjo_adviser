import 'dart:io';
import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';

/// Head-to-head self-play comparison of two [PolicyWeights] configurations.
///
/// Black-box parameter comparison — no learning, no dependencies. Add a
/// variant to [variants] below and run it against another one.
///
///   dart run bin/compare_policies.dart --list
///   dart run bin/compare_policies.dart --a=baseline --b=column-happy
///   dart run bin/compare_policies.dart --a=baseline --b=picky --games=2000
///   dart run bin/compare_policies.dart --round-robin --games=400
///
/// Options:
///   --a, --b        variant names (default: baseline vs the next variant)
///   --games         games per matchup (default 500)
///   --players       seats per game (default 2)
///   --target        game-ending score (default 100)
///   --seed          RNG seed, for reproducible batches (default 12345)
///   --list          print the variants and exit
///   --round-robin   run every variant against every other
///
/// Seating is rotated between games so neither configuration keeps the
/// turn-order advantage.
const Map<String, PolicyWeights> variants = {
  // The shipped configuration.
  'baseline': PolicyWeights.defaults,

  // Risk-neutral hidden cells — what the defaults were before calibration.
  // Kept as the control any future tuning should still have to beat.
  'neutral-hidden': PolicyWeights.neutral,

  // Treat face-down cells as worse than average: swap into them eagerly.
  'pessimistic-hidden': PolicyWeights(hiddenCellWeight: 1.35),

  // Treat face-down cells as better than average: hoard them, fix known
  // bad cells instead.
  'optimistic-hidden': PolicyWeights(hiddenCellWeight: 0.75),

  // Chase three-in-a-column much harder than its face value.
  'column-happy': PolicyWeights(
    columnCompletionWeight: 1.8,
    columnProgressWeight: 0.9,
  ),

  // Ignore columns entirely — the control for whether they matter at all.
  'column-blind': PolicyWeights(
    columnCompletionWeight: 0,
    columnProgressWeight: 0,
  ),

  // Demand a real gain before swapping; flip cards otherwise.
  'picky': PolicyWeights(swapGainThreshold: 2.5),

  // Rush to close the round once the grid is mostly resolved.
  'closer': PolicyWeights(closeRoundUrgency: 3.0),

  // The two leading single-factor winners together, as a 2x2 factorial
  // against 'neutral-hidden' (neither), 'optimistic-hidden' (one) and
  // 'picky' (the other). Measured result: the effects do NOT compound —
  // both make the policy less swap-happy, and stacking them over-corrects,
  // so this loses to 'optimistic-hidden' alone about 55% to 45%.
  'combined': PolicyWeights(hiddenCellWeight: 0.75, swapGainThreshold: 2.5),

  // A sweep either side of 'optimistic-hidden' (0.75), to tell an interior
  // optimum from a point part-way down a slope. If play keeps improving as
  // this approaches 0, the weight is papering over a modelling error rather
  // than being tuned.
  // ('baseline' is the 0.65 point of this sweep.)
  'hidden-0.00': PolicyWeights(hiddenCellWeight: 0.00),
  'hidden-0.25': PolicyWeights(hiddenCellWeight: 0.25),
  'hidden-0.50': PolicyWeights(hiddenCellWeight: 0.50),
  'hidden-0.85': PolicyWeights(hiddenCellWeight: 0.85),
};

void main(List<String> arguments) {
  final Map<String, String> options;
  try {
    options = _parseArgs(arguments);
  } on FormatException catch (error) {
    stderr.writeln('Error: ${error.message}');
    exitCode = 64;
    return;
  }

  if (options.containsKey('help')) {
    print(_usage);
    return;
  }

  if (options.containsKey('list')) {
    print('Available variants:');
    for (final entry in variants.entries) {
      print('  ${entry.key.padRight(20)} ${_describe(entry.value)}');
    }
    return;
  }

  final games = _intOption(options, 'games', 500);
  final players = _intOption(options, 'players', 2);
  final target = _intOption(options, 'target', 100);
  final seed = _intOption(options, 'seed', 12345);

  if (players < 2) {
    stderr.writeln('Error: --players must be at least 2.');
    exitCode = 64;
    return;
  }

  print('games=$games players=$players target=$target seed=$seed');

  if (options.containsKey('round-robin')) {
    _runRoundRobin(
      games: games,
      players: players,
      target: target,
      seed: seed,
    );
    return;
  }

  final names = variants.keys.toList();
  final nameA = options['a'] ?? names.first;
  final nameB = options['b'] ?? names[1 % names.length];

  for (final name in [nameA, nameB]) {
    if (!variants.containsKey(name)) {
      stderr.writeln(
        'Error: unknown variant "$name". Try --list for the available ones.',
      );
      exitCode = 64;
      return;
    }
  }

  final result = _runMatchup(
    nameA: nameA,
    nameB: nameB,
    games: games,
    players: players,
    target: target,
    seed: seed,
  );
  print('');
  _printMatchup(result);
}

// ---------------------------------------------------------------------------
// Batch runner
// ---------------------------------------------------------------------------

/// Aggregated results for one configuration across a batch.
class _Tally {
  final String name;
  double wins = 0;
  int gamesSeated = 0;
  int finalScoreTotal = 0;
  int roundScoreTotal = 0;
  int roundsPlayed = 0;

  /// Per-game final scores, kept for the standard error.
  final List<int> finalScores = [];

  _Tally(this.name);

  double get winRate => gamesSeated == 0 ? 0 : wins / gamesSeated;

  double get meanFinalScore =>
      gamesSeated == 0 ? 0 : finalScoreTotal / gamesSeated;

  double get meanRoundScore =>
      roundsPlayed == 0 ? 0 : roundScoreTotal / roundsPlayed;

  /// 95% confidence half-width on the win rate (normal approximation).
  double get winRateMargin {
    if (gamesSeated == 0) return 0;
    final p = winRate;
    return 1.96 * sqrt(p * (1 - p) / gamesSeated);
  }

  /// 95% confidence half-width on the mean final score.
  double get finalScoreMargin {
    if (finalScores.length < 2) return 0;
    final mean = meanFinalScore;
    var sumSquares = 0.0;
    for (final score in finalScores) {
      final delta = score - mean;
      sumSquares += delta * delta;
    }
    final sd = sqrt(sumSquares / (finalScores.length - 1));
    return 1.96 * sd / sqrt(finalScores.length);
  }
}

class _Matchup {
  final _Tally a;
  final _Tally b;
  final int games;
  final int players;

  _Matchup(this.a, this.b, this.games, this.players);
}

_Matchup _runMatchup({
  required String nameA,
  required String nameB,
  required int games,
  required int players,
  required int target,
  required int seed,
}) {
  final policyA = WeightedRolloutPolicy(variants[nameA]!);
  final policyB = WeightedRolloutPolicy(variants[nameB]!);
  final tallyA = _Tally(nameA);
  final tallyB = _Tally(nameB);
  final random = Random(seed);

  for (var game = 0; game < games; game++) {
    // Rotate seating so neither config keeps the turn-order advantage.
    final isA = [
      for (var seat = 0; seat < players; seat++) (seat + game) % 2 == 0,
    ];
    final policies = [
      for (var seat = 0; seat < players; seat++)
        isA[seat] ? policyA : policyB,
    ];

    final outcome = SelfPlay.playGame(
      policies: policies,
      random: random,
      targetScore: target,
    );

    final winners = outcome.winners;
    // A tie splits the win, so the two rates always sum to 1.
    final share = 1.0 / winners.length;

    for (var seat = 0; seat < players; seat++) {
      final tally = isA[seat] ? tallyA : tallyB;
      tally.gamesSeated++;
      tally.finalScoreTotal += outcome.finalScores[seat];
      tally.finalScores.add(outcome.finalScores[seat]);
      tally.roundsPlayed += outcome.roundCount;
      for (final round in outcome.rounds) {
        tally.roundScoreTotal += round.scoreFor(seat);
      }
      if (winners.contains(seat)) tally.wins += share;
    }
  }

  return _Matchup(tallyA, tallyB, games, players);
}

void _runRoundRobin({
  required int games,
  required int players,
  required int target,
  required int seed,
}) {
  final names = variants.keys.toList();
  final results = <String, double>{};

  for (var i = 0; i < names.length; i++) {
    for (var j = i + 1; j < names.length; j++) {
      final matchup = _runMatchup(
        nameA: names[i],
        nameB: names[j],
        games: games,
        players: players,
        target: target,
        seed: seed,
      );
      print('');
      _printMatchup(matchup);
      results[names[i]] = (results[names[i]] ?? 0) + matchup.a.winRate;
      results[names[j]] = (results[names[j]] ?? 0) + matchup.b.winRate;
    }
  }

  final ranked = results.entries.toList()
    ..sort((x, y) => y.value.compareTo(x.value));
  final opponents = names.length - 1;

  print('');
  print('=== round-robin standings (mean win rate across matchups) ===');
  for (final entry in ranked) {
    final mean = entry.value / opponents;
    print('  ${entry.key.padRight(20)} ${_pct(mean)}');
  }
}

// ---------------------------------------------------------------------------
// Reporting
// ---------------------------------------------------------------------------

void _printMatchup(_Matchup matchup) {
  print('=== ${matchup.a.name}  vs  ${matchup.b.name} ===');
  print(
    '  ${'variant'.padRight(20)} ${'win rate'.padLeft(18)} '
    '${'final score'.padLeft(18)} ${'pts/round'.padLeft(11)}',
  );
  for (final tally in [matchup.a, matchup.b]) {
    print(
      '  ${tally.name.padRight(20)} '
      '${'${_pct(tally.winRate)} ±${_pct(tally.winRateMargin)}'.padLeft(18)} '
      '${'${tally.meanFinalScore.toStringAsFixed(1)} ±${tally.finalScoreMargin.toStringAsFixed(1)}'.padLeft(18)} '
      '${tally.meanRoundScore.toStringAsFixed(2).padLeft(11)}',
    );
  }

  // Win rate is per seat, so the break-even point is 1/players — the two
  // rates only sum to 100% in a two-player game.
  final chance = 1.0 / matchup.players;
  if (matchup.players > 2) {
    print('  (per-seat rates; even play would be ${_pct(chance)} each)');
  }

  final gap = matchup.a.winRate - matchup.b.winRate;
  final margin = matchup.a.winRateMargin + matchup.b.winRateMargin;
  final verdict = gap.abs() > margin
      ? (gap > 0
            ? '${matchup.a.name} is ahead'
            : '${matchup.b.name} is ahead')
      : 'no significant difference at this sample size';
  print('  → $verdict (gap ${_pct(gap.abs())}, noise ±${_pct(margin)})');
}

String _pct(double value) => '${(value * 100).toStringAsFixed(1)}%';

String _describe(PolicyWeights weights) {
  final defaults = PolicyWeights.defaults.toMap();
  final changed = [
    for (final entry in weights.toMap().entries)
      if (entry.value != defaults[entry.key]) '${entry.key}=${entry.value}',
  ];
  return changed.isEmpty ? '(defaults)' : changed.join(' ');
}

// ---------------------------------------------------------------------------
// Minimal argument parsing (no package dependency by design)
// ---------------------------------------------------------------------------

const String _usage = '''
Compare two Skyjo rollout-policy weight configurations by self-play.

Usage: dart run bin/compare_policies.dart [options]

  --a=NAME         first variant (default: the first in the variants map)
  --b=NAME         second variant
  --games=N        games per matchup (default 500)
  --players=N      seats per game (default 2)
  --target=N       game-ending score (default 100)
  --seed=N         RNG seed (default 12345)
  --list           list available variants and exit
  --round-robin    run every variant against every other
  --help           show this message
''';

Map<String, String> _parseArgs(List<String> arguments) {
  final options = <String, String>{};
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    if (!argument.startsWith('--')) {
      throw FormatException('unexpected argument "$argument"');
    }
    final body = argument.substring(2);
    final equals = body.indexOf('=');
    if (equals >= 0) {
      options[body.substring(0, equals)] = body.substring(equals + 1);
      continue;
    }
    // Support "--games 500" as well as "--games=500".
    final next = i + 1 < arguments.length ? arguments[i + 1] : null;
    if (next != null && !next.startsWith('--')) {
      options[body] = next;
      i++;
    } else {
      options[body] = '';
    }
  }
  return options;
}

int _intOption(Map<String, String> options, String name, int fallback) {
  final raw = options[name];
  if (raw == null || raw.isEmpty) return fallback;
  final parsed = int.tryParse(raw);
  if (parsed == null) {
    throw FormatException('--$name expects an integer, got "$raw"');
  }
  return parsed;
}
