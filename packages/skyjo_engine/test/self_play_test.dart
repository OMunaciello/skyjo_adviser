import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

void main() {
  const policy = WeightedRolloutPolicy();

  group('SelfPlay.playRound', () {
    test('produces one score per player', () {
      final outcome = SelfPlay.playRound(
        policies: List.filled(3, policy),
        random: Random(1),
      );

      expect(outcome.scores.length, 3);
    });

    test('always reaches a genuine round end', () {
      // Every round must terminate with someone having gone out, rather
      // than bumping the turn cap.
      for (var seed = 0; seed < 25; seed++) {
        final outcome = SelfPlay.playRound(
          policies: List.filled(3, policy),
          random: Random(seed),
        );
        expect(outcome.closerIndex, isNotNull, reason: 'seed $seed');
      }
    });

    test('scores stay within the range a 12-card grid can produce', () {
      for (var seed = 0; seed < 25; seed++) {
        final outcome = SelfPlay.playRound(
          policies: List.filled(4, policy),
          random: Random(seed),
        );
        for (final score in outcome.scores) {
          // -24 is 12x(-2); 144 is 12x12, doubled to 288 by the penalty.
          expect(score, greaterThanOrEqualTo(-24));
          expect(score, lessThanOrEqualTo(288));
        }
      }
    });

    test('is deterministic for a fixed seed', () {
      final first = SelfPlay.playRound(
        policies: List.filled(2, policy),
        random: Random(77),
      );
      final second = SelfPlay.playRound(
        policies: List.filled(2, policy),
        random: Random(77),
      );

      expect(second.scores, first.scores);
      expect(second.closerIndex, first.closerIndex);
    });

    test('differentialFor is own score minus the best opponent', () {
      final outcome = SelfPlay.playRound(
        policies: List.filled(3, policy),
        random: Random(5),
      );

      final others = [
        for (var p = 0; p < 3; p++)
          if (p != 0) outcome.scoreFor(p),
      ];
      expect(
        outcome.differentialFor(0),
        outcome.scoreFor(0) - others.reduce(min),
      );
    });

    test('winners are exactly the players tied for lowest', () {
      final outcome = SelfPlay.playRound(
        policies: List.filled(3, policy),
        random: Random(9),
      );

      final lowest = outcome.scores.reduce(min);
      for (final winner in outcome.winners) {
        expect(outcome.scores[winner], lowest);
      }
    });
  });

  group('SelfPlay.playGame', () {
    test('runs until a player reaches the target score', () {
      final game = SelfPlay.playGame(
        policies: List.filled(3, policy),
        random: Random(3),
        targetScore: 100,
      );

      expect(game.finalScores.reduce(max), greaterThanOrEqualTo(100));
      expect(game.roundCount, greaterThan(1));
    });

    test('final scores are the sum of the round scores', () {
      final game = SelfPlay.playGame(
        policies: List.filled(2, policy),
        random: Random(4),
      );

      for (var p = 0; p < 2; p++) {
        final summed = game.rounds.fold(0, (a, r) => a + r.scoreFor(p));
        expect(game.finalScores[p], summed);
      }
    });

    test('a lower target ends the game sooner', () {
      final short = SelfPlay.playGame(
        policies: List.filled(2, policy),
        random: Random(6),
        targetScore: 20,
      );
      final long = SelfPlay.playGame(
        policies: List.filled(2, policy),
        random: Random(6),
        targetScore: 200,
      );

      expect(short.roundCount, lessThan(long.roundCount));
    });

    test('supports different policies per seat', () {
      // A deliberately terrible policy should lose badly to the tuned one,
      // which is what makes the calibration harness meaningful at all.
      const reckless = WeightedRolloutPolicy(
        PolicyWeights(swapGainThreshold: -100.0, hiddenCellWeight: 0.0),
      );

      var sensibleWins = 0;
      for (var seed = 0; seed < 30; seed++) {
        final game = SelfPlay.playGame(
          policies: const [policy, reckless],
          random: Random(seed),
        );
        if (game.winners.contains(0)) sensibleWins++;
      }

      expect(sensibleWins, greaterThan(20));
    });
  });

  group('RoundSimulation', () {
    test('rejects a policy list that does not match the player count', () {
      expect(
        () => RoundSimulation(
          gridValues: [List.filled(kGridSize, 0), List.filled(kGridSize, 0)],
          revealed: [
            List.filled(kGridSize, false),
            List.filled(kGridSize, false),
          ],
          removed: [
            List.filled(kGridSize, false),
            List.filled(kGridSize, false),
          ],
          drawPile: const [1, 2, 3],
          discardPile: const [4],
          policies: const [policy],
          meanUnknownCard: 5.0,
          random: Random(1),
        ),
        throwsArgumentError,
      );
    });

    test('applies the closer doubling penalty', () {
      // Player 0 is already fully face-up and holds 12 points; player 1
      // holds 0. The closer is not strictly lowest, so 12 becomes 24.
      final simulation = RoundSimulation(
        gridValues: [
          [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
          List.filled(kGridSize, 0),
        ],
        revealed: [
          List.filled(kGridSize, true),
          List.filled(kGridSize, true),
        ],
        removed: [
          List.filled(kGridSize, false),
          List.filled(kGridSize, false),
        ],
        drawPile: const [5, 5, 5],
        discardPile: const [4],
        policies: List.filled(2, policy),
        meanUnknownCard: 5.0,
        random: Random(1),
      );

      final outcome = simulation.outcome();

      expect(outcome.closerIndex, 0);
      expect(outcome.scoreFor(0), 24);
      expect(outcome.scoreFor(1), 0);
    });

    test('does not double a closer who finishes strictly lowest', () {
      final simulation = RoundSimulation(
        gridValues: [
          List.filled(kGridSize, 0),
          [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
        ],
        revealed: [
          List.filled(kGridSize, true),
          List.filled(kGridSize, true),
        ],
        removed: [
          List.filled(kGridSize, false),
          List.filled(kGridSize, false),
        ],
        drawPile: const [5, 5, 5],
        discardPile: const [4],
        policies: List.filled(2, policy),
        meanUnknownCard: 5.0,
        random: Random(1),
      );

      final outcome = simulation.outcome();

      expect(outcome.closerIndex, 0);
      expect(outcome.scoreFor(0), 0);
      expect(outcome.scoreFor(1), 12);
    });
  });
}
