import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

/// Builds a 12-cell grid from a compact spec: an int means face-up with
/// that value, `null` means face-down, and the special marker
/// [removedMarker] (wrapped) means removed-by-column-rule.
PlayerGrid gridOf(List<Object?> spec) {
  assert(spec.length == kGridSize);
  return PlayerGrid(
    cells: [
      for (final entry in spec)
        switch (entry) {
          null => const HiddenGridCell(),
          RemovedSpec(:final value) => RemovedGridCell(value),
          int value => RevealedGridCell(value),
          _ => throw ArgumentError('bad grid spec entry: $entry'),
        },
    ],
  );
}

class RemovedSpec {
  final int value;
  const RemovedSpec(this.value);
}

RemovedSpec removed(int value) => RemovedSpec(value);

void main() {
  const estimator = RuleBasedOpponentEstimator();

  group('RuleBasedOpponentEstimator.estimate', () {
    test('a fully resolved grid has a certain score and zero turns left', () {
      final state = PublicGameState(
        grids: [
          gridOf([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]),
          PlayerGrid.allHidden(),
        ],
      );
      final belief = BeliefState.fromPublicGameState(state);

      final result = estimator.estimate(
        state: state,
        belief: belief,
        playerIndex: 0,
      );

      expect(result.playerIndex, 0);
      expect(result.scoreDistribution.probabilityOf(78), 1.0);
      expect(result.turnsUntilLikelyClose, 0.0);
    });

    test('removed cells score 0 and are excluded from the hidden count', () {
      // Column 0 (cells 0,4,8) removed as three 9s; rest face-down.
      final state = PublicGameState(
        grids: [
          gridOf([
            removed(9), 1, null, null, //
            removed(9), null, null, null, //
            removed(9), null, null, null,
          ]),
          PlayerGrid.allHidden(),
        ],
      );
      final belief = BeliefState.fromPublicGameState(state);

      final result = estimator.estimate(
        state: state,
        belief: belief,
        playerIndex: 0,
      );

      // knownTotal = 1 (the lone revealed cell); the three removed 9s
      // contribute nothing to score. 8 cells remain hidden (12 - 3 removed
      // - 1 revealed).
      final expected = ScoreDistribution.fromHiddenDraw(
        knownTotal: 1,
        hiddenCount: 8,
        pool: belief.remainingCards,
      );
      expect(result.scoreDistribution.mean, closeTo(expected.mean, 1e-9));
      expect(result.turnsUntilLikelyClose, 8.0);
    });

    test('score distribution sums to 1 for a partially hidden grid', () {
      final state = PublicGameState(
        grids: [
          gridOf([9, null, null, 4, null, 12, null, null, -1, null, null, 7]),
          PlayerGrid.allHidden(),
          PlayerGrid.allHidden(),
        ],
      );
      final belief = BeliefState.fromPublicGameState(state);

      final result = estimator.estimate(
        state: state,
        belief: belief,
        playerIndex: 0,
      );

      expect(result.scoreDistribution.totalProbability, closeTo(1.0, 1e-6));
    });

    test('matches ScoreDistribution.fromHiddenDraw directly', () {
      final state = PublicGameState(
        grids: [
          gridOf([9, null, null, 4, null, 12, null, null, -1, null, null, 7]),
          PlayerGrid.allHidden(),
        ],
      );
      final belief = BeliefState.fromPublicGameState(state);

      final result = estimator.estimate(
        state: state,
        belief: belief,
        playerIndex: 0,
      );

      // Known total: 9 + 4 + 12 + -1 + 7 = 31. 7 hidden cells.
      final expected = ScoreDistribution.fromHiddenDraw(
        knownTotal: 31,
        hiddenCount: 7,
        pool: belief.remainingCards,
      );

      expect(
        result.scoreDistribution.mean,
        closeTo(expected.mean, 1e-9),
      );
      for (final score in expected.supportedScores) {
        expect(
          result.scoreDistribution.probabilityOf(score),
          closeTo(expected.probabilityOf(score), 1e-9),
        );
      }
    });

    group('turnsUntilLikelyClose pacing', () {
      test('uses the generic default pace with no profile', () {
        final state = PublicGameState(
          grids: [
            gridOf([1, 2, 3, null, null, null, null, null, null, null, null, null]),
            PlayerGrid.allHidden(),
          ],
        );
        final belief = BeliefState.fromPublicGameState(state);

        final result = estimator.estimate(
          state: state,
          belief: belief,
          playerIndex: 0,
        );

        // 9 hidden cells / 1.0 cell-per-turn default.
        expect(result.turnsUntilLikelyClose, 9.0);
      });

      test('a profile with no rounds observed is ignored', () {
        final state = PublicGameState(
          grids: [
            gridOf([1, 2, 3, null, null, null, null, null, null, null, null, null]),
            PlayerGrid.allHidden(),
          ],
        );
        final belief = BeliefState.fromPublicGameState(state);
        // Data present but roundsObserved is 0 -- must not be trusted.
        const suspectProfile = PlayerProfile(
          name: 'Untrustworthy',
          roundsObserved: 0,
          averageTurnsToClose: 3.0,
        );

        final result = estimator.estimate(
          state: state,
          belief: belief,
          playerIndex: 0,
          profile: suspectProfile,
        );

        expect(result.turnsUntilLikelyClose, 9.0);
      });

      test('a calibrated profile changes the pace', () {
        final state = PublicGameState(
          grids: [
            gridOf([1, 2, 3, 4, null, null, null, null, null, null, null, null]),
            PlayerGrid.allHidden(),
          ],
        );
        final belief = BeliefState.fromPublicGameState(state);
        // Gets through the 10 cells left after the deal in 6 of their own
        // turns on average => pace of 10/6 cells per turn.
        const fastProfile = PlayerProfile(
          name: 'Fast',
          roundsObserved: 20,
          averageTurnsToClose: 6.0,
        );

        final result = estimator.estimate(
          state: state,
          belief: belief,
          playerIndex: 0,
          profile: fastProfile,
        );

        // 8 hidden cells / (10/6) cells-per-turn = 4.8.
        expect(result.turnsUntilLikelyClose, closeTo(4.8, 1e-9));
      });

      test('a profile at exactly the generic pace matches no profile', () {
        // The scale of averageTurnsToClose has to line up with
        // kDefaultPaceCellsPerTurn: a player who resolves one cell per turn
        // takes kCellsToResolvePerRound turns, and must then be estimated
        // exactly as an unprofiled player would be.
        final state = PublicGameState(
          grids: [
            gridOf([1, 2, 3, null, null, null, null, null, null, null, null, null]),
            PlayerGrid.allHidden(),
          ],
        );
        final belief = BeliefState.fromPublicGameState(state);
        final genericProfile = PlayerProfile(
          name: 'Average',
          roundsObserved: 20,
          averageTurnsToClose: kCellsToResolvePerRound / kDefaultPaceCellsPerTurn,
        );

        final unprofiled = estimator.estimate(
          state: state,
          belief: belief,
          playerIndex: 0,
        );
        final profiled = estimator.estimate(
          state: state,
          belief: belief,
          playerIndex: 0,
          profile: genericProfile,
        );

        expect(
          profiled.turnsUntilLikelyClose,
          closeTo(unprofiled.turnsUntilLikelyClose, 1e-9),
        );
      });

      test('a nonpositive averageTurnsToClose falls back to the default', () {
        final state = PublicGameState(
          grids: [
            gridOf([1, 2, 3, null, null, null, null, null, null, null, null, null]),
            PlayerGrid.allHidden(),
          ],
        );
        final belief = BeliefState.fromPublicGameState(state);
        const badProfile = PlayerProfile(
          name: 'Bad Data',
          roundsObserved: 5,
          averageTurnsToClose: 0.0,
        );

        final result = estimator.estimate(
          state: state,
          belief: belief,
          playerIndex: 0,
          profile: badProfile,
        );

        expect(result.turnsUntilLikelyClose, 9.0);
      });
    });
  });

  group('estimateOpponents', () {
    test('excludes selfIndex and covers every other player', () {
      final state = PublicGameState(
        grids: [
          PlayerGrid.allHidden(),
          PlayerGrid.allHidden(),
          PlayerGrid.allHidden(),
        ],
      );
      final belief = BeliefState.fromPublicGameState(state);

      final results = estimator.estimateOpponents(
        state: state,
        belief: belief,
        selfIndex: 1,
      );

      expect(results.map((r) => r.playerIndex).toList(), [0, 2]);
    });

    test('applies the profile for each player from the map', () {
      final state = PublicGameState(
        grids: [
          gridOf([1, 2, 3, null, null, null, null, null, null, null, null, null]),
          gridOf([1, 2, 3, null, null, null, null, null, null, null, null, null]),
        ],
      );
      final belief = BeliefState.fromPublicGameState(state);
      const fastProfile = PlayerProfile(
        name: 'Fast',
        roundsObserved: 20,
        averageTurnsToClose: 6.0,
      );

      final results = estimator.estimateOpponents(
        state: state,
        belief: belief,
        selfIndex: -1, // no self among these players
        profiles: {1: fastProfile},
      );

      // Player 0 has no profile entry -> generic pace.
      expect(results[0].turnsUntilLikelyClose, 9.0);
      // Player 1 has the fast profile -> 9 hidden / (10/6) cells-per-turn.
      expect(results[1].turnsUntilLikelyClose, closeTo(5.4, 1e-9));
    });
  });
}
