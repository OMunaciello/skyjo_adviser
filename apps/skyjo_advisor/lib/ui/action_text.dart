import 'package:skyjo_engine/skyjo_engine.dart';

import 'card_palette.dart';

/// The grid cell an action targets, or `null` for [DrawFromDeck], which
/// commits to no placement.
int? actionTargetCell(AdvisorAction action) => switch (action) {
  DrawFromDeck() => null,
  TakeDiscardAndSwap(:final cellIndex) => cellIndex,
  SwapDrawnCard(:final cellIndex) => cellIndex,
  DiscardDrawnAndReveal(:final cellIndex) => cellIndex,
};

/// A short, table-side phrasing of [action].
///
/// Reads as an instruction the user can follow without translating: the
/// card values are substituted in, because "take the 7" is faster to act on
/// than "take the discard".
String describeAction(
  AdvisorAction action, {
  required int? discardTop,
  required int? drawnCard,
}) => switch (action) {
  DrawFromDeck() => 'Draw from the deck',
  TakeDiscardAndSwap(:final cellIndex) =>
    'Take the ${_card(discardTop)} → swap into ${cellLabel(cellIndex)}',
  SwapDrawnCard(:final cellIndex) =>
    'Keep the ${_card(drawnCard)} → swap into ${cellLabel(cellIndex)}',
  DiscardDrawnAndReveal(:final cellIndex) =>
    'Throw the ${_card(drawnCard)} away → flip ${cellLabel(cellIndex)}',
};

/// A table-side phrasing of an opening flip, e.g. "Turn up R1C1 and R2C1".
String describeOpeningFlip(OpeningFlip flip) =>
    'Turn up ${flip.cellIndices.map(cellLabel).join(' and ')}';

/// Why those cells and not others, in the only terms the choice turns on.
///
/// Before anything is face-up, one face-down cell is worth exactly as much
/// as any other — the values are dealt, not chosen. All that separates two
/// openings is which columns they land in, since a column is the only thing
/// the rules join three cards by.
String openingFlipRationale(OpeningFlip flip, PlayerGrid grid) {
  if (flip.cellIndices.length > 1) {
    return flip.isSingleColumn
        ? 'both in one column'
        : 'in two different columns';
  }

  final column = flip.columns.single;
  for (final index in columnCellIndices(column)) {
    final cell = grid.cells[index];
    if (cell is RevealedGridCell) {
      return 'alongside your ${cell.value}';
    }
  }
  return 'in a column of its own';
}

/// The action in two words, for tight spaces.
String describeActionShort(AdvisorAction action) => switch (action) {
  DrawFromDeck() => 'Draw',
  TakeDiscardAndSwap(:final cellIndex) => 'Discard → ${cellLabel(cellIndex)}',
  SwapDrawnCard(:final cellIndex) => 'Swap → ${cellLabel(cellIndex)}',
  DiscardDrawnAndReveal(:final cellIndex) => 'Flip ${cellLabel(cellIndex)}',
};

String _card(int? value) => value == null ? 'card' : '$value';
