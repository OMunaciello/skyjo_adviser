import 'dart:math';

import 'belief.dart';
import 'determinization.dart';
import 'game_state.dart';
import 'rollout_policy.dart';
import 'round_simulation.dart';

/// A candidate set of cells to turn face up during the deal.
class OpeningFlip {
  /// Cells to turn face up, in ascending order.
  final List<int> cellIndices;

  OpeningFlip(Iterable<int> cellIndices)
    : cellIndices = List.unmodifiable(cellIndices.toList()..sort());

  /// The distinct columns the flipped cells sit in.
  Set<int> get columns => {for (final i in cellIndices) i % kGridColumns};

  /// Whether every flipped cell shares a single column.
  bool get isSingleColumn => columns.length == 1;

  @override
  bool operator ==(Object other) {
    if (other is! OpeningFlip) return false;
    if (other.cellIndices.length != cellIndices.length) return false;
    for (var i = 0; i < cellIndices.length; i++) {
      if (other.cellIndices[i] != cellIndices[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(cellIndices);

  @override
  String toString() => 'OpeningFlip($cellIndices)';
}

/// How many more cells [grid] has to turn face up before the round starts.
///
/// Counts a cell removed by the three-in-a-column rule as already resolved,
/// so this never asks for a flip that has no face-down cell to make.
int openingFlipsRemaining(PlayerGrid grid) {
  var faceUp = 0;
  for (final cell in grid.cells) {
    if (cell is! HiddenGridCell) faceUp++;
  }
  final remaining = kInitialFaceUpCells - faceUp;
  return remaining < 0 ? 0 : remaining;
}

/// The seat that starts the round: the player whose cards turned face up
/// during the deal total the most.
///
/// Returns `null` while any grid still has fewer than [kInitialFaceUpCells]
/// cards face up — the totals are not comparable until everyone has flipped,
/// and guessing from a partial deal would name the wrong starter.
///
/// Sums every face-up card, which during the deal is exactly the two each
/// player turned over. Ties are broken by the highest single face-up card
/// and then by seat order; the rulebook leaves a tie to the table rather
/// than settling it, so that part is this engine's convention, chosen only
/// to make the answer deterministic. Callers that know better should just
/// set [PublicGameState.currentPlayerIndex] by hand.
int? openingStartPlayer(List<PlayerGrid> grids) {
  final scores = <_OpeningScore>[];
  for (final grid in grids) {
    final faceUp = [
      for (final cell in grid.cells)
        if (cell is RevealedGridCell) cell.value,
    ];
    if (faceUp.length < kInitialFaceUpCells) return null;
    scores.add(_scoreOf(faceUp));
  }
  return _highestOpeningScore(scores);
}

/// What the search concluded about one candidate opening flip.
class OpeningFlipEvaluation {
  final OpeningFlip flip;

  /// Mean end-of-round score for the advised player. Lower is better.
  final double expectedOwnScore;

  /// Mean of (own score − best opponent score). Lower is better; negative
  /// means winning the round on average. This is what flips are ranked by.
  final double expectedScoreDifferential;

  /// Standard error of [expectedScoreDifferential].
  ///
  /// Worth reading here in a way it isn't for a mid-round move: opening
  /// flips differ by a fraction of a point, so the spread between candidates
  /// can easily be smaller than the noise in either of them.
  final double differentialStandardError;

  /// Fraction of sampled deals in which this flip left the advised player
  /// with the highest face-up total, and so first to move.
  ///
  /// Informative rather than a lever: every face-down cell holds the same
  /// distribution before it is turned over, so no choice of *which* cells to
  /// flip shifts this — expect the candidates to agree to within noise.
  final double startProbability;

  /// Number of sampled deals this average is over.
  final int samples;

  const OpeningFlipEvaluation({
    required this.flip,
    required this.expectedOwnScore,
    required this.expectedScoreDifferential,
    required this.differentialStandardError,
    required this.startProbability,
    required this.samples,
  });

  @override
  String toString() =>
      '$flip → differential ${expectedScoreDifferential.toStringAsFixed(2)} '
      '± ${differentialStandardError.toStringAsFixed(2)}, '
      'own ${expectedOwnScore.toStringAsFixed(2)}, '
      'starts ${(startProbability * 100).toStringAsFixed(0)}% (n=$samples)';
}

/// The engine's recommendation for the deal.
class OpeningFlipDecision {
  /// Every candidate flip, best first.
  final List<OpeningFlipEvaluation> evaluations;

  /// How much worse the runner-up was than [best], averaged over the same
  /// sampled deals so the comparison is paired. `null` when there was only
  /// one candidate to begin with.
  final double? margin;

  /// Standard error of [margin].
  final double? marginStandardError;

  const OpeningFlipDecision({
    required this.evaluations,
    required this.margin,
    required this.marginStandardError,
  });

  OpeningFlipEvaluation get best => evaluations.first;

  OpeningFlip get bestFlip => best.flip;

  /// Whether [best] beat the runner-up by more than two standard errors.
  ///
  /// False means the sample could not separate the candidates — not that
  /// they are provably equal, but that this search found no evidence either
  /// is better, and you may as well flip whichever you like.
  bool get isConclusive {
    final value = margin;
    final error = marginStandardError;
    if (value == null || error == null) return false;
    return value > 2 * error;
  }
}

/// Advice for the cards each player turns face up before the round starts.
///
/// This is a different search from `DecisionEngine.decide`, for two reasons.
///
/// Before anything is revealed, every face-down cell carries exactly the
/// same posterior, so no choice of cells can influence *which values* you
/// turn up — and therefore none can influence whether the highest-total rule
/// hands you the start of the round. What is left is the geometry: columns
/// are the only structure the rules attach to a grid, since three equal
/// face-up cards in one column leave it. So the 66 ways to pick two cells
/// out of twelve collapse to two genuinely different openings — both cards
/// in one column, or one card in each of two columns — and that is what
/// [candidateFlips] enumerates.
///
/// The second difference is that the round has not started yet, so the
/// rollout has to model the deal itself: the opponents flip too, one card is
/// turned up to start the discard pile, and who moves first falls out of the
/// resulting totals instead of being given.
///
/// The effect being measured is small, so [OpeningFlipDecision.isConclusive]
/// reports whether the sample was large enough to separate the candidates at
/// all. Treat a false there as "either is fine", not as a failure.
class OpeningFlipAdvisor {
  final RolloutPolicy policy;

  /// Number of determinized deals per candidate flip.
  ///
  /// Higher than the mid-round default on purpose. There are only ever a
  /// couple of candidates instead of a couple of dozen, so a deep sample
  /// costs less here than a shallow one does mid-round, and the differences
  /// being resolved are far smaller.
  final int samples;

  final Random _random;

  /// Hard cap on simulated turns per rollout, so a pathological policy or
  /// state can't spin forever.
  static const int _maxTurnsPerRollout = 400;

  OpeningFlipAdvisor({
    this.policy = const WeightedRolloutPolicy(),
    this.samples = 1200,
    Random? random,
  }) : _random = random ?? Random() {
    if (samples < 1) {
      throw ArgumentError.value(samples, 'samples', 'must be at least 1');
    }
  }

  /// The distinct opening flips available to [state]'s current player.
  ///
  /// Deduplicated up to the symmetries of a grid: rows carry no meaning in
  /// the rules, columns are interchangeable with one another, and face-down
  /// cells within a column are interchangeable. Two candidate sets that
  /// leave the grid looking the same under those symmetries would play out
  /// identically in distribution, so only one representative of each is
  /// kept.
  ///
  /// Empty once the player has turned up their [kInitialFaceUpCells] cards.
  /// A partly-flipped grid is handled too — with one card already face up
  /// the choice is whether to join its column or open a second one — so
  /// this works for tables that flip one card at a time.
  List<OpeningFlip> candidateFlips(PublicGameState state) {
    final grid = state.grids[state.currentPlayerIndex];
    _requireFullGrid(grid, state.currentPlayerIndex);

    final remaining = openingFlipsRemaining(grid);
    if (remaining == 0) return const [];

    final hidden = [
      for (var i = 0; i < grid.cells.length; i++)
        if (grid.cells[i] is HiddenGridCell) i,
    ];

    final seen = <String>{};
    final flips = <OpeningFlip>[];
    for (final combination in _combinations(hidden, remaining)) {
      if (seen.add(_symmetryKey(grid, combination))) {
        flips.add(OpeningFlip(combination));
      }
    }
    return flips;
  }

  /// Evaluates every candidate opening flip and ranks them.
  ///
  /// Throws an [ArgumentError] if the grids aren't full [kGridSize] grids,
  /// and a [StateError] if the advised player has already turned up their
  /// opening cards — at that point the deal is over and the question is a
  /// move, not a flip.
  OpeningFlipDecision advise(PublicGameState state) {
    for (var p = 0; p < state.grids.length; p++) {
      _requireFullGrid(state.grids[p], p);
    }

    final me = state.currentPlayerIndex;
    final flips = candidateFlips(state);
    if (flips.isEmpty) {
      throw StateError(
        'Player $me already has $kInitialFaceUpCells cards face up, so the '
        'deal is over for them. Ask DecisionEngine for a move instead.',
      );
    }

    final belief = BeliefState.fromPublicGameState(state);
    final meanUnknown = belief.remainingCards.meanValue;
    final pool = belief.remainingCards.toFlatList();
    final hiddenCells = hiddenCellRefs(state);
    final policies = List.filled(state.playerCount, policy);
    // Constant across every deal and candidate: nothing can have been
    // removed from a grid before the round starts.
    final removed = [
      for (final grid in state.grids)
        [for (final cell in grid.cells) cell is RemovedGridCell],
    ];

    final ownTotals = List<double>.filled(flips.length, 0);
    final startCounts = List<int>.filled(flips.length, 0);
    final differentials = [
      for (var f = 0; f < flips.length; f++) List<double>.filled(samples, 0),
    ];

    for (var s = 0; s < samples; s++) {
      final world = sampleDeterminizedWorld(
        state: state,
        pool: pool,
        hiddenCells: hiddenCells,
        random: _random,
      );

      // The face-up mask this deal starts from: whatever has been entered
      // already, plus the cells the opponents turn over. Theirs are picked
      // uniformly, which is as good as any other rule — the world was
      // sampled without reference to it, so every one of their face-down
      // cells holds an exchangeable card.
      final revealed = [
        for (final grid in state.grids)
          [for (final cell in grid.cells) cell is! HiddenGridCell],
      ];
      for (var p = 0; p < state.playerCount; p++) {
        if (p == me) continue;
        for (final cell in _sampleFlips(state.grids[p], _random)) {
          revealed[p][cell] = true;
        }
      }

      // One card is turned up to start the discard pile. Split it off the
      // pile once per deal rather than once per candidate: it is the same
      // card whichever cells we flip, and every candidate has to see it.
      var drawPile = world.drawPile;
      var discardPile = state.discardPile;
      if (discardPile.isEmpty && drawPile.isNotEmpty) {
        discardPile = [drawPile.first];
        drawPile = drawPile.sublist(1);
      }

      // One seed for the whole deal, so the policies' own randomness is
      // paired across candidates too.
      final dealSeed = _random.nextInt(1 << 30);

      for (var f = 0; f < flips.length; f++) {
        // RoundSimulation copies the mask it is given, so the candidate's
        // cells can be flipped in place and put back afterwards instead of
        // rebuilding the whole mask per candidate.
        for (final cell in flips[f].cellIndices) {
          revealed[me][cell] = true;
        }
        final startPlayer = _startPlayerOf(world.gridValues, revealed);
        final simulation = RoundSimulation(
          gridValues: world.gridValues,
          revealed: revealed,
          removed: removed,
          drawPile: drawPile,
          discardPile: discardPile,
          policies: policies,
          meanUnknownCard: meanUnknown,
          random: Random(dealSeed),
          startPlayer: startPlayer,
        );
        for (final cell in flips[f].cellIndices) {
          revealed[me][cell] = false;
        }

        simulation.playOut(maxTurns: _maxTurnsPerRollout);
        final outcome = simulation.outcome();
        ownTotals[f] += outcome.scoreFor(me);
        differentials[f][s] = outcome.differentialFor(me).toDouble();
        if (startPlayer == me) startCounts[f]++;
      }
    }

    final means = [for (final row in differentials) _mean(row)];
    final order = [for (var f = 0; f < flips.length; f++) f]
      ..sort((x, y) => means[x].compareTo(means[y]));

    double? margin;
    double? marginStandardError;
    if (order.length > 1) {
      final best = differentials[order[0]];
      final runnerUp = differentials[order[1]];
      final paired = [
        for (var s = 0; s < samples; s++) runnerUp[s] - best[s],
      ];
      margin = _mean(paired);
      marginStandardError = _standardError(paired);
    }

    return OpeningFlipDecision(
      evaluations: [
        for (final f in order)
          OpeningFlipEvaluation(
            flip: flips[f],
            expectedOwnScore: ownTotals[f] / samples,
            expectedScoreDifferential: means[f],
            differentialStandardError: _standardError(differentials[f]),
            startProbability: startCounts[f] / samples,
            samples: samples,
          ),
      ],
      margin: margin,
      marginStandardError: marginStandardError,
    );
  }

  void _requireFullGrid(PlayerGrid grid, int playerIndex) {
    if (grid.cells.length != kGridSize) {
      throw ArgumentError(
        'Player $playerIndex has ${grid.cells.length} cells; the opening-flip '
        'advisor requires full $kGridSize-cell grids.',
      );
    }
  }

  /// Cells an opponent turns face up during the deal, picked uniformly from
  /// whatever they still have face-down.
  List<int> _sampleFlips(PlayerGrid grid, Random random) {
    final remaining = openingFlipsRemaining(grid);
    if (remaining == 0) return const [];
    final hidden = [
      for (var i = 0; i < grid.cells.length; i++)
        if (grid.cells[i] is HiddenGridCell) i,
    ]..shuffle(random);
    return hidden.take(remaining).toList();
  }

  /// [openingStartPlayer] over the simulator's flat arrays.
  int _startPlayerOf(List<List<int>> values, List<List<bool>> revealed) =>
      _highestOpeningScore([
        for (var p = 0; p < values.length; p++)
          _scoreOf([
            for (var i = 0; i < values[p].length; i++)
              if (revealed[p][i]) values[p][i],
          ]),
      ]);

  /// A key that is equal for two candidate flips exactly when they leave the
  /// grid in the same shape up to its symmetries.
  ///
  /// A column is fully described, for these purposes, by which values are
  /// already face up in it, how much of it is gone, how much is still
  /// face-down, and how many of the cells being flipped land in it. Sorting
  /// those descriptors quotients out the column ordering; not recording
  /// *which* face-down cell is flipped quotients out the row ordering.
  String _symmetryKey(PlayerGrid grid, List<int> flips) {
    final chosen = flips.toSet();
    final descriptors = <String>[];
    for (var column = 0; column < kGridColumns; column++) {
      final faceUp = <int>[];
      var removed = 0;
      var hidden = 0;
      var flipping = 0;
      for (final i in columnCellIndices(column)) {
        switch (grid.cells[i]) {
          case RevealedGridCell(:final value):
            faceUp.add(value);
          case RemovedGridCell():
            removed++;
          case HiddenGridCell():
            hidden++;
            if (chosen.contains(i)) flipping++;
        }
      }
      faceUp.sort();
      descriptors.add('${faceUp.join(",")}|$removed|$hidden|$flipping');
    }
    descriptors.sort();
    return descriptors.join(';');
  }
}

/// A player's standing in the deal: the total they turned up, and their
/// single highest card for breaking ties on that total.
class _OpeningScore {
  final int total;
  final int highest;

  const _OpeningScore({required this.total, required this.highest});
}

_OpeningScore _scoreOf(List<int> faceUp) {
  if (faceUp.isEmpty) {
    // Nothing turned up cannot win the deal against anyone who has.
    return const _OpeningScore(total: 0, highest: -1 << 31);
  }
  var total = 0;
  var highest = faceUp.first;
  for (final value in faceUp) {
    total += value;
    if (value > highest) highest = value;
  }
  return _OpeningScore(total: total, highest: highest);
}

/// Index of the highest score; strict comparisons leave seat order as the
/// final tie-break.
int _highestOpeningScore(List<_OpeningScore> scores) {
  var best = 0;
  for (var p = 1; p < scores.length; p++) {
    final candidate = scores[p];
    final leader = scores[best];
    if (candidate.total > leader.total ||
        (candidate.total == leader.total &&
            candidate.highest > leader.highest)) {
      best = p;
    }
  }
  return best;
}

/// Every way to choose [size] items from [items], preserving their order.
Iterable<List<int>> _combinations(List<int> items, int size) sync* {
  if (size == 0) {
    yield const [];
    return;
  }
  for (var i = 0; i <= items.length - size; i++) {
    for (final rest in _combinations(items.sublist(i + 1), size - 1)) {
      yield [items[i], ...rest];
    }
  }
}

double _mean(List<double> values) =>
    values.fold(0.0, (sum, value) => sum + value) / values.length;

/// Standard error of the mean of [values]: the sample standard deviation
/// over the square root of the count. Zero for fewer than two observations.
double _standardError(List<double> values) {
  if (values.length < 2) return 0;
  final mean = _mean(values);
  var sumSquares = 0.0;
  for (final value in values) {
    final deviation = value - mean;
    sumSquares += deviation * deviation;
  }
  return sqrt(sumSquares / (values.length - 1) / values.length);
}
