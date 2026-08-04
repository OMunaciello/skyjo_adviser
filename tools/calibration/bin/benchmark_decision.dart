import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';

/// Latency benchmark for [DecisionEngine] on a representative mid-round
/// position.
///
/// Run with:
///   dart run bin/benchmark_decision.dart
/// Prefer an AOT build for numbers representative of the shipped app:
///   dart compile exe bin/benchmark_decision.dart -o build/bench && ./build/bench
void main(List<String> arguments) {
  final scenarios = {
    'post-draw (card in hand, 19 candidate actions)': _midRound(drawnCard: 3),
    'pre-draw (deck vs discard, 13 candidate actions)': _midRound(
      drawnCard: null,
    ),
  };

  for (final entry in scenarios.entries) {
    final state = entry.value;
    final actionCount = DecisionEngine(
      samples: 1,
      random: Random(0),
    ).candidateActions(state).length;

    print('');
    print('=== ${entry.key} ===');
    print('players: ${state.playerCount}, candidate actions: $actionCount');

    // Warm up the JIT so the first timed run isn't measuring compilation.
    DecisionEngine(samples: 50, random: Random(0)).decide(state);

    // The three SearchQuality budgets the app ships.
    for (final samples in [800, 1600, 3200]) {
      final engine = DecisionEngine(samples: samples, random: Random(42));

      final stopwatch = Stopwatch()..start();
      final decision = engine.decide(state);
      stopwatch.stop();

      final rollouts = samples * actionCount;
      final micros = stopwatch.elapsedMicroseconds;
      print(
        'N=$samples: ${(micros / 1000).toStringAsFixed(1)} ms '
        '($rollouts rollouts, '
        '${(micros / rollouts).toStringAsFixed(1)} us/rollout)',
      );
      print('  best: ${decision.best}');
    }

    final detail = DecisionEngine(samples: 1000, random: Random(42))
        .decide(state);
    print('  top 5 actions:');
    for (final evaluation in detail.evaluations.take(5)) {
      print('    $evaluation');
    }
    print('  worst: ${detail.evaluations.last}');
  }
}

/// Three players, roughly a third of each grid face-up, a few discards.
PublicGameState _midRound({required int? drawnCard}) => PublicGameState(
  grids: [
    _grid([9, null, null, 4, null, 12, null, null, -1, null, null, 7]),
    _grid([null, 5, null, null, 8, null, 2, null, null, 11, null, 0]),
    _grid([1, null, 6, null, null, null, 10, null, null, 3, null, null]),
  ],
  discardPile: const [8, 12, 5, 6],
  drawnCard: drawnCard,
  currentPlayerIndex: 0,
);

PlayerGrid _grid(List<int?> spec) => PlayerGrid(
  cells: [
    for (final value in spec)
      if (value == null) const HiddenGridCell() else RevealedGridCell(value),
  ],
);
