/// A candidate move the advisor can recommend at a decision point.
///
/// A Skyjo turn has two decision points, and which actions are legal depends
/// on which one you're at:
///
/// * Before drawing ([PublicGameState.drawnCard] is `null`): either
///   [DrawFromDeck] — a chance node, since the card isn't known yet — or
///   [TakeDiscardAndSwap], which commits to a placement immediately because
///   the discard top's value is already known.
/// * After drawing from the deck ([PublicGameState.drawnCard] is set):
///   [SwapDrawnCard] or [DiscardDrawnAndReveal].
sealed class AdvisorAction {
  const AdvisorAction();
}

/// Draw the unknown top card of the face-down draw pile.
///
/// The placement that follows isn't part of this action — the drawn value
/// isn't known yet. Rollouts resolve it with the rollout policy.
final class DrawFromDeck extends AdvisorAction {
  const DrawFromDeck();

  @override
  bool operator ==(Object other) => other is DrawFromDeck;

  @override
  int get hashCode => (DrawFromDeck).hashCode;

  @override
  String toString() => 'DrawFromDeck()';
}

/// Take the known top card of the discard pile and swap it into [cellIndex].
///
/// Taking from the discard always commits to a swap; you may not take a
/// discard and then throw it away.
final class TakeDiscardAndSwap extends AdvisorAction {
  final int cellIndex;

  const TakeDiscardAndSwap(this.cellIndex);

  @override
  bool operator ==(Object other) =>
      other is TakeDiscardAndSwap && other.cellIndex == cellIndex;

  @override
  int get hashCode => Object.hash(TakeDiscardAndSwap, cellIndex);

  @override
  String toString() => 'TakeDiscardAndSwap($cellIndex)';
}

/// Swap the already-drawn card into [cellIndex], discarding whatever was
/// there and leaving [cellIndex] face-up.
final class SwapDrawnCard extends AdvisorAction {
  final int cellIndex;

  const SwapDrawnCard(this.cellIndex);

  @override
  bool operator ==(Object other) =>
      other is SwapDrawnCard && other.cellIndex == cellIndex;

  @override
  int get hashCode => Object.hash(SwapDrawnCard, cellIndex);

  @override
  String toString() => 'SwapDrawnCard($cellIndex)';
}

/// Throw the already-drawn card onto the discard pile and instead flip the
/// face-down cell at [cellIndex].
final class DiscardDrawnAndReveal extends AdvisorAction {
  final int cellIndex;

  const DiscardDrawnAndReveal(this.cellIndex);

  @override
  bool operator ==(Object other) =>
      other is DiscardDrawnAndReveal && other.cellIndex == cellIndex;

  @override
  int get hashCode => Object.hash(DiscardDrawnAndReveal, cellIndex);

  @override
  String toString() => 'DiscardDrawnAndReveal($cellIndex)';
}
