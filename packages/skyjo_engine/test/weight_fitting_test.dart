import 'dart:math';

import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

/// Plays [games] two-handed games in which both seats use [truth], and
/// returns seat 0's decisions.
///
/// This is the stand-in for a real decision log: no games against real
/// opponents have been logged yet, and a synthetic log is the only kind
/// with a known right answer to check a fit against.
List<ObservedDecision> syntheticLog(
  PolicyWeights truth, {
  int games = 3,
  int seed = 7,
}) {
  final log = <ObservedDecision>[];
  final random = Random(seed);
  for (var game = 0; game < games; game++) {
    SelfPlay.playGame(
      policies: [WeightedRolloutPolicy(truth), WeightedRolloutPolicy(truth)],
      random: random,
      onDecision: (decision) {
        if (decision.playerIndex == 0) log.add(decision);
      },
    );
  }
  return log;
}

/// 12 cells, all face-down except the given index → value pairs.
PlayerGrid gridWith(Map<int, int> faceUp) => PlayerGrid(
  cells: [
    for (var i = 0; i < kGridSize; i++)
      if (faceUp.containsKey(i))
        RevealedGridCell(faceUp[i]!)
      else
        const HiddenGridCell(),
  ],
);

PublicGameState stateWith({
  required Map<int, int> faceUp,
  List<int> discardPile = const [4],
  int? drawnCard,
}) => PublicGameState(
  grids: [gridWith(faceUp), PlayerGrid.allHidden()],
  discardPile: discardPile,
  drawnCard: drawnCard,
);

void main() {
  group('decision recording', () {
    test('self-play reports both decision points of a drawn turn', () {
      final log = syntheticLog(PolicyWeights.defaults, games: 1);

      expect(log, isNotEmpty);
      // Every entry is seat 0's, and pre-draw entries never carry a card in
      // hand while post-draw ones always do.
      for (final decision in log) {
        expect(decision.playerIndex, 0);
        switch (decision.action) {
          case DrawFromDeck():
          case TakeDiscardAndSwap():
            expect(decision.state.drawnCard, isNull);
          case SwapDrawnCard():
          case DiscardDrawnAndReveal():
            expect(decision.state.drawnCard, isNotNull);
        }
      }
      // A drawn turn logs the draw and then the placement, so both kinds
      // of post-draw action have to show up in a whole game.
      expect(log.any((d) => d.action is DrawFromDeck), isTrue);
      expect(log.any((d) => d.action is DiscardDrawnAndReveal), isTrue);
      expect(log.any((d) => d.action is SwapDrawnCard), isTrue);
    });

    test('every recorded position is consistent with the deck', () {
      // The recorder snapshots mid-turn, which is exactly where an
      // off-by-one (counting the drawn card in the pile as well as in hand,
      // say) would show up as an impossible position.
      for (final decision in syntheticLog(PolicyWeights.defaults, games: 1)) {
        expect(
          () => BeliefState.fromPublicGameState(decision.state),
          returnsNormally,
        );
      }
    });

    test('the search does not record: applyAction is not an observation', () {
      final recorded = <ObservedDecision>[];
      final simulation = RoundSimulation(
        gridValues: [
          [for (var i = 0; i < kGridSize; i++) i],
          [for (var i = 0; i < kGridSize; i++) i],
        ],
        revealed: [
          List<bool>.filled(kGridSize, false),
          List<bool>.filled(kGridSize, false),
        ],
        removed: [
          List<bool>.filled(kGridSize, false),
          List<bool>.filled(kGridSize, false),
        ],
        drawPile: const [3, 4, 5, 6],
        discardPile: const [7],
        policies: List.filled(2, const WeightedRolloutPolicy()),
        meanUnknownCard: 5.0,
        random: Random(1),
        onDecision: recorded.add,
      );

      simulation.applyAction(const DrawFromDeck());

      expect(recorded, isEmpty);
    });
  });

  group('agreement scoring', () {
    test('the weights that generated a log explain nearly all of it', () {
      const truth = PolicyWeights(
        hiddenCellWeight: 1.25,
        swapGainThreshold: 3.0,
      );

      final agreement = PolicyWeightsFitter.agreementOf(
        truth,
        syntheticLog(truth),
      );

      // Not 100%: the rollout policy holds one mean-unknown-card estimate
      // fixed for a whole round, while scoring recomputes it from the
      // belief state at each position — the number a real logged decision
      // has to be judged against. The gap is the handful of marginal
      // choices that turn on it.
      expect(agreement.agreementRate, greaterThan(0.97));
      expect(agreement.decisions, greaterThan(100));
    });

    test('a clearly different configuration explains much less of it', () {
      const truth = PolicyWeights(
        hiddenCellWeight: 1.25,
        swapGainThreshold: 3.0,
      );
      final log = syntheticLog(truth);

      expect(
        PolicyWeightsFitter.agreementOf(
          PolicyWeights.defaults,
          log,
        ).agreementRate,
        lessThan(
          PolicyWeightsFitter.agreementOf(truth, log).agreementRate - 0.1,
        ),
      );
    });

    test('which face-down cell was flipped is not compared', () {
      // The policy picks the cell to reveal at random, so demanding the
      // same index would score noise. Two logs identical but for that
      // choice must therefore score the same.
      final state = stateWith(faceUp: {0: 1, 1: 2}, drawnCard: 11);
      final agreements = [
        for (final cell in [5, 9])
          PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
            ObservedDecision(state: state, action: DiscardDrawnAndReveal(cell)),
          ]).agreementRate,
      ];

      expect(agreements.first, 1.0);
      expect(agreements.last, agreements.first);
    });

    test('which cell a swap landed on is compared', () {
      final state = stateWith(faceUp: {0: 12, 1: 2}, drawnCard: 0);

      // Swapping the 0 onto the 12 is what the default policy does; onto
      // the 2 is not.
      expect(
        PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          ObservedDecision(state: state, action: const SwapDrawnCard(0)),
        ]).agreementRate,
        1.0,
      );
      expect(
        PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          ObservedDecision(state: state, action: const SwapDrawnCard(1)),
        ]).agreementRate,
        0.0,
      );
    });

    test('a forced draw is not counted at all', () {
      final forced = ObservedDecision(
        state: stateWith(faceUp: {0: 5}, discardPile: const []),
        action: const DrawFromDeck(),
      );

      expect(forced.isInformative, isFalse);
      expect(
        PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          forced,
        ]).decisions,
        0,
      );
    });

    test('an empty log scores nothing rather than dividing by zero', () {
      final agreement = PolicyWeightsFitter.agreementOf(
        PolicyWeights.defaults,
        const [],
      );

      expect(agreement.decisions, 0);
      expect(agreement.agreementRate, 0);
      expect(agreement.disagreementRate, 0);
    });
  });

  group('inconsistent log entries', () {
    test('rejects a post-draw action with no card in hand', () {
      expect(
        () => PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          ObservedDecision(
            state: stateWith(faceUp: {0: 5}),
            action: const SwapDrawnCard(0),
          ),
        ]),
        throwsArgumentError,
      );
    });

    test('rejects a pre-draw action with a card already in hand', () {
      expect(
        () => PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          ObservedDecision(
            state: stateWith(faceUp: {0: 5}, drawnCard: 3),
            action: const DrawFromDeck(),
          ),
        ]),
        throwsArgumentError,
      );
    });

    test('rejects taking the discard from an empty pile', () {
      expect(
        () => PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          ObservedDecision(
            state: stateWith(faceUp: {0: 5}, discardPile: const []),
            action: const TakeDiscardAndSwap(0),
          ),
        ]),
        throwsArgumentError,
      );
    });

    test('rejects revealing a cell that is already face-up', () {
      expect(
        () => PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          ObservedDecision(
            state: stateWith(faceUp: {0: 5}, drawnCard: 3),
            action: const DiscardDrawnAndReveal(0),
          ),
        ]),
        throwsArgumentError,
      );
    });

    test('rejects a cell outside the grid', () {
      expect(
        () => PolicyWeightsFitter.agreementOf(PolicyWeights.defaults, [
          ObservedDecision(
            state: stateWith(faceUp: {0: 5}, drawnCard: 3),
            action: const SwapDrawnCard(kGridSize),
          ),
        ]),
        throwsArgumentError,
      );
    });
  });

  group('fitting', () {
    // Recovery is checked on the two weights a whole-round log actually
    // pins down. hiddenCellWeight sets what a face-down cell is worth, and
    // swapGainThreshold sets the swap-or-reveal bar; both are in play on
    // nearly every turn. The other four are not comparably identifiable —
    // closeRoundUrgency does nothing until someone is near going out — so
    // fitting them from this much evidence would be measuring noise.
    const identifiable = ['hiddenCellWeight', 'swapGainThreshold'];

    /// Ground truths spanning cautious to reckless, either side of the
    /// shipped defaults, so recovery isn't being checked at one point.
    const truths = [
      PolicyWeights(hiddenCellWeight: 0.3),
      PolicyWeights(hiddenCellWeight: 1.25, swapGainThreshold: 3.0),
      PolicyWeights(hiddenCellWeight: 1.5, swapGainThreshold: 5.0),
      PolicyWeights(hiddenCellWeight: 0.5, swapGainThreshold: -2.0),
    ];

    for (final truth in truths) {
      for (final seed in [7, 99, 1234]) {
        test('recovers hidden=${truth.hiddenCellWeight} '
            'threshold=${truth.swapGainThreshold} (seed $seed)', () {
          final log = syntheticLog(truth, seed: seed);

          final fit = const PolicyWeightsFitter().fit(
            log: log,
            parameters: identifiable,
          );

          expect(
            fit.weights.hiddenCellWeight,
            closeTo(truth.hiddenCellWeight, 0.25),
          );
          expect(
            fit.weights.swapGainThreshold,
            closeTo(truth.swapGainThreshold, 1.0),
          );
          // And it explains the log about as well as the truth does —
          // sometimes better, since the fit can absorb the mean-unknown
          // approximation that the truth cannot.
          expect(
            fit.agreement.agreementRate,
            greaterThan(
              PolicyWeightsFitter.agreementOf(truth, log).agreementRate - 0.03,
            ),
          );
        });
      }
    }

    test('improves on the configuration it started from', () {
      const truth = PolicyWeights(
        hiddenCellWeight: 1.5,
        swapGainThreshold: 5.0,
      );

      final fit = const PolicyWeightsFitter().fit(
        log: syntheticLog(truth),
        parameters: identifiable,
      );

      expect(fit.start, PolicyWeights.defaults);
      expect(
        fit.agreement.agreementRate,
        greaterThan(fit.startAgreement.agreementRate),
      );
      expect(fit.converged, isTrue);
      expect(fit.evaluations, greaterThan(0));
    });

    test('leaves weights outside the fit exactly where they started', () {
      const start = PolicyWeights(closeRoundUrgency: 2.5);

      final fit = const PolicyWeightsFitter().fit(
        log: syntheticLog(const PolicyWeights(hiddenCellWeight: 1.5)),
        start: start,
        parameters: const ['hiddenCellWeight'],
      );

      expect(fit.weights.closeRoundUrgency, 2.5);
      expect(fit.weights.swapGainThreshold, start.swapGainThreshold);
    });

    test('a log with no evidence in it leaves the start alone', () {
      final fit = const PolicyWeightsFitter().fit(
        log: [
          ObservedDecision(
            state: stateWith(faceUp: {0: 5}, discardPile: const []),
            action: const DrawFromDeck(),
          ),
        ],
        start: PolicyWeights.neutral,
      );

      expect(fit.weights, PolicyWeights.neutral);
      expect(fit.agreement.decisions, 0);
      expect(fit.evaluations, 0);
    });

    test('is reproducible', () {
      final log = syntheticLog(const PolicyWeights(hiddenCellWeight: 1.4));

      PolicyWeights run() => const PolicyWeightsFitter()
          .fit(log: log, parameters: identifiable)
          .weights;

      expect(run(), run());
    });

    test('a fitted profile feeds straight into the population blend', () {
      // The end-to-end shape this groundwork exists for: fit a player, keep
      // the weights and the evidence count on their profile, then let the
      // population prior decide how much of the fit to believe.
      const truth = PolicyWeights(
        hiddenCellWeight: 1.5,
        swapGainThreshold: 5.0,
      );
      final fit = const PolicyWeightsFitter().fit(
        log: syntheticLog(truth),
        parameters: identifiable,
      );

      final sam = PlayerProfile.newProfile(
        'Sam',
      ).copyWith(gamesLogged: 3, estimatedWeights: fit.weights);
      // Somebody else, logged far more heavily and playing nothing like
      // Sam, so the pool is a real prior rather than a copy of the fit.
      final pooled = PopulationPolicyWeights.fromProfiles([
        sam,
        PlayerProfile(
          name: 'Robin',
          gamesLogged: 40,
          estimatedWeights: PolicyWeights.neutral,
        ),
      ]);

      expect(pooled.profileCount, 2);

      // Three logged games against a prior worth ten: Sam's own fit shows
      // through, but most of the way back toward the pool.
      final blended = pooled.blendedFor(sam);
      expect(
        blended.hiddenCellWeight,
        inExclusiveRange(
          pooled.mean.hiddenCellWeight,
          fit.weights.hiddenCellWeight,
        ),
      );
      expect(
        (blended.hiddenCellWeight - pooled.mean.hiddenCellWeight).abs(),
        lessThan(
          (blended.hiddenCellWeight - fit.weights.hiddenCellWeight).abs(),
        ),
      );
    });
  });
}
