import 'card_multiset.dart';
import 'deck.dart';
import 'game_state.dart';

/// An exact probability distribution over card values.
class CardDistribution {
  final Map<int, double> _probabilities;

  /// Takes an unmodifiable copy, so a caller mutating the map afterwards
  /// cannot mutate this value object.
  CardDistribution(Map<int, double> probabilities)
    : _probabilities = Map.unmodifiable(probabilities);

  /// Derives the distribution implied by [multiset]: each value's
  /// probability is its share of the multiset's total count. Empty if
  /// [multiset] is empty.
  factory CardDistribution.fromMultiset(CardMultiset multiset) {
    final total = multiset.total;
    if (total == 0) return CardDistribution(const {});
    return CardDistribution({
      for (final value in multiset.distinctValues)
        value: multiset.countOf(value) / total,
    });
  }

  double probabilityOf(int value) => _probabilities[value] ?? 0.0;

  /// Sums to 1 for any non-empty distribution; 0 for the empty distribution.
  double get totalProbability =>
      _probabilities.values.fold(0.0, (sum, p) => sum + p);
}

/// The belief state derived from a [PublicGameState]: the exact posterior
/// over every hidden card, computed via Bayesian updating against
/// [kReferenceDeckComposition].
///
/// Card values are dealt randomly, not chosen strategically, so there is no
/// bluffing to model over values — the posterior is exactly the reference
/// deck composition minus everything currently visible.
class BeliefState {
  /// The joint multiset of cards not yet accounted for by anything visible:
  /// undrawn deck cards and every still-hidden grid cell, indistinguishable
  /// from one another. Exposed directly because the PIMC search phase needs
  /// to sample complete hidden-card assignments from it.
  final CardMultiset remainingCards;

  const BeliefState({required this.remainingCards});

  /// Computes the belief state implied by [state].
  ///
  /// Throws a [StateError] if [state] reports more copies of some value
  /// than [kReferenceDeckComposition] contains — that means the entered
  /// game state is inconsistent with the physical deck.
  factory BeliefState.fromPublicGameState(PublicGameState state) {
    final visible = CardMultiset.tally(_visibleCardValues(state));
    final remainingCounts = <int, int>{};
    for (final entry in kReferenceDeckComposition.entries) {
      final seen = visible.countOf(entry.key);
      final left = entry.value - seen;
      if (left < 0) {
        throw StateError(
          'Observed $seen cards with value ${entry.key}, but the reference '
          'deck (kReferenceDeckComposition) only contains ${entry.value}. '
          'Check the entered game state for duplicate or mistyped cards.',
        );
      }
      remainingCounts[entry.key] = left;
    }
    return BeliefState(remainingCards: CardMultiset(remainingCounts));
  }

  static Iterable<int> _visibleCardValues(PublicGameState state) sync* {
    for (final grid in state.grids) {
      for (final cell in grid.cells) {
        switch (cell) {
          case HiddenGridCell():
          // Removed cards are counted via the discard pile, which is
          // physically where they end up — see [RemovedGridCell]. Counting
          // them here too would double-subtract them from the pool.
          case RemovedGridCell():
            break;
          case RevealedGridCell(:final value):
            yield value;
        }
      }
    }
    yield* state.discardPile;
    final drawnCard = state.drawnCard;
    if (drawnCard != null) yield drawnCard;
  }

  /// The exact posterior distribution over the value of any single hidden
  /// card — a face-down grid cell (mine or an opponent's) or a card still
  /// in the draw pile.
  ///
  /// This is the same distribution for every hidden card simultaneously:
  /// conditional on everything currently visible, the assignment of
  /// remaining values to remaining hidden positions is a uniformly random
  /// permutation, so each hidden position's marginal is exactly the
  /// normalized [remainingCards] multiset. No per-cell conditioning is
  /// needed beyond that.
  CardDistribution get hiddenCardPosterior =>
      CardDistribution.fromMultiset(remainingCards);

  /// Convenience wrapper around [hiddenCardPosterior] that also validates
  /// [cell] is actually hidden in [state].
  ///
  /// Throws an [ArgumentError] if [cell]'s value is already public —
  /// whether it is face-up or was removed by the three-in-a-column rule.
  /// Both are known cards, so returning a posterior for either would be a
  /// silently wrong answer rather than an estimate.
  CardDistribution posteriorForCell(CellRef cell, PublicGameState state) {
    switch (state.cellAt(cell)) {
      case RevealedGridCell(:final value):
        throw ArgumentError(
          'Cell $cell is already face-up (value $value); there is no '
          'posterior to compute for a known card.',
        );
      case RemovedGridCell(:final value):
        throw ArgumentError(
          'Cell $cell was removed by the three-in-a-column rule (value '
          '$value); its value is public, so there is no posterior to '
          'compute for it.',
        );
      case HiddenGridCell():
        return hiddenCardPosterior;
    }
  }
}
